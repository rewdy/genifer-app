"""Measure a single cold-start, offline inference against a verified snapshot."""
import argparse
import hashlib
import json
import resource
import time
from pathlib import Path

import mlx.core as mx
from mflux.models.common.config.model_config import ModelConfig
from mflux.models.flux2.variants import Flux2Klein, Flux2KleinEdit
from mflux.models.z_image.variants.z_image import ZImage

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('family', choices=['flux', 'zimage'])
parser.add_argument('snapshot', type=Path)
parser.add_argument('output', type=Path)
parser.add_argument('--width', type=int, required=True)
parser.add_argument('--height', type=int, required=True)
parser.add_argument('--seed', type=int, default=42)
parser.add_argument('--reference', type=Path, action='append', default=[])
parser.add_argument('--revision', required=True)
parser.add_argument('--quantization', type=int, default=4)
parser.add_argument('--cache-limit-gib', type=int, default=1)
args = parser.parse_args()
assert args.snapshot.is_dir()
assert not args.reference or args.family == 'flux'
mx.set_cache_limit(args.cache_limit_gib * 1024**3)
mx.reset_peak_memory()
start = time.monotonic()
if args.family == 'flux':
    cls = Flux2KleinEdit if args.reference else Flux2Klein
    model = cls(model_path=str(args.snapshot), model_config=ModelConfig.flux2_klein_4b())
    steps = 4
    guidance = 1.0
else:
    model = ZImage(model_path=str(args.snapshot), model_config=ModelConfig.z_image_turbo())
    steps = 9
    guidance = 0.0
loaded = time.monotonic()
params = {'image_paths': args.reference} if args.reference else {}
result = model.generate_image(seed=args.seed, prompt='A red ceramic teapot on a wooden table, soft studio light', width=args.width, height=args.height, num_inference_steps=steps, guidance=guidance, **params)
mx.synchronize()
assert result.seed == args.seed
assert result.image.size == (args.width, args.height)
result.image.save(args.output, format='PNG')
record = {
    'family': args.family, 'revision': args.revision, 'quantization': args.quantization,
    'runtime': 'mflux-0.25.0/mlx-0.32.2/python-3.12.13', 'device': mx.device_info(),
    'width': args.width, 'height': args.height, 'seed': result.seed, 'steps': steps,
    'guidance': guidance, 'cache_limit_gib': args.cache_limit_gib,
    'reference_count': len(args.reference), 'load_seconds': loaded - start,
    'total_seconds': time.monotonic() - start, 'peak_rss_bytes': resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
    'peak_mlx_bytes': mx.get_peak_memory(), 'image_sha256': hashlib.sha256(args.output.read_bytes()).hexdigest(),
}
print(json.dumps(record, sort_keys=True))
args.output.with_suffix('.json').write_text(json.dumps(record, indent=2, sort_keys=True) + '\n')
