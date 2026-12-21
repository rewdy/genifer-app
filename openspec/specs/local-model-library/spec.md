# local-model-library Specification

## Purpose

Discovers downloadable MLX image model variants, evaluates their suitability for the current Mac, and manages their local installation lifecycle.

## Requirements

### Requirement: Qualified MLX model catalog

The Local browser SHALL enumerate a curated catalog of MLX image model variants that the supported runtime can execute. Each variant SHALL have a stable identity, display name, original model family, checkpoint source and revision, quantization, license, generation capabilities, and download size when known. The initial catalog SHALL include qualified pre-quantized FLUX.2 Klein 4B and Z-Image Turbo variants. Variants SHALL be offered for download only when their checkpoint format, runtime configuration, and memory profile have been qualified. Additional variants SHALL be discoverable through catalog updates without introducing unsupported model architectures.

#### Scenario: Browse supported models without an account

- **WHEN** a user opens Local without any saved API credentials and the public catalog is reachable
- **THEN** the catalog shows available public model variants and their download sizes, quantization and license information

#### Scenario: Unsupported checkpoint is excluded from installation

- **WHEN** a newly published MLX checkpoint has no qualified runtime configuration
- **THEN** Genifer does not offer it as an installable model

#### Scenario: Catalog data unavailable offline

- **WHEN** catalog refresh fails or the network is unavailable
- **THEN** cached catalog information and installed models remain visible and usable, and the failure offers a retry without blocking installed models

### Requirement: Hardware fitness assessment

The system SHALL assess each qualified variant and generation configuration against Apple Silicon and OS support, measured peak memory requirements, physical unified memory, GPU working-set guidance, current memory pressure, and free capacity on the actual installation volume. Download size and peak generation memory SHALL be evaluated separately. Fitness SHALL be expressed as Recommended, May be slow, Unsupported, or Unknown, with human-readable reasons. The app SHALL identify a qualified conservative configuration for marginal hardware where feasible. Unsupported or unqualified configurations SHALL be blocked and still visible in the catalog. Fitness SHALL be re-evaluated before installation and generation.

#### Scenario: Qualified model fits comfortably

- **WHEN** a model's qualified memory profile and remaining download fit within the hardware and storage budget with headroom
- **THEN** the model is labeled Recommended and can be downloaded or used when installed

#### Scenario: Marginal model can run with a conservative profile

- **WHEN** a regular generation configuration exceeds the recommended memory budget but a qualified lower-memory configuration fits
- **THEN** the model indicates May be slow, explains the trade-off, and offers the fitting configuration

#### Scenario: Insufficient disk space or unsupported hardware

- **WHEN** remaining installation size plus required workspace exceeds available disk capacity, or the runtime cannot execute on the device
- **THEN** downloading is disabled and the reason is displayed; OpenRouter remains independently available

#### Scenario: Unverified memory requirements

- **WHEN** a variant lacks sufficient evidence for a reliable peak memory estimate
- **THEN** the app reports Unknown and does not represent the variant as fitting or offer it for installation until qualified

#### Scenario: Memory pressure changes after installation

- **WHEN** a previously fitting installed model is selected while current memory pressure prevents a qualified safe configuration
- **THEN** its installed status remains intact, and generation is blocked with a recoverable reason until the device can run it

### Requirement: Explicit model installation and verified progress

The app SHALL download the files for the user-selected model variant and pinned revision only after the user chooses Download. It SHALL disclose required disk space, including first-time runtime setup when applicable, and report byte-based progress for known totals. It SHALL allow cancellation and retry of interrupted downloads, reuse valid partial data where supported, and keep partial files separate from ready installations. A model SHALL become ready only after all required files are present and their expected metadata or integrity values are verified and the runtime accepts the checkpoint format.

#### Scenario: Successful download becomes selectable

- **WHEN** the user downloads a fitting model and its required files pass verification
- **THEN** its status becomes installed, it becomes selectable for generation, and it moves into the installed-first portion of the Local browser

#### Scenario: Interrupted or cancelled transfer

- **WHEN** the user cancels a download or connectivity fails midway
- **THEN** the operation stops, the variant does not become ready, and the user can retry without downloading already verified content again where supported

#### Scenario: Insufficient space during transfer

- **WHEN** free disk space is exhausted or a different download consumes reserved capacity
- **THEN** the download fails with an actionable storage error and no corrupt installation is selectable

### Requirement: Public and gated model downloads

Public ungated model files SHALL be downloadable without a Hugging Face token. If a selected repository requires authentication or model access, the app SHALL explain the requirement, provide an action to configure a Hugging Face token, and link to the model's access page when applicable. Adding or clearing the token SHALL affect Hugging Face requests independently of OpenRouter settings. Already installed models SHALL remain usable offline after token removal.

#### Scenario: Gated download requires access

- **WHEN** the user attempts to download a gated model whose files are inaccessible to the current credentials
- **THEN** the app shows an authentication or access action for that model and allows retry once access is granted

#### Scenario: Token removed after download

- **WHEN** a model is fully installed and the user clears the Hugging Face token
- **THEN** local generation from the installed files remains available with no authentication request

### Requirement: Installed model management

The app SHALL persist model installation status across launches, reconcile on-disk files with the recorded model revision, and expose disk usage and a Remove Download action. Removal SHALL target only the selected installed variant and unreferenced app-owned model files, protect models in active use, and preserve history and saved images. A missing or corrupt installation SHALL transition out of ready state with an option to repair or download again.

#### Scenario: Remove installed model

- **WHEN** the user confirms removal of an idle installed variant
- **THEN** its app-owned files are removed, its status returns to downloadable, and prior results remain in history and on disk

#### Scenario: Installed files missing on relaunch

- **WHEN** a recorded installation's required files no longer exist or fail verification
- **THEN** the app reports it as needing repair and prevents generation until it is repaired

#### Scenario: Attempt removal during generation

- **WHEN** the user requests removal of a model that is actively generating
- **THEN** removal is prevented until that generation finishes or is cancelled
