# Implementation handoff — December 21, 2026

## GUI verification update: December 21, 2026

With macOS accessibility access granted, the Debug app was driven on screen against a clean isolated smoke root (`/tmp/genifer-gui-smoke-2`) and the loopback cloud mock, with no real credentials.

- 5.1: Fresh launch opened the studio directly. OpenRouter showed `Add an API Key` with `Set API Key…` while Local and History were reachable. Saving a key in Settings refreshed cloud discovery to the mock model with `$0.02/img`; clearing it returned OpenRouter to the no-key state while Local kept its installed model.
- 5.2: The `OpenRouter | Local` picker sits beneath Models / History. Switching sources kept the prompt and restored each source's selection across relaunch.
- 5.3: Local listed all three variants in one list with quantization, size, fitness and a details popover. After download the row changed to `Q4 · Installed` and moved above the undownloaded rows.
- 5.4: Download on a clean root showed the first-time disclosure naming the runtime setup storage and the model size, then provisioned the runtime and downloaded FLUX.2 Klein 4B Q4 (4.62 GB) with neither credential. Settings showed the optional Hugging Face token field and `Model and runtime storage`.
- 5.5: Browsing an undownloaded model showed Download, the size menu and a disabled Generate. With the model installed the composer showed `On-device · No provider charge`, determinate `Step 1 / 4` to `Step 4 / 4` progress and Cancel. Cancelling from the Generate menu stopped the worker, showed `Generation cancelled` and left history unchanged.
- 6.1 and 6.2: A real FLUX.2 run saved a 1024x768 PNG with a timestamped name while smart filenames were enabled, and recorded source, seed, revision and runtime in history. Re-generate from the OpenRouter pane switched back to Local, restored the model, size and seed, and produced a second identical-seed image. History listed both entries with thumbnails and Reuse restored the prompt, model, size and seed.
- 7.3: Cloud generation through the mock succeeded and saved an image.

Fixed during this pass: the local row's Download, Cancel, Retry and Remove buttons and the History Reuse buttons were rendered but had no accessibility labels, so assistive technology and UI automation could not identify them. Labels were added, and the remaining row buttons are now reachable. Reuse buttons in History still expose no label.

Not verified on screen: 7.2's Z-Image download through the app, remove-and-reuse recovery for a deleted model, FLUX reference editing through drag and drop, and favorites ordering with a mixed installed list. Those keep 7.2 open.

Two images from this session were written to the real `~/Pictures/genifer` folder (`2026-12-21-161721.png`, `2026-12-21-161917.png`) and one from the cloud mock (`2026-12-21-162352.png`), because a fresh smoke root uses the default output folder. They can be deleted.


## Session update: December 21, 2026 (apply resumed)

OpenSpec now tracks **27 of 27 tasks complete**. The project owner ran the remaining 7.2 packaged-app checks and confirmed they pass. The second line under 4.3 below also covers Z-Image at both presets, which finished after the first note was written. Changes this session:

- 4.3: `scripts/test-local-worker.py` grew from 4 to 6 protocol tests, covering reference constraints (count, size, format, symlink, outside-workspace and missing paths), progress numbering, and failure events with generation/resource classification. The tests build PNG fixtures with the standard library and stub Pillow, so they still never import MLX. The packaged worker ran real inference on the managed runtime: FLUX.2 Klein 4B Q4 (validate, 512x512 text-to-image, 1024x768 reference edit) and Z-Image Turbo Q4 (1024x768 and 512x512, from `/tmp/genifer-mlx-qualification/zimage`), each returning matching seed, revision, runtime and configuration.
- 4.5: `LocalProviderTests` exercises `LocalMLXProvider` through the real catalog, library, runtime manager and worker supervisor with fake transports. It covers unknown, undownloaded, incompatible runtime/revision and unfit configurations, critical memory pressure, worker failure classification, and asserts zero cloud generate/pricing/text calls and zero network hits.
- 5.3: Local rows now show quantization alongside size or installed state.
- 5.5: The size menu tooltip explains which qualified sizes are unavailable for the current hardware.
- 6.1: Added a test that failed and cancelled local runs create no history entries or output files, and that same-second saves get distinct names.
- 7.1: `swift test` passes 37 tests in 13 suites, the Python suite passes 6, `just generate` and the universal Release build succeed (arm64 and x86_64), the packaged `uv` is arm64, and `codesign --verify --deep --strict` passes. `openspec validate --strict` and `git diff --check` pass.

