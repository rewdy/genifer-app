"""Genifer's version-one local inference protocol."""
import argparse
import contextlib
import importlib.metadata
import json
import os
from pathlib import Path
import secrets
import sys

SCHEMA = 1
RUNTIME = 'mflux-0.25.0/mlx-0.32.2/python-3.12.13'
PROTOCOL = sys.stdout


def emit(event, **fields):
    print(json.dumps({'schema': SCHEMA, 'event': event, **fields}), file=PROTOCOL, flush=True)


def health():
    import mlx.core as mx
    import mflux  # noqa: F401
    actual = f'mflux-{importlib.metadata.version("mflux")}/mlx-{importlib.metadata.version("mlx")}/python-{sys.version_info.major}.{sys.version_info.minor}.{sys.version_info.micro}'
    assert actual == RUNTIME and mx.metal.is_available()
    result = mx.square(mx.array([1, 2, 3]), stream=mx.gpu)
    mx.eval(result)
    assert result.tolist() == [1, 4, 9]
    print(json.dumps({'schema': SCHEMA, 'runtime': actual, 'metal': True}), file=PROTOCOL, flush=True)


def load_catalog():
    return json.loads(Path(__file__).with_name('catalog.json').read_text())


SUPPORTED_FAMILIES = ('flux2-klein-4b', 'z-image-turbo', 'qwen-image-2-1-turbo')
ALLOWED_ROOTS = ('text_encoder', 'tokenizer', 'processor', 'scheduler', 'transformer', 'vae')
ALLOWED_EXTENSIONS = ('safetensors', 'json', 'jinja')
HEX = set('0123456789abcdefABCDEF')


def _is_hex(value, length):
    return isinstance(value, str) and len(value) == length and all(ch in HEX for ch in value)


def _allowed_path(path):
    if path == 'model_index.json':
        return True
    parts = path.split('/')
    if len(parts) < 2 or any(part in ('', '.', '..') or '\\' in part for part in parts):
        return False
    if parts[0] not in ALLOWED_ROOTS or '.' not in parts[-1]:
        return False
    return parts[-1].rsplit('.', 1)[-1].lower() in ALLOWED_EXTENSIONS


def _validate_variant(variant, model_id, revision):
    if not isinstance(variant, dict) or not str(variant.get('id', '')).startswith('local:'):
        raise ValueError('Invalid local model identity')
    if variant.get('id') != model_id:
        raise ValueError('Checkpoint model ID mismatch')
    identity = variant.get('identity')
    if not isinstance(identity, dict) or identity.get('revision') != revision or not _is_hex(revision, 40):
        raise ValueError('Checkpoint revision is unqualified')
    if identity.get('family') not in SUPPORTED_FAMILIES:
        raise ValueError('Unsupported model family')
    if identity.get('runtimeVersion') != RUNTIME:
        raise ValueError('Incompatible checkpoint runtime')
    configurations = identity.get('configurations')
    if not isinstance(configurations, list) or not configurations:
        raise ValueError('Model has no qualified configurations')
    for configuration in configurations:
        if (not isinstance(configuration, dict)
                or not isinstance(configuration.get('width'), int) or configuration['width'] <= 0
                or not isinstance(configuration.get('height'), int) or configuration['height'] <= 0
                or not isinstance(configuration.get('steps'), int) or configuration['steps'] <= 0
                or not isinstance(configuration.get('maximumReferences'), int) or configuration['maximumReferences'] < 0
                or not isinstance(configuration.get('peakMemoryBytes'), (int, float)) or configuration['peakMemoryBytes'] <= 0):
            raise ValueError('Unqualified generation configuration')
    files = variant.get('files')
    if not isinstance(files, list) or not files:
        raise ValueError('Checkpoint has no files')
    seen = set()
    for item in files:
        if not isinstance(item, dict) or not isinstance(item.get('path'), str):
            raise ValueError('Invalid checkpoint file entry')
        path = item['path']
        if (not _allowed_path(path)
                or not isinstance(item.get('bytes'), int) or item['bytes'] <= 0
                or not (_is_hex(item.get('sha256'), 64) ^ _is_hex(item.get('gitBlobSHA1'), 40))):
            raise ValueError('Unsafe checkpoint file entry')
        if path in seen:
            raise ValueError('Duplicate checkpoint file entry')
        seen.add(path)


