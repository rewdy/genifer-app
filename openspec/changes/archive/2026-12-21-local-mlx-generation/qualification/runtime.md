# Runtime qualification

Tested on a physical Apple M2, 16 GiB unified memory, macOS 27.0.1 (26A434). Metal reports a recommended working set of 12,713,115,648 bytes. The supported runtime floor is macOS 15 according to the selected native wheel tags; actual execution in this spike was on macOS 27.0.1.

| Component | Version | Artifact | SHA-256 | Compressed bytes | License |
| --- | --- | --- | --- | ---: | --- |
| uv | 0.11.17 (a33a629d6) | [arm64 release](https://github.com/astral-sh/uv/releases/tag/0.11.17) | `2a162f6b90ff3691a2f9cae1622e066a3ce592e110f66670cdcc841324b28226` | 20,690,931 | MIT OR Apache-2.0 |
| CPython | 3.12.13+20260510 | [arm64 standalone stripped release](https://github.com/astral-sh/python-build-standalone/releases/tag/20260510) | `55bc1a5edbc8ac4da0081f4f5731ed2d1ed10c57cb37a820b2a0dbc7cad742e9` | 24,942,229 | PSF-2.0 (Python); bundled dependency notices in distribution |
| MFLUX | 0.25.0 | `mflux-0.25.0-py3-none-any.whl` | `7a24a0abcb9b89021f2698d4f67e9592a2a2615ede82647e9a0e11880228abf6` | 1,936,695 | MIT |
| MLX | 0.32.2 | macOS 15 arm64 CPython 3.12 wheel | see wheels.json | see wheels.json | MIT |
| MLX Metal | 0.32.2 | macOS 15 arm64 wheel | see wheels.json | see wheels.json | MIT |

Release archive digests and byte counts are from the official GitHub release API. The existing arm64 uv executable used for the spike is 47,550,448 bytes with SHA-256 `94fee727893cd7a6020fb9167c859f4ac6d8efa03c711dd2cd3b604984c577d7`. The release packaging task must verify the bundled bootstrap against the official release archive digest.

`wheels.json` records each of 60 installed distributions, its exact selected wheel, PyPI source URL, hash, compressed bytes, and declared license metadata. `hf_transfer` includes Apache-2.0 text in its wheel's LICENSE file. The exact wheel-only hash lock is `requirements-hashes.txt`. Total wheel downloads are 262,278,201 bytes. Measurements after the initial install and macOS 15 wheel replacement were 70 MiB managed Python, 1.0 GiB virtual environment, and 1.2 GiB intermediate uv cache (including the earlier macOS 26 wheels). The cache is separate from the environment and should be budgeted during setup.

## Reproduction

Use a private directory with `UV_PYTHON_INSTALL_DIR` and `UV_CACHE_DIR` pointed inside it. Use uv 0.11.17 on arm64, setting `MACOSX_DEPLOYMENT_TARGET=15.0` and specifying `--python-platform aarch64-apple-darwin` to select the macOS 15 builds even on a newer host.

```sh
uv --no-config venv --managed-python --python 3.12.13 "$runtime/venv"
uv --no-config pip sync --python "$runtime/venv/bin/python" \
  --python-platform aarch64-apple-darwin --only-binary :all: \
  --require-hashes requirements-hashes.txt
"$runtime/venv/bin/python" -I -c 'import mflux, mlx.core as mx; assert mx.metal.is_available(); x=mx.array([1,2,3]); y=mx.square(x,stream=mx.gpu); mx.eval(y); assert y.tolist()==[1,4,9]; print(y)'
```

The managed Python installation and all 60 binary packages succeeded without building dependencies or using system Python. The selected macOS 15 MLX/Metal wheels were confirmed from installed `WHEEL` metadata. The exact lock passed offline `uv pip sync` verification. The GPU self-test passed with `array([1, 4, 9], dtype=int32)`. Metal is inaccessible inside the command sandbox, so execution tests require access to the physical GPU.

The official uv 0.11.17 release archive was downloaded and its SHA-256 verified. Its extracted arm64 uv executable exactly matched the initially tested binary hash. The packaged app successfully provisioned and activated the runtime through the GUI with a private support root and no credentials. See the [implementation handoff](../progress.md) for smoke-test details and the remaining distribution checks.