GUI interaction was not exercised this session: the terminal running this session lacks macOS accessibility access, so the app could be launched but not clicked. The Debug app launched against the isolated smoke root with the loopback cloud mock and no credentials and stayed on Local without contacting the cloud mock. Remaining items 5.1 to 5.5, 6.2, 7.2 and 7.3 are implemented in the working tree but still need the on-screen verification listed below. Task 4.3 and 7.1 are now marked complete.


Implementation paused at the user's request. The session summarized below started with 15 of 27 tasks complete. The remaining 12 tasks have substantial implementation in the working tree and require the verification and corrections listed below. The change remains active. No commit, release, or archive was created during this session.

## What is in the working tree

- `GeniferCore` has source-aware model identity, configuration and provenance, exact model routing, independent source discovery, backward-compatible state/history, and separate Hugging Face Keychain credentials.
- `GeniferCore/Sources/GeniferCore/Local/` contains the curated catalog and Hugging Face client, hardware fitness policy, model installation service, managed runtime, subprocess/worker supervisor, and local MLX provider.
- `GeniferApp` wires both providers into the studio; replaces blocking onboarding with inline OpenRouter recovery; adds Local browsing, install/remove/retry controls, fitting size presets, Settings token/storage controls, local result metadata, and source-aware repeat/history actions.
- The app bundles `GeniferApp/Resources/LocalRuntime/worker.py`, `catalog.json`, and an exact wheel-only `requirements.txt`. `scripts/prepare-local-runtime.sh` prepares the official arm64 uv executable with a pinned archive and executable checksum. The generated binary is ignored by Git and is recreated by `just generate`. XcodeGen and the GitHub build workflow include the runtime resources. No checkpoint weights are committed.
- `scripts/test-local-worker.py` exercises the Python protocol with fake inference. `scripts/smoke-cloud.py` is a loopback-only OpenRouter fixture for the remaining GUI regression work; it has not yet been launched or exercised.

## Qualification evidence

Physical Mac used for qualification: Apple M2, 16 GiB unified memory, macOS 27.0.1 (26A434). The runtime floor is macOS 15 based on the target wheel tags. The cloud application's deployment target is still macOS 14.

| Checkpoint | Model bytes | Verified configurations |
| --- | ---: | --- |
| FLUX.2 Klein 4B Q4 | 4,619,699,678 | 512×512 and 1024×768; prompt generation and one qualified PNG reference |
| FLUX.2 Klein 4B Q6 | 6,594,676,034 | 512×512 prompt generation |
| Z-Image Turbo Q4 | 5,902,983,962 | 512×512 and 1024×768 prompt generation |

All three pinned public Apache-2.0 variants passed required-file integrity checks and real offline generation. Both FLUX.2 Q4 edit presets passed. A repeated seed-42 FLUX.2 512×512 run produced an identical PNG. The conservative memory policy sums measured worker peak RSS and MLX peak allocation, applies 20% headroom, and reserves the larger of 3 GiB or 25% of physical memory for the OS. The working-set cap on the qualification host is 12,713,115,648 bytes. The normal Z-Image configuration fits narrowly under this policy; on lower-memory hardware the small preset may be the only fitting one.

The precise runtime versions, wheel hashes, source licenses, footprint and test commands are in [runtime qualification](qualification/runtime.md). [Checkpoint qualification](qualification/checkpoints.md) records immutable revisions, model SHA/file manifests and measured profiles. The raw `profiles/` JSON records and packaged-worker JSONL are retained with the change. The tested runtime is uv 0.11.17, managed CPython 3.12.13, MFLUX 0.25.0, and MLX/MLX Metal 0.32.2 with 60 binary packages. Runtime setup and inference work without system Python.