def validate(request, catalog):
    if request.get('schema') != SCHEMA or request.get('runtime') != RUNTIME:
        raise ValueError('Incompatible worker protocol/runtime')
    variant = request.get('variant')
    if variant is None:
        variant = next((v for v in catalog if v['id'] == request.get('modelID')), None)
    if variant is None:
        raise ValueError('Checkpoint revision is unqualified')
    _validate_variant(variant, request.get('modelID'), request.get('revision'))
    snapshot = Path(request['snapshot']).resolve(strict=True)
    for item in variant['files']:
        file = snapshot / item['path']
        if file.is_symlink() or not file.is_file() or file.stat().st_size != item['bytes']:
            raise ValueError('Checkpoint file missing or incomplete: ' + item['path'])
    if request.get('mode') == 'validate':
        return variant, snapshot, None, []
    config = request.get('configuration')
    if config not in variant['identity']['configurations']:
        raise ValueError('Unqualified generation configuration')
    if not isinstance(request.get('prompt'), str) or not request['prompt'].strip():
        raise ValueError('Prompt is required')
    seed = request.get('seed')
    if seed is not None and (type(seed) is not int or not 0 <= seed <= 2**32 - 1):
        raise ValueError('Seed must be an unsigned 32-bit integer')
    workspace = Path(request['workspace']).resolve(strict=True)
    refs = request.get('references', [])
    if not isinstance(refs, list) or len(refs) > config['maximumReferences']:
        raise ValueError('Unsupported reference count')
    paths = []
    for ref in refs:
        from PIL import Image
        p = Path(ref)
        if p.is_symlink() or p.resolve(strict=True).parent != workspace:
            raise ValueError('Invalid reference path')
        with Image.open(p) as image:
            if image.format != 'PNG' or image.width < variant['identity']['referenceMinWidth'] or image.height < variant['identity']['referenceMinHeight'] or image.width * image.height > config.get('maximumReferencePixels', 0):
                raise ValueError('Unsupported reference size or format')
        paths.append(p)
    return variant, snapshot, config, paths


class Progress:
    def call_before_loop(self, **kwargs):
        emit('status', message='Denoising…')

    def call_in_loop(self, t, config, **kwargs):
        emit('progress', step=int(t) + 1, total=config.num_inference_steps)

    def call_after_loop(self, **kwargs):
        emit('status', message='Decoding image…')


def inference(variant, snapshot, configuration, references, request):
    import mlx.core as mx
    from mflux.models.common.config.model_config import ModelConfig
    from mflux.models.flux2.variants import Flux2Klein, Flux2KleinEdit
    from mflux.models.qwen21.variants.txt2img.qwen_image_21 import QwenImage21
    from mflux.models.z_image.variants.z_image import ZImage
    if configuration:
        mx.set_cache_limit(configuration['cacheLimitBytes'])
    emit('status', message='Loading model…')
    family = variant['identity']['family']
    if family == 'flux2-klein-4b':
        cls = Flux2KleinEdit if references else Flux2Klein
        model = cls(model_path=str(snapshot), model_config=ModelConfig.flux2_klein_4b())
    elif family == 'z-image-turbo':
        model = ZImage(model_path=str(snapshot), model_config=ModelConfig.z_image_turbo())
    elif family == 'qwen-image-2-1-turbo':
        model = QwenImage21(model_path=str(snapshot), model_config=ModelConfig.qwen_image_21_turbo())
    else:
        raise ValueError('Unsupported family')
    if configuration is None:
        emit('validated')
        return
    seed = request.get('seed')
    if seed is None:
        seed = secrets.randbits(32)
    model.callbacks.register(Progress())
    emit('status', message='Encoding prompt and references…')
    kwargs = {'image_paths': references} if references else {}
    result = model.generate_image(seed=seed, prompt=request['prompt'], width=configuration['width'], height=configuration['height'], num_inference_steps=configuration['steps'], guidance=configuration['guidance'], **kwargs)
    mx.synchronize()
    if result.seed != seed or result.image.size != (configuration['width'], configuration['height']):
        raise ValueError('Worker returned unexpected seed or dimensions')
    output = Path(request['workspace']) / 'result.png'
    result.image.save(output, format='PNG')
    emit('completed', output='result.png', seed=result.seed, configuration=configuration, revision=variant['identity']['revision'], runtime=RUNTIME, modelID=variant['id'])


def run(request, catalog, adapter=inference):
    variant, snapshot, config, refs = validate(request, catalog)
    adapter(variant, snapshot, config, refs, request)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--health', action='store_true')
    args = parser.parse_args()
    os.environ['HF_HUB_OFFLINE'] = '1'
    os.environ['TRANSFORMERS_OFFLINE'] = '1'
    os.environ['HF_HUB_DISABLE_IMPLICIT_TOKEN'] = '1'
    try:
        with contextlib.redirect_stdout(sys.stderr):
            if args.health:
                health()
            else:
                run(json.load(sys.stdin), load_catalog())
    except Exception as exc:
        emit('failed', message=str(exc), kind='resource' if isinstance(exc, MemoryError) or 'memory' in str(exc).lower() else 'generation')
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
