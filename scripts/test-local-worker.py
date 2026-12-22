"""Protocol validation tests use a fake adapter and never import MLX."""
import contextlib
import copy
import importlib.util
import types
import io
import json
from pathlib import Path
import struct
import sys
import tempfile
import unittest
import zlib


def boom(*args):
    raise ValueError('boom')


def out_of_memory(*args):
    raise MemoryError('out of memory')


RESOURCE = Path(__file__).resolve().parents[1] / 'GeniferApp' / 'Resources' / 'LocalRuntime'
spec = importlib.util.spec_from_file_location('worker', RESOURCE / 'worker.py')
worker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker)
inference = worker.inference
run = worker.run
load_catalog = worker.load_catalog


class FakeImage:
    """Stands in for PIL.Image.open and reads the PNG header or JPEG signature."""

    def __init__(self, path):
        data = Path(path).read_bytes()
        self.format = 'JPEG' if data.startswith(b'\xff\xd8\xff') else 'PNG'
        self.width, self.height = struct.unpack('>II', data[16:24]) if self.format == 'PNG' else (0, 0)

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False


def install_fake_pillow():
    image = types.ModuleType('PIL.Image')
    image.open = FakeImage
    pil = types.ModuleType('PIL')
    pil.Image = image
    sys.modules['PIL'] = pil
    sys.modules['PIL.Image'] = image



class ProtocolTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name)
        self.variant = copy.deepcopy(json.loads((RESOURCE / 'catalog.json').read_text())[0])
        self.variant['files'] = [{'path': 'transformer/weights.safetensors', 'bytes': 3, 'sha256': 'a' * 64}]
        snapshot = root / 'snapshot'
        (snapshot / 'transformer').mkdir(parents=True)
        (snapshot / 'transformer/weights.safetensors').write_bytes(b'abc')
        self.request = {'schema': 1, 'runtime': worker.RUNTIME, 'modelID': self.variant['id'], 'revision': self.variant['identity']['revision'], 'snapshot': str(snapshot), 'mode': 'generate', 'workspace': str(root), 'prompt': 'test prompt', 'seed': 42, 'references': [], 'configuration': self.variant['identity']['configurations'][0]}

    def test_validated_dispatch(self):
        captured = []
        worker.run(self.request, [self.variant], lambda *args: captured.append(args))
        self.assertEqual(captured[0][2], self.request['configuration'])
        self.assertEqual(captured[0][4]['seed'], 42)

    def test_rejects_wrong_revision_runtime_and_seed(self):
        for changes in ({'revision': 'bad'}, {'runtime': 'bad'}, {'seed': -1}, {'schema': 2}, {'prompt': ' '}, {'references': ['a', 'b']}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                worker.validate({**self.request, **changes}, [self.variant])

    def test_rejects_wrong_configuration_and_family(self):
        config = {**self.request['configuration'], 'width': 9999}
        with self.assertRaises(ValueError):
            worker.validate({**self.request, 'configuration': config}, [self.variant])
        self.variant['identity']['family'] = 'unknown'
        with self.assertRaises(ValueError):
            worker.validate(self.request, [self.variant])

    def reference(self, name='reference-0.png', width=512, height=512, png=True):
        """Writes a tiny solid-color image without Pillow; non-PNG files carry a JPEG signature."""
        path = Path(self.request['workspace']) / name
        if png:
            def chunk(kind, payload):
                return struct.pack('>I', len(payload)) + kind + payload + struct.pack('>I', zlib.crc32(kind + payload) & 0xffffffff)
            pixels = b''.join(b'\x00' + b'\xff\x00\x00' * width for _ in range(height))
            path.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(pixels)) + chunk(b'IEND', b''))
        else:
            path.write_bytes(b'\xff\xd8\xff\xe0' + b'\x00' * 16)
        return str(path)

    def test_reference_constraints(self):
        self.request['configuration'] = self.variant['identity']['configurations'][0]
        good = self.reference()
        install_fake_pillow()
        worker.validate({**self.request, 'references': [good]}, [self.variant])
        too_small = self.reference('small.png', width=100, height=100)
        outside = Path(self.request['workspace']).parent / 'outside.png'
        outside.write_bytes(Path(good).read_bytes())
        jpeg = self.reference('reference-1.jpg', png=False)
        link = Path(self.request['workspace']) / 'link.png'
        link.symlink_to(good)
        for refs in ([good, good], [too_small], [str(outside)], [jpeg], [str(link)], [str(Path(self.request['workspace']) / 'missing.png')]):
            with self.subTest(refs=refs), self.assertRaises((ValueError, OSError)):
                worker.validate({**self.request, 'references': refs}, [self.variant])
        text_only = copy.deepcopy(self.variant)
        text_only['identity']['configurations'] = [dict(text_only['identity']['configurations'][0], maximumReferences=0)]
        with self.assertRaises(ValueError):
            worker.validate({**self.request, 'references': [good]}, [text_only])

    def test_progress_and_failure_events(self):
        stream = io.StringIO()
        with contextlib.redirect_stdout(stream):
            worker.PROTOCOL = stream
            progress = worker.Progress()
            progress.call_before_loop()
            progress.call_in_loop(2, type('Config', (), {'num_inference_steps': 4})())
            progress.call_after_loop()
            self.assertRaises(ValueError, worker.run, self.request, [self.variant], adapter=boom)
            self.assertRaises(MemoryError, worker.run, self.request, [self.variant], adapter=out_of_memory)
            for adapter in (boom, out_of_memory):
                sys.stdin = io.StringIO(json.dumps(self.request))
                worker.run = lambda request, catalog: run(request, catalog, adapter=adapter)
                worker.load_catalog = lambda: [self.variant]
                self.assertEqual(worker.main(), 1)
            worker.run = run
            worker.load_catalog = load_catalog
            worker.PROTOCOL = sys.stdout
        events = [json.loads(line) for line in stream.getvalue().splitlines()]
        self.assertEqual([event['event'] for event in events], ['status', 'progress', 'status', 'failed', 'failed'])
        self.assertEqual(events[1]['step'], 3)
        self.assertEqual(events[1]['total'], 4)
        self.assertTrue(all(event['schema'] == 1 for event in events))
        self.assertEqual(events[3]['kind'], 'generation')
        self.assertEqual(events[4]['kind'], 'resource')
        self.assertIn('boom', events[3]['message'])
        self.assertIn('out of memory', events[4]['message'])

    def test_incomplete_snapshot(self):
        (Path(self.request['snapshot']) / 'transformer/weights.safetensors').write_bytes(b'')
        with self.assertRaises(ValueError):
            worker.validate(self.request, [self.variant])

    def test_accepts_qualified_custom_variant_from_request(self):
        custom = copy.deepcopy(self.variant)
        custom['id'] = 'local:custom:example-model'
        request = {**self.request, 'modelID': custom['id'], 'variant': custom}
        self.assertNotIn(custom['id'], [v['id'] for v in load_catalog()])
        variant, _, _, _ = worker.validate(request, [])
        self.assertEqual(variant['id'], custom['id'])

    def test_rejects_unsafe_request_variant(self):
        bad_path = copy.deepcopy(self.variant)
        bad_path['files'] = [{'path': '../outside.safetensors', 'bytes': 3, 'sha256': 'a' * 64}]
        bad_family = copy.deepcopy(self.variant)
        bad_family['identity']['family'] = 'other'
        missing_hash = copy.deepcopy(self.variant)
        missing_hash['files'] = [{'path': 'transformer/weights.safetensors', 'bytes': 3}]
        for variant in (bad_path, bad_family, missing_hash):
            with self.subTest(variant=variant), self.assertRaises(ValueError):
                worker.validate({**self.request, 'variant': variant}, [])

    def test_accepts_qwen_layout_with_processor_and_scheduler(self):
        root = Path(self.temp.name)
        variant = copy.deepcopy(self.variant)
        variant['id'] = 'local:custom:qwen'
        variant['identity']['family'] = 'qwen-image-2-1-turbo'
        variant['identity']['configurations'] = [dict(variant['identity']['configurations'][0], maximumReferences=0)]
        variant['files'] = [
            {'path': 'model_index.json', 'bytes': 2, 'gitBlobSHA1': 'b' * 40},
            {'path': 'processor/tokenizer.json', 'bytes': 2, 'gitBlobSHA1': 'c' * 40},
            {'path': 'scheduler/scheduler_config.json', 'bytes': 2, 'gitBlobSHA1': 'd' * 40},
            {'path': 'transformer/weights.safetensors', 'bytes': 3, 'sha256': 'a' * 64}
        ]
        snapshot = root / 'qwen'
        (snapshot / 'processor').mkdir(parents=True)
        (snapshot / 'scheduler').mkdir(parents=True)
        (snapshot / 'transformer').mkdir(parents=True)
        (snapshot / 'model_index.json').write_bytes(b'{}')
        (snapshot / 'processor/tokenizer.json').write_bytes(b'{}')
        (snapshot / 'scheduler/scheduler_config.json').write_bytes(b'{}')
        (snapshot / 'transformer/weights.safetensors').write_bytes(b'abc')
        request = {**self.request, 'modelID': variant['id'], 'snapshot': str(snapshot), 'configuration': variant['identity']['configurations'][0], 'references': [], 'variant': variant}
        validated, _, _, _ = worker.validate(request, [])
        self.assertEqual(validated['identity']['family'], 'qwen-image-2-1-turbo')


if __name__ == '__main__':
    unittest.main()
