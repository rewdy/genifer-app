# Design

## Context

Genifer is a macOS 14+ SwiftUI app with an independently testable Swift package. The current universal `.app` supports Apple Silicon and Intel. `GeniferCore` has `ImageProvider`, `ModelRegistry`, `GenerationService`, `ModelInfo.source`, `ModelAvailability`, `GenerationEvent`, `PickerFilters.source`, and a reserved `AppPaths.modelsDirectory`. These seams were intentionally added during Pass 1. Today `AppModel.start`, `refreshModels`, `clearAPIKey`, and the sidebar's empty states still assume that model discovery requires an OpenRouter key. `ModelRegistry` indexes provider models but currently falls back to its first provider for unknown IDs. Both need adjustment for independent providers.

The existing `GenerationService` saves image bytes and creates history entries. It also invokes a separate text completion for smart filenames, currently via the OpenRouter registry. The local path must avoid that call. History currently stores cloud-style model IDs without local revision or effective pixel dimensions.

## Goals / Non-Goals

- Keep SwiftUI, model selection, validation, save/preview/history, and UI-independent tests as the common app architecture.
- Use MLX for image inference and reuse a maintained generation implementation with a privately managed runtime. Preserve existing cloud compatibility on Intel and older macOS.
- Ensure the catalog offers only qualified combinations of model format, runtime, and generation presets, and provide a usable offline path after installation.
- Keep one generation in progress at a time. Multi-job scheduling, training, custom checkpoint installation, and a redesign of History are deferred.

## Decisions

### 1. MFLUX in a separate worker process

MFLUX provides a wider range of supported MLX diffusion architectures than the individual native Swift ports researched during exploration. Use its Python API from a small Genifer-owned worker, with pinned package versions. Keep the inference dependency outside `GeniferCore`'s SwiftPM dependency graph. An isolated process lets the app recover from Metal initialization failures, allocation failures, or worker crashes and guarantees there is a way to reclaim resources by terminating the worker.

Alternatives considered include integrating `mlx-swift` with family-specific diffusion libraries (smaller distribution surface but substantially more implementation and catalog work), and relying on an external running server or system CLI (adds user setup and makes lifecycle/compatibility difficult to control).

```text
  SwiftUI studio
         |
     AppModel
         |
  ModelRegistry ------> OpenRouterClient ------> OpenRouter API
         |
  LocalMLXProvider
         |
  Worker supervisor ----> isolated MFLUX worker ----> MLX / Metal
         |                       |
  Model library                verified local snapshot
         |
  Hugging Face catalog / downloads

  Both providers --> GenerationService --> preview, saver, history
```

The worker accepts a structured, versioned request over stdin and emits newline-delimited JSON events over stdout; logs go to stderr. The Swift provider validates message schema and paths, maps status and step events to `GenerationEvent`, and reads the completed image from a unique private temporary directory. Use `Process` with explicit executable and arguments; never interpolate prompts or paths into shell commands. Save only verified result bytes through the existing saving service. Reference data is written to this same private temporary workspace for the worker, then cleaned up on terminal outcomes.

Start with one worker per generation, using the already installed environment. This guarantees memory and file handles are freed after completion or cancellation. If measurements show a material cold-load penalty, a future resident worker can reuse model weights without changing the provider or wire contract. Cancellation closes the active operation, sends a cooperative cancellation/termination signal, waits a bounded grace interval, then terminates the owned process if necessary. Swift must drain both pipes and handle premature exit, malformed events, output missing after exit, and cancellation racing with result delivery. Never create history or persist a partial output when a cancelled run wins that race.

### 2. Provision a private, pinned runtime on demand

The main app remains a universal macOS bundle. Do not link MLX as a dependency of the cloud-only executable or require system Python. Include a pinned, integrity-verified Apple Silicon `uv` executable as an app resource (or verified release asset if necessary for packaging), a worker entry point, and a locked dependency manifest. Use `uv`'s managed Python capability to obtain a tested native arm64 Python release, create a private environment, install the exact locked MFLUX, MLX and transitive packages, then perform a self-test handshake including runtime and Metal device detection. Pin the Python patch level, uv release, MFLUX release, resolved wheel hashes and dependencies in the implementation; choose the exact qualified releases during the runtime spike. Use wheels available on the supported macOS version; no compilation or developer tool installation at runtime.

