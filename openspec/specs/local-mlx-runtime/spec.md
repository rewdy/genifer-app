# local-mlx-runtime Specification

## Purpose

Provisions and operates an app-managed MLX image inference environment on supported Apple Silicon Macs, delivering isolated, cancellable offline generation.

## Requirements

### Requirement: Seamless managed runtime provisioning

Genifer SHALL install and manage a compatible, versioned MLX inference runtime on demand within its app-owned storage. Users SHALL be able to set it up from the GUI without already having Python, Homebrew, a terminal, developer tools, or administrator access. The UI SHALL explain first-time setup and display progress, cancellation and retry. Setup SHALL validate runtime readiness before marking the engine available. Failed or cancelled setup SHALL leave the app usable and support retry. The app SHALL never modify user-managed Python installations or require a system-wide package installation.

#### Scenario: First local download on a clean Mac

- **WHEN** a user chooses a fitting local model on a compatible Mac without a managed runtime
- **THEN** Genifer offers or initiates its disclosed first-time runtime installation, then continues the model download after setup succeeds

#### Scenario: Setup fails or is cancelled

- **WHEN** installing the runtime fails or the user cancels setup
- **THEN** Genifer indicates setup is incomplete, preserves other installed assets, and offers retry while OpenRouter and history remain accessible

#### Scenario: Unsupported Mac

- **WHEN** an Intel Mac or unsupported OS opens the Local browser
- **THEN** the app explains the hardware or OS requirement without attempting to install or run MLX

### Requirement: Versioned runtime lifecycle

The system SHALL use an app-qualified runtime version and dependencies throughout model setup and generation. Runtime upgrades SHALL be managed by Genifer, validated before activation, and SHALL preserve installed model weights and unrelated app data. Generation SHALL use a compatible active runtime and SHALL NOT depend on ambient system packages or automatically fetch runtime dependencies during an offline generation.

#### Scenario: Installed runtime reused

- **WHEN** the app is relaunched with a compatible, validated runtime already installed
- **THEN** the runtime is available locally without reinstalling Python or its dependencies

#### Scenario: Failed update preserves previous runtime

- **WHEN** a new runtime version fails installation or validation
- **THEN** the previous compatible runtime remains usable and the user can retry the update

### Requirement: Offline MLX generation through an isolated worker

The local provider SHALL generate images using MLX on the Mac from an installed, qualified checkpoint and local runtime. The worker SHALL accept the supported prompt, aspect/size configuration, seed, and reference images, and return an image with its actual seed and resolved generation parameters. The app SHALL permit one active generation at a time. Local generation SHALL run independently of the GUI, without contacting OpenRouter, Hugging Face, or another service for inference, naming, dependencies, or weights. No cloud fallback SHALL occur on local generation failure.

#### Scenario: Offline generation after provisioning

- **WHEN** a supported model and runtime are fully installed and the Mac has no network connection or API keys
- **THEN** the user can enter a prompt, generate a PNG image locally, and save it through the same workflow used for cloud images

#### Scenario: Model accepts reference images

- **WHEN** a qualified local editing model supports attached reference images and the user submits valid references
- **THEN** the worker receives them locally and returns an image through the existing preview and save workflow

#### Scenario: Local failure does not use cloud fallback

- **WHEN** a local worker cannot load a model or fails processing a prompt
- **THEN** the app shows the local error, retains the draft, and does not submit the prompt or reference images to OpenRouter

### Requirement: Worker progress, cancellation, and recovery

The local provider SHALL report model loading, inference step progress when available, decoding, completion, cancellation, and actionable failure. The worker SHALL respond to cancellation promptly and release model resources, with termination and recovery available when cooperative cancellation fails. Worker crashes, malformed responses, and out-of-memory errors SHALL return the UI to a usable state, preserve the draft and existing results, and allow retry when recoverable. Partial worker output SHALL NOT be recorded as a successful image.

#### Scenario: Step progress displayed

- **WHEN** the local worker is running denoising steps and can report completed and total steps
- **THEN** the composer displays determinate generation progress and remains responsive

#### Scenario: Cancel during local inference

- **WHEN** the user cancels a local generation during loading, inference, or decoding
- **THEN** the worker stops the operation, releases its resources, and the UI returns to idle with no new history entry for the cancelled job

#### Scenario: Worker fails from resource exhaustion

- **WHEN** a worker exits unexpectedly or encounters an allocation failure
- **THEN** Genifer stays open, reports the failure and possible recovery, and supports a fresh worker for the next valid generation