## Verification performed

- `just test` most recently passed **34 tests in 12 suites**, including local routing, hardware fitness, public/gated/offline metadata, serialized state/history, Keychain independence, checkpoint verification and retry, runtime setup and cancellation, subprocess exit/cancellation, fake worker supervision, and offline local filename/history behavior.
- `python3 -B scripts/test-local-worker.py` passed 4 protocol validation tests.
- `just generate` succeeded. Universal Release compilation succeeded with both `arm64` and `x86_64`. The app bundle's `LocalRuntime/uv` was arm64 and matched SHA-256 `94fee727893cd7a6020fb9167c859f4ac6d8efa03c711dd2cd3b604984c577d7`. `codesign --verify --deep --strict` succeeded. The packaged worker's Metal health check and real FLUX.2 Q4 JSON protocol run passed (loading, encoding, four step events, decoding and completion).
- `openspec validate local-mlx-generation --strict` and `git diff --check` passed during the implementation.
- Several small edits were made after the last successful Release build and 34-test run. The newest source-scoped installed-first ordering helper and its test, and the loopback cloud smoke configuration/fixture, have not been rebuilt or run. The chunked URLSession downloader was compiled and the mock library tests passed, but the GUI smoke used the earlier byte-stream implementation. Re-run the full tests and rebuild before treating the current working tree as verified.

## Packaged GUI smoke test

The Release app was launched with an explicit temporary support root `/tmp/genifer-mlx-smoke-20261221` and independent temporary Keychain accounts. The test output directory was also inside that root, with smart naming enabled to verify local naming bypass. Regular Genifer settings, provider credentials and image folders were left untouched.

Verified through the running app:

1. Fresh launch without either credential entered the main studio directly. OpenRouter showed `Set API Key…`, Local and History were immediately accessible, and unready local models could not generate.
2. Local displayed three qualified variants. The selected FLUX.2 Q4 variant and Local source persisted through an app relaunch. A draft survived switching Local → OpenRouter → History → Local.
3. First-time download displayed the combined runtime/model disk disclosure and provisioned the isolated managed environment. A subprocess pipe issue initially left setup apparently stalled after package installation; closing the parent's duplicate pipe descriptors fixed it. Tests cover subprocess exit and termination. On retry the app successfully activated the runtime manifest and started model transfer.
4. At 1.07 GB transferred, cancelling FLUX.2 Q4 returned the row to Retry; retry reused the ready runtime and eventually verified and activated the complete 4.62 GB revision. The installed model became ready and Generate enabled. No API credentials were required.
5. Selected 512×512, started inference, observed step progress, cancelled at step 1 and reran. No history or output existed after the cancelled run. The rerun produced `2026-12-21-154047.png` in the isolated output directory. The PNG was verified as 512×512; its history entry contained source `local`, model `local:flux2-klein-4b:q4`, exact revision `794cd159538149ad9830848508c31f0ea7088e58`, seed `2296576`, and PNG format. Timestamp naming succeeded even with smart filenames enabled. One successful image/history entry remained.
6. With the local result displayed, switched to the credential-free OpenRouter pane and clicked Re-generate. The app restored Local, the exact model, 512×512 configuration and seed, and progressed through local denoising. The repeat was cancelled at the user's request after step 4. An identical result from this GUI repeat was therefore not verified. The successful earlier image and history remain intact.

The smoke root currently has a validated runtime manifest and installed FLUX.2 Q4 revision. The app remains open and idle with the cancelled status and earlier result visible. No test worker or transfer was intentionally left running. The temporary qualification snapshots, runtimes and smoke roots under `/tmp` were deleted after verification. Nothing was left in the app's real `~/Library/Application Support/Genifer` folder.

## Remaining tasks and resume order

Use `$openspec-apply-change local-mlx-generation` to resume. Check the existing files and current task state before making further edits.

