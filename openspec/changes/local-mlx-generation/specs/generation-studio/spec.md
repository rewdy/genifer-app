# Spec Delta

## MODIFIED Requirements

### Requirement: Single-window capability-adaptive studio

The main window SHALL present a single-window split layout pairing the model/history sidebar with the preview canvas and a prompt-plus-options composer. The composer SHALL dynamically show controls only for capabilities supported by the active model (aspect ratio, seed, transparent background, animated GIF, reference images, and qualified local image size presets) and SHALL hide unsupported controls. Switching to a model that does not support an active toggle (such as animated GIF or transparent background) SHALL clear that toggle for requests sent to the new model. Switching between sources SHALL preserve the prompt and compatible options and update active model identity. Local image dimensions SHALL be limited to combinations qualified for the installed variant and current hardware, with a fitting default provided.

#### Scenario: Controls adapt to model capabilities

- **WHEN** the user switches between a model with aspect ratios, seed, and references and a minimal text-to-image model
- **THEN** the options bar shows only the controls advertised by the currently selected model

#### Scenario: Switching hides unsupported toggles

- **WHEN** animated GIF or transparent background is enabled and the user switches to a model without that capability
- **THEN** the unsupported toggle is hidden and omitted from subsequent requests

#### Scenario: Local size selection

- **WHEN** a downloaded local model has several qualified size presets but only the lower-memory preset fits the current Mac
- **THEN** the composer offers the supported fitting preset and explains why larger sizes are unavailable

### Requirement: Non-blocking generation with progress and cancellation

Generation SHALL run asynchronously without freezing the UI, SHALL display progress status (indeterminate for cloud providers and determinate step progress for local providers when available, with distinct loading and decoding statuses), and SHALL provide a Cancel button (and `Esc` shortcut while focused) that aborts the underlying request. Failures SHALL display an actionable message classified by kind, offering Retry only for retryable failures. Only one generation SHALL be active at a time. The active request's provider, model variant, revision, and parameters SHALL remain fixed for its duration regardless of subsequent browsing or selection changes.

#### Scenario: Cancel aborts in-flight generation

- **WHEN** the user clicks Cancel during an active generation
- **THEN** the request is aborted promptly, the UI returns to idle with the prompt preserved, and a cancelled status is shown

#### Scenario: Failure shows actionable message and conditional retry

- **WHEN** a generation fails with a retryable error (e.g., server failure) versus a non-retryable error (e.g., invalid key or insufficient credit)
- **THEN** Retry is offered only for retryable failures and the error message tells the user how to fix it

#### Scenario: Local request progress is displayed

- **WHEN** an installed local model loads and runs successive generation steps
- **THEN** the preparing, step progress and final decoding statuses are reflected in the composer and cancellation remains accessible

## ADDED Requirements

### Requirement: Local generation eligibility and pricing

For Local, the Generate button and equivalent keyboard/menu commands SHALL require a ready runtime, verified installed model, qualified fitting generation parameters, a non-empty prompt, and valid references where applicable. The same eligibility checks SHALL run immediately before dispatch to handle changes in disk or memory availability. Local generation SHALL indicate that it runs on-device with no per-image provider cost. Unready or unsupported selections SHALL offer the relevant install, repair, settings, or recovery action and SHALL NOT dispatch cloud requests.

#### Scenario: Browsing an undownloaded model

- **WHEN** a user selects an available-to-download local variant and types a prompt
- **THEN** the studio offers the download action and neither Generate nor its shortcuts can submit an inference request

#### Scenario: Local model ready without network credentials

- **WHEN** a fitting model and runtime are installed, the prompt is valid, and no provider credentials are configured
- **THEN** generation can proceed locally and the UI indicates no per-image provider cost

#### Scenario: Fit changes between selection and generation

- **WHEN** a model was ready at selection time but no safe configuration fits at submission time
- **THEN** dispatch is blocked with an actionable explanation and the draft remains populated
