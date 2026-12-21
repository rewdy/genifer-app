# Proposal

## Why

Genifer currently relies on OpenRouter for image generation. Apple Silicon Macs can run a growing catalog of MLX image models on-device, giving users an alternative with offline generation, local control of prompts and references, and no per-image provider charge.

## What Changes

- Add an app-managed MLX inference provider using MFLUX. Genifer provisions an isolated, versioned runtime on demand through the GUI, with no prerequisite Python, Homebrew, terminal commands, or manual environment setup.
- Introduce a curated, downloadable local model catalog backed by Hugging Face. Start with FLUX.2 Klein and Z-Image Turbo pre-quantized MLX checkpoints, qualifying individual variants and generation settings before offering them for use. Show source, license, quantization, download size, and measured hardware fitness.
- Assess Apple Silicon and OS compatibility, available disk space on the model volume, unified memory, GPU working-set guidance, and current memory pressure. Explain unavailable or marginal models and offer a suitable lower-memory configuration when qualified.
- Manage downloads with explicit user initiation, progress, cancellation, retry, verification, removal, and persistent installed state. Installed models generate offline.
- Add an `OpenRouter | Local` segmented control within the existing Models tab. Keep the Models / History picker and current history presentation. Remember a model selection per source, preserve the prompt when switching, and pin downloaded local models before available models, with favorites first within each group.
- Replace blocking first-run API-key onboarding with provider-specific inline recovery. OpenRouter requires its own key; Hugging Face public model downloads need no token. Gated model access can prompt for a read token and link to the model's access page. Store credentials in Keychain.
- Reuse the existing composer, progress, preview, saving, and history workflows for local generations. Expose only supported local generation options, report zero provider cost, and keep local naming and generation offline.

### Deferred

- History sidebar redesign, multi-job queues, video, LoRA management, training, arbitrary custom checkpoint imports, additional inference backends, and remote inference servers.
- On-device text generation specifically for smart filenames. Local images use timestamped names until a local naming provider exists.

## Capabilities

### New Capabilities

- `local-model-library`: discover qualified MLX variants, assess hardware fitness, manage model downloads and persistent installation state, and remove models.
- `local-mlx-runtime`: provision, validate, and manage the private MFLUX runtime and execute cancellable offline MLX generation.

### Modified Capabilities

- `image-provider`: route cloud and local requests independently and expose local capability, readiness, pricing, and progress information.
- `model-browser`: source segmented control, source-specific authentication/error states, remembered selection, local variant information, and installed-first sorting.
- `storage-and-settings`: replace modal onboarding with source-specific connection, support optional Hugging Face credentials, remember source selection, and manage storage for local assets.
- `generation-studio`: local availability and hardware checks, qualified local sizing options, and deterministic generation progress/cancellation through the existing studio.
- `results-and-history`: preserve local model identity and generation parameters, reuse history across sources, and keep local smart filenames offline.

## Impact

- `GeniferCore` gains model catalog, hardware assessment, installation, runtime, and local provider boundaries. Existing workflow services and persistence remain the shared path for all providers.
- `GeniferApp` gains source switching and model download/setup management, with source-aware authentication and selection.
- A versioned app-managed MFLUX runtime adds a Python/MLX dependency on compatible Apple Silicon Macs. OpenRouter remains available on existing supported Macs, including Intel and older macOS versions.
- Release CI gains runtime bootstrapping and packaging verification without including model weights in the main app bundle or requiring OpenRouter/Hugging Face secrets.