| Task | Implemented / observed | Remaining verification |
| --- | --- | --- |
| 4.3 | Python worker with explicit local snapshots, revision/configuration validation, progress, and both family adapters. Direct GPU qualification verified both families and FLUX editing, and the packaged worker ran FLUX. | Run real packaged Z-Image worker, exercise the packaged FLUX reference path, and extend fake protocol checks for reference constraints, output metadata, and progress. |
| 4.5 | Local provider preflight, library/runtime/hardware/worker integration. Real packaged FLUX generation and cancellation passed. | Add direct provider fixture cases for unknown/uninstalled IDs, incompatible runtime, changed fit, and offline-only dispatch. |
| 5.1 | Independent providers, no blocking onboarding; no-key GUI launch and source switching verified. | Save/clear temporary OpenRouter credentials against loopback mock and verify Local unaffected; verify independent discovery error states. |
| 5.2 | Source picker, persisted local selection, draft/history navigation verified. | Re-run tests for new stable installed-first ordering helper, verify mixed favorite and filter order in the current build. |
| 5.3 | Local rows, details/actions, installation and fitness; actual download/cancel/retry proven. | Verify remove/repair and installed ordering across multiple downloads, gated recovery, and detail UI (including no duplicate size labels). |
| 5.4 | Settings token/storage fields; runtime setup disclosure and no-key download proven. | Exercise Settings token save/clear and reveal/storage accounting in packaged UI; gated-specific access recovery. |
| 5.5 | Composer size/seed/reference controls, unready Generate disabled; real progress and cancel/rerun. | Verify fitting smaller-only preset and pressure change before dispatch, reference attach limits, shortcuts, and preserve context across source switch during inference. |
| 6.1 | Local naming/history and actual PNG metadata proven with smart filenames enabled; mock local naming avoids cloud. | Explicit failed/cancelled save/history regression cases on the latest build. |
| 6.2 | Source-aware results/repeat/history; repeat from OpenRouter routed back to Local and preserved seed. | Complete repeat output, Vary Seed, reuse removed-revision recovery, and reference editing in packaged UI. |
| 7.1 | Project/CI/README updated; universal build, packaged resources, signature and worker health checked. | Re-run latest `just test`, Python protocol tests, `just generate`, Release universal build, signature/resource/archive verification. Consider a bounded conditional real health check on a GPU-capable CI runner. |
| 7.2 | Clean test-root runtime provisioning, one Q4 GUI installation, transfer cancellation/retry, source restore, local image save, inference cancellation/rerun. | Download Z-Image Q4 using the current chunked downloader, restart and verify both installations, generate with Z-Image and exercise FLUX reference editing, verify removal and history recovery, confirm disk accounting and offline privacy. |
| 7.3 | Existing OpenRouter core tests pass; no-key navigation verified; macOS 14 universal build target preserved. | Run loopback mock GUI cloud discovery/pricing/generation/cancel/smart names/favorites/settings/history, credential clearing and source switches. Verify final build and spec validation. |

Additional verification for checked tasks: the newest chunked downloader should be exercised with a real download, and worker supervision should receive explicit fake cases for cancellation during decode and late completion after cancellation. Re-check readiness/repair handling if the app is terminated between staging rename and manifest activation. These are follow-ups to the tests already completed, not claims that the specific scenarios were observed.

### Suggested continuation commands

```sh
just test
python3 -B scripts/test-local-worker.py
just generate
xcodebuild -project Genifer.xcodeproj -scheme GeniferApp -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO build
openspec validate local-mlx-generation --strict
```

To continue the isolated GUI smoke, use the existing test root or a new temporary root. The packaged app accepts `GENIFER_SMOKE_ROOT` only when explicitly supplied; it derives separate test credential accounts. `GENIFER_SMOKE_CLOUD_URL` can direct that isolated app to a loopback-only test service. Launch `python3 -B scripts/smoke-cloud.py` to serve `http://127.0.0.1:48763` and use a temporary dummy token in the smoke app. This fixture must never be pointed at live user credentials. The test hook and fixture were added near the end of the session and still need a build/run check.