Control uv's config, Python install, cache, environment, executable locations, and package inputs explicitly. Require managed Python, bypass ambient user configuration, avoid shell integration, and keep PATH, system Python, Homebrew, and user package environments untouched. Install into a version-specific final path, since Python environments may contain absolute interpreter links and script paths. Mark it active only after verification by an atomic manifest update; avoid relocating an already-generated virtualenv. Cancel or failed setup leaves the previous active runtime and downloaded weights intact. Reuse compatible installations across launches. Test on a clean Apple Silicon Mac with a packaged `.app` and no preconfigured Python. Do not execute package installation during generation.

MLX itself supports Apple Silicon. Current published Python wheels require macOS 15+, so use macOS 15 as the initial local-runtime minimum unless the chosen supported locked wheel set qualifies a different minimum. The cloud app's deployment target remains macOS 14, and Local appears with an unsupported-device explanation on Intel or older OS versions. Confirm wheel tags, import and GPU self-test before enabling models. See [MLX installation](https://ml-explore.github.io/mlx/build/html/install.html), [uv managed Python](https://docs.astral.sh/uv/concepts/python-versions/), and [uv storage](https://docs.astral.sh/uv/reference/storage/).

First selection of Download presents the combined estimated setup and model disk usage if setup is required, then an app-managed progress and cancel flow. Setup requires network access, but catalog browsing can begin independently of the engine. A setup retry must not restart a completed download. Settings exposes installed bytes and can reveal the model directory; model removal is handled per variant in the browser. Runtime activation must never discard the previous usable runtime or model files when upgrading. Runtime installation and upgrades occur only on an explicit local setup/download action so cloud-only users pay no installation cost.

### 3. Catalog ownership, qualification, and revisions

Use Hugging Face for model metadata and immutable checkpoint snapshots. `mflux-community` is the primary weight source, with a curated manifest shipped with Genifer as the authority for model variants supported by the worker. Query Hugging Face repository metadata and file trees for available revisions, public/gated status, licenses, file sizes, and integrity metadata. Catalog refresh is cached and failures must preserve cached qualified entries and installed models. The bundled manifest is usable even if the service cannot be reached. Add new compatible variants by updating catalog data and qualification, without changing the UI architecture. Do not automatically treat an arbitrary Hugging Face `mlx` tag as a supported runtime model. Model repositories may have different tensor naming, component layouts, quantization and licenses despite similar tags.

Each supported variant records:

- Stable local ID (namespaced, e.g. `local:flux2-klein-4b:q4`), family, display name, Hugging Face repo and qualified full revision hash.
- Quantization, license identifier and source link, supported command/pipeline and expected checkpoint layout, required component files, sizes and integrity metadata. Only allow model data/config formats required by the qualified adapter, never execute remote repository Python or custom code from a model.
- Qualified request capabilities including accepted reference limits and media types, size/aspect presets and model-specific inference defaults. For MFLUX, the `mflux-capabilities` JSON command can inform/validate options, but it is not a substitute for testing a specific checkpoint and runtime combination. See [MFLUX capability implementation](https://github.com/mflux-community/mflux/blob/main/src/mflux/cli/capabilities.py).
- Measured per-configuration peak memory profiles and supporting evidence (worker version, revision, output dimensions, quantization, reference-count assumptions, low-memory/precision modes and host characteristics).

Start with these two Q4 variants, and qualify at least one higher-precision variant if it can run on available test hardware. The initial selection of checkpoints is grounded in real pre-converted artifacts. File sizes quoted below are indicative from the model cards; compute exact required bytes from pinned file manifests, including all required dependencies, at implementation time.

| Family | Example checkpoint | Approximate weights | Initial capability targets |
| --- | --- | ---: | --- |
| FLUX.2 Klein 4B | [mflux-community/flux2-klein-4b-mflux-q4](https://huggingface.co/mflux-community/flux2-klein-4b-mflux-q4) | 4.6 GB | Text-to-image, seed, qualified image editing/reference input |
| Z-Image Turbo | [mflux-community/z-image-turbo-mflux-q4](https://huggingface.co/mflux-community/z-image-turbo-mflux-q4) | 5.9 GB | Text-to-image, seed, size/aspect presets |

Krea 2 and other families can be added by the same qualification process later. A model card's advertised license travels with converted weights; surface it and link to its origin. Public ungated weights need no credentials. Some gated repositories require accepted model-specific terms and a user token; provide the model page and read-token Settings action (see [Hugging Face gated models](https://huggingface.co/docs/hub/models-gated)). Pass the token only to the download client when needed, never on a command line, in logs, global HF credential files, or inference worker requests. OpenRouter credential and discovery remain separate. Use explicit local paths and offline mode for inference so neither missing components nor a changed upstream revision causes implicit downloading.

### 4. Hardware fitness separate from installation state

Do not infer peak memory from checkpoint bytes alone. Runtime load and decoding peaks can be materially higher than the size of weights, and resolution, reference count, precision, and memory modes change the budget. MFLUX documents large memory differences across configurations; for example, [FLUX.2](https://github.com/mflux-community/mflux/blob/main/src/mflux/models/flux2/README.md) has independent weight and decode-memory considerations. Qualify each exposed preset using real model runs on available Apple Silicon hardware. Collect measured worker peak memory including non-MLX allocations and transient phases along with MLX peak allocation (`get_peak_memory`) and wall time; profile text-to-image and advertised reference-edit paths. Do not extrapolate an optimistic numeric guarantee from a different engine or unknown hardware. Unmeasured configurations remain Unknown/unavailable for download. No claim of guaranteed runtime success is made even for qualified estimates.

Use a hardware service with injectable inputs (`ProcessInfo.physicalMemory`, platform/OS, Metal `recommendedMaxWorkingSetSize`, memory-pressure event source, and filesystem capacity on the model directory's volume). MTLDevice working set is a performance guideline, not dedicated VRAM or a hard capacity (see [Apple documentation](https://developer.apple.com/documentation/metal/mtldevice/recommendedmaxworkingsetsize)). Use `URLResourceValues` volume capacity for the destination, with total remaining model bytes + runtime footprint when applicable + bounded download/verification workspace and a guard against filling the volume. Re-read at download start and during transfer. Keep enough free space for operating-system working storage; do not treat swap as additional healthy inference memory. Evaluate current memory pressure before submission and use a conservative policy with a documented reserve from total physical memory.

Proposed initial policy, subject to measurements: budget = smaller of recommended GPU working set and physical RAM after reserving the larger of 3 GiB or 25% for the OS/other apps. Treat a qualified peak plus a 20% estimation allowance within the budget as fitting. Use Recommended for the normal default configuration that fits, May be slow when only a qualified smaller/low-memory configuration fits, Unsupported when no qualified configuration fits or installation is impossible, and Unknown if the required measurements or hardware signals are missing. Critical memory pressure blocks generation temporarily; otherwise avoid relying on a volatile single free-RAM counter. These thresholds are proposed tunable policy constants, not model requirements, and must be evaluated during the qualification tasks. Never mislabel fit based on disk size or chip name alone.

Display reasons in model detail (e.g., insufficient storage or a smaller resolution required). Make the most suitable/highest qualified fitting precision variant discoverable within its family, while retaining variants as stable list entries and allowing the user to select a different fitting variant. A fit badge does not replace download/runtime readiness: downloaded models can still be temporarily unsuitable. Re-evaluate on tab entry, download/install completion, memory pressure updates, and immediately before running. Keep benchmark data fixture-driven for unit tests; CI must not download huge models on every push.

### 5. Explicit download and installation lifecycle

Use a model-library service as the sole writer of model installation state. Store assets under the existing `AppPaths.modelsDirectory`, with variant/revision-specific staging and final directories, plus a versioned manifest. Use Hugging Face file/revision metadata and a controlled downloader with resumable, cancellable transfers where supported (native `URLSession` or a pinned Hugging Face download helper reporting structured progress). Avoid storing duplicate full snapshots in ambient HF caches; set cache/storage locations to app-owned paths. Track verified files and transferred bytes, reserve estimated remaining bytes before accepting transfers, recheck space before large writes, and allow download retry to reuse verified files. Keep partial staging directories distinct from ready installations, validate every required component and checkpoint layout, and publish readiness through atomic install metadata only after all validation succeeds. Prefer checksum verification from registry metadata for large weight blobs. Reconcile installed manifest with required file presence, sizes and stored integrity status on launch, and re-verify on repair/changed files.

Runtime status and model status are independent. Model status transitions from available to downloading, verifying, installed or failed/cancelled, with retry and removal transitions. Use serialized state updates for operations targeting the same variant. Keep in-progress downloads in the unified list even when switching provider tabs; prevent duplicate requests, preserve valid partial files and recover after app interruption. Confirm model removal, block it while the model is in use, and remove only that variant's app-owned files and any unreferenced shared assets. Persist the stable variant ID and exact revision separately; do not silently substitute a new revision for an existing download or purge old models simply because the catalog changes.

### 6. Source-aware registry and sidebar

Register independent cloud and local providers. Use stable namespaced local IDs, with existing OpenRouter IDs unchanged. Registry discovery publishes per-provider results and errors so missing OpenRouter credentials do not hide local results; eliminate `providerFor` fallback for image requests. Dispatch by selected source and exact model identity and validate model readiness at submission. Local pricing is free without a network pricing lookup. Continue cloud-only pricing refresh and the existing daily pricing cache; keep local readiness and downloads visible independently. Add a local generation-options structure for resolved dimensions/qualified preset and effective inference configuration to the existing provider-neutral Draft/GenerationRequest/GenerationResult paths; optional defaults preserve cloud callers. Keep aspect ratio/seed/reference validation and result saving shared. The local worker advertises only qualified capabilities; no arbitrary width/height, step count, LoRA controls, training or untested options in this change.

The Models | History segmented picker stays in place, and a second segmented picker appears only within the Models pane.

```text
  +-------------------------------+
  |     Models   |   History      |
  | OpenRouter   |   Local        |
  | Search models                 |
  | [Refs] [Seed] ...             |
  | * FLUX.2 Klein 4B Q4          |
  |   Installed | Recommended     |
  |   Z-Image Turbo Q4            |
  |   5.9 GB | Recommended   [v]   |
  |   Example higher precision     |
  |   Unavailable | Memory        |
  +-------------------------------+
```

Maintain the source selection separately from clearable filters. Within Local, stable-partition installed vs other entries first, then favorites within each group, then catalog order; active transfers and unavailable variants remain in the same list with clear status/actions. No additional segmented control for installed/downloadable states. Show model detail/actions without forcing a download on selection. Preserve prompt, compatible options and existing results on source switch. Store last chosen source and last model per source, defaulting fresh installations to OpenRouter. If the remembered model is absent or not usable, restore selection appropriately or disable Generate until the user chooses a ready model. A browse-only selection must never cause a request for a previously selected hidden cloud model. Track generation/result identity separately from current sidebar selection throughout an active run.

Remove blocking `showOnboarding` sheet. OpenRouter pane without a key shows only the inline `Set API Key…` recovery action; saving key refreshes cloud models and clearing it affects only cloud state. Local can show public catalog without either credential. Gated models offer model-specific access recovery and optional HF read-token Settings. On older macOS/Intel, Local shows an explanatory compatibility state. Both tabs and History remain navigable. Core routing, source state and catalog remain independent of Settings UI availability.

### 7. Persistence and offline workflow

Use optional Codable fields with tolerant defaults to extend `AppState` (source and per-source model IDs), `HistoryEntry`, and `GenerationOutcome`. Resolve previous `lastModelID` as the cloud selection during migration; no separate migration of favorites IDs is needed for current cloud entries. Preserve full history and old settings including existing keychain service/account. Introduce a distinct HF credential account and never write it to settings JSON. Ignore the old onboarding flag for navigation. Persist install and runtime manifests independently of user settings and image history. Atomically publish changes and reconcile file state after launch or interruption.

For a local result store provider, stable variant ID, exact checkpoint revision, resolved generation dimensions and actual engine settings, runtime version, seed and result path. This permits Reuse and Re-generate/Vary Seed to restore the correct source and compatible parameters even if the user switches the current browsing source; no cloud fallback when a local model is absent. Reuse of a removed model restores prompt and displays a recovery state instead of implicitly selecting another provider. `GenerationService` must select naming behavior by the original generation request's source, bypassing cloud smart filename generation for local results even when the user changes source mid-run. Existing cloud smart naming, output directory validation, collision avoidance, saving/history opt-out, preview, and desktop actions continue through their existing services. Local generation uses timestamp naming and zero provider charge. Test the complete local path with the network disabled and both credentials absent.

### 8. Release and verification strategy

Keep existing `swift test --package-path GeniferCore` fast without MFLUX installed by injecting catalog, hardware, filesystem, install/download, and worker transports. Test controller state ordering, no-key startup, status/retry/cancellation, migration, routing and offline naming using mocks. Add Python worker protocol and configuration tests with fake inference wherever possible. GitHub Actions continues universal app builds and core tests, verifies the packaged pinned worker/bootstrap distribution and arm64 helper resources, and runs bounded setup/worker self-test smoke checks on an appropriate Apple Silicon runner if GPU access is available. Do not rely on GitHub's virtualized Metal as proof of generation support, do not require model downloads or user tokens in ordinary CI, and do not package weights in release artifacts. Qualify actual image generation on a physical compatible Mac using the app-managed installed runtime. Test fresh setup without system prerequisites, install/cancel/retry across relaunch, generate offline, edit with references for qualified variants, cancel during inference, recover from worker failure, remove model and confirm old history remains usable.

## Risks / Trade-offs

- Python runtime and dependencies add setup time and storage → install only for Local use, disclose estimated space, pin dependencies and validate the exact runtime. Test a packaged app on a clean Mac because virtualenv relocation and native wheel compatibility can fail unexpectedly.
- Model format and API drift → pinned snapshots and versions, capability contract tests, local-only generation mode, no remote code execution, manifest-controlled model families.
- Memory underestimation can cause system pressure → qualify presets by measurement, maintain headroom, use lower-memory worker configs and recheck before inference, recover from allocation failure via process isolation.
- Slow startup for each generation → measure cold-load overhead; isolate worker now with a protocol suitable for resident reuse in a later change.
- Download interruption or model corruption → verified staging, atomic readiness, restart reconciliation, cancel/retry and explicit repair/remove actions.
- Existing cloud-only universal release must continue to work → keep MLX dependencies out of the main app executable/Swift core dependency graph, and ensure Local compatibility is checked before native worker setup.

## Migration Plan

Deploy updated app with the bundled qualified catalog, runtime bootstrap resource, and versioned worker protocol. Existing users enter the studio with their saved OpenRouter selections, settings, favorites, and history intact. Fresh users can choose a source without onboarding. Local setup begins only on explicit local setup/download and stores models/runtime outside the app bundle. If the new runtime/setup fails, app and cloud functionality remain available. A later app update can reuse verified compatible model snapshots, and legacy builds will ignore newly added optional JSON fields and app-owned local directories.

## Open Questions

- Exact compatible Python, uv, MLX, MFLUX versions and dependency lock hashes are to be selected and verified during the initial packaged-runtime spike. The approach and interface remain fixed.
- Exact measured memory profiles, final initial qualified size presets/precision variants, and runtime footprint are determined during calibration. Catalog claims and fit statuses must reflect resulting empirical evidence rather than guessed sizes.
