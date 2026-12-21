# Checkpoint qualification

| Variant | Source and pinned revision | Required bytes | License |
| --- | --- | ---: | --- |
| FLUX.2 Klein 4B Q4 | [mflux-community/flux2-klein-4b-mflux-q4](https://huggingface.co/mflux-community/flux2-klein-4b-mflux-q4/tree/794cd159538149ad9830848508c31f0ea7088e58) | 4,619,699,678 | Apache-2.0 |
| Z-Image Turbo Q4 | [mflux-community/z-image-turbo-mflux-q4](https://huggingface.co/mflux-community/z-image-turbo-mflux-q4/tree/f427e257d8e6ffa03edd4d9ac554a05809da456c) | 5,902,983,962 | Apache-2.0 |

Both are public, ungated snapshots. The respective file manifest lists the 11 downloaded data/tokenizer configuration files, with LFS SHA-256 or Git blob hashes and byte counts. All 22 files passed integrity verification. No remote Python code, model card or git metadata was required.

The isolated MFLUX 0.25.0 CLI `mflux-capabilities --format json` was inspected for the text-to-image and FLUX.2 edit commands. The relevant entries are captured in `capabilities.json`. The `benchmark.py` script exercises the installed Python API directly, with explicit local snapshot paths, a 1 GiB MLX cache limit, HF offline mode and token-free access. Run in the isolated environment from the repository root, e.g.:

```sh
export HF_HOME="$runtime/hf" HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 HF_HUB_DISABLE_IMPLICIT_TOKEN=1
"$runtime/venv/bin/python" -I openspec/changes/local-mlx-generation/qualification/benchmark.py \
  flux "$snapshots/flux" "$results/flux-512.png" --revision 794cd159538149ad9830848508c31f0ea7088e58 \
  --width 512 --height 512
```

Run with `--width 1024 --height 768` for the normal preset; use `--reference` with the corresponding generated PNG for editing. Z-Image uses `zimage` and revision `f427e257d8e6ffa03edd4d9ac554a05809da456c` with 9 steps and guidance 0. FLUX uses 4 steps and guidance 1. Both report the requested seed 42 and correct output pixel sizes. Repeating FLUX at 512×512 seed 42 produced byte-identical PNG output. The recorded FLUX edit configurations used a single PNG reference at the output dimensions. Higher reference counts and other media types were not exercised.

`profiles/` contains per-run worker maximum RSS, MLX peak allocated memory, load and total time, output SHA-256, seed, reference count and host information. The policy conservatively sums the measured worker RSS peak and MLX peak, which may overlap, then applies 20% headroom. On this 16 GiB machine the budget is the smaller of 12 GiB physical RAM after reserve and Metal's 12,713,115,648-byte recommended working set.

The optional [FLUX.2 Klein 4B Q6](https://huggingface.co/mflux-community/flux2-klein-4b-mflux-q6/tree/b9c78289d309f4836bb18a34134e1b05f7e497f4) snapshot (Apache-2.0, revision `b9c78289d309f4836bb18a34134e1b05f7e497f4`) passed 11 file integrity checks, total 6,594,676,034 bytes. The same benchmark with `--quantization 6` and 512×512 succeeded. Only that measured text-to-image configuration is offered for Q6.

| Variant/configuration | Qualified reference count | Maximum measured RSS + MLX peak (bytes) | Approx. time |
| --- | ---: | ---: | ---: |
| FLUX.2 Q4 512×512 | 1 | 7,742,858,668 | 27–58s |
| FLUX.2 Q4 1024×768 | 1 | 8,329,224,420 | 66–210s |
| Z-Image Q4 512×512 | 0 | 9,563,525,434 | 100s |
| Z-Image Q4 1024×768 | 0 | 10,418,729,660 | 321s |
| FLUX.2 Q6 512×512 | 0 | 9,598,436,268 | 28s |

All configurations above fit this Mac's 12,713,115,648-byte budget at 120% of the measured peaks, including the normal Z-Image preset narrowly. On lower memory Macs the normal configuration can be excluded independently of the smaller one. The Q6 variant is restricted to its measured small text-to-image configuration. The bundled catalog references these exact revisions, worker settings and peak measurements.
