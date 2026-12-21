# generation-studio Specification

## Purpose

Delivers a simple, single-window prompt and capability-adaptive options studio where users compose prompts, attach reference images, see estimated cost inline, and run cancellable generations.

## Requirements

### Requirement: Single-window capability-adaptive studio

The main window SHALL present a single-window split layout pairing the model/history sidebar with the preview canvas and a prompt-plus-options composer. The composer SHALL dynamically show controls only for capabilities supported by the active model (aspect ratio, seed, transparent background, animated GIF, and reference images) and SHALL hide unsupported controls. Switching to a model that does not support an active toggle (such as animated GIF or transparent background) SHALL clear that toggle for requests sent to the new model.

#### Scenario: Controls adapt to model capabilities

- **WHEN** the user switches between a model with aspect ratios, seed, and references and a minimal text-to-image model
- **THEN** the options bar shows only the controls advertised by the currently selected model

#### Scenario: Switching hides unsupported toggles

- **WHEN** animated GIF or transparent background is enabled and the user switches to a model without that capability
- **THEN** the unsupported toggle is hidden and omitted from subsequent requests

### Requirement: Aspect ratio default and persistence

When the selected model offers aspect ratios, the studio SHALL present a picker listing every offered ratio, defaulting to the remembered last-used aspect ratio when offered by the model or otherwise the model's first offered ratio. Generating with a model that offers aspect ratios SHALL persist the chosen ratio as the last-used selection.

#### Scenario: Last-used ratio pre-selected when supported

- **WHEN** the active model offers the remembered aspect ratio
- **THEN** that ratio is selected automatically

#### Scenario: Falls back to first offered ratio

- **WHEN** the active model does not offer the remembered aspect ratio
- **THEN** the model's first offered ratio is selected

### Requirement: Seed auto-generation, display, and control

For models advertising seed support, the studio SHALL automatically mint a seed before generation (unless the user explicitly locks or edits a seed), display the seed in use, and let the user toggle between reproducing the same seed and generating with a fresh random seed.

#### Scenario: Seed auto-generated for seed-capable model

- **WHEN** the user selects a seed-capable model with no locked seed and generates
- **THEN** the app mints a seed, includes it in the request, and displays it on the result

#### Scenario: Locked seed reproduces value

- **WHEN** the user locks or enters a specific seed and re-generates
- **THEN** the exact same seed value is submitted

### Requirement: Transparent background and animated GIF mutual exclusion

For models supporting transparent backgrounds or animated GIFs, the studio SHALL provide corresponding toggles showing their current state. Turning animated GIF on SHALL automatically turn transparent background off, and turning transparent background on SHALL automatically turn animated GIF off. The last-used transparent background preference SHALL be remembered for models that support it.

#### Scenario: Enabling GIF clears transparency

- **WHEN** transparent background is enabled and the user enables animated GIF
- **THEN** transparent background turns off before the generation request is built

#### Scenario: Enabling transparency clears GIF

- **WHEN** animated GIF is enabled and the user enables transparent background
- **THEN** animated GIF turns off before the generation request is built

#### Scenario: Transparency preference remembered

- **WHEN** the user generates with transparent background enabled and later selects another transparency-capable model
- **THEN** transparent background defaults to enabled

### Requirement: Reference image attachment via drag-and-drop, paste, and picker

When the active model accepts reference images, the studio SHALL allow attaching images via drag-and-drop onto the composer/window, clipboard paste (`Cmd+V` when the clipboard holds an image), and a file picker dialog. Each attached image SHALL appear as a removable thumbnail chip. Attachment reading and validation SHALL be best-effort: unsupported files, unreadable paths, or invalid image bytes SHALL display a non-fatal inline status message without disrupting the prompt or crashing the app. When a model does not accept reference images, reference controls SHALL be hidden and attached images SHALL NOT be sent.

#### Scenario: Drag-and-drop or file picker attaches image

- **WHEN** the user drops or selects a valid PNG, JPEG, GIF, or WebP file on a reference-capable model
- **THEN** a thumbnail chip appears and the image bytes are included in the generation request

#### Scenario: Clipboard paste attaches image without breaking text paste

- **WHEN** the user presses `Cmd+V` inside the prompt editor with an image on the clipboard and a reference-capable model active
- **THEN** the image is attached as a reference chip; when the clipboard contains text, normal text paste occurs

#### Scenario: Invalid reference surfaces non-fatal warning

- **WHEN** the user attaches a non-image file or an image violating model limits
- **THEN** a non-fatal warning explains the problem and the existing prompt remains intact

### Requirement: Prompt composition and inline history recall

The composer SHALL provide a multi-line prompt editor where `Return` inserts a newline and `Cmd+Return` (or clicking `Generate`) submits directly without a separate review screen. The `Generate` button SHALL display the active model's estimated price inline when known (for example, `Generate · $0.02`). Empty or whitespace-only prompts SHALL disable or block submission without sending a request. When the cursor is on the first line, pressing `Up` SHALL recall older history prompts; when on the last line, pressing `Down` SHALL move forward and restore the user's in-progress draft when stepping past the newest entry. Any direct text edit SHALL end the active recall session.

#### Scenario: Submit via shortcut or button

- **WHEN** the user enters a non-empty prompt and clicks Generate or presses `Cmd+Return`
- **THEN** generation begins immediately with the exact prompt text and no intermediate review modal

#### Scenario: Empty prompt blocked

- **WHEN** the prompt contains only whitespace
- **THEN** generation cannot start and no provider request is sent

#### Scenario: Inline recall preserves in-progress draft

- **WHEN** the user types a partial prompt, presses `Up` at the top edge to browse history, then presses `Down` past the newest entry
- **THEN** the original partial draft is restored

#### Scenario: Typing ends recall session

- **WHEN** the user edits the recalled prompt text
- **THEN** the recall session ends so subsequent arrow presses behave normally until at an edge again

### Requirement: Non-blocking generation with progress and cancellation

Generation SHALL run asynchronously without freezing the UI, SHALL display progress status (indeterminate for cloud providers, ready to render step progress for future local providers), and SHALL provide a Cancel button (and `Esc` shortcut while focused) that aborts the underlying request. Failures SHALL display an actionable message classified by kind, offering Retry only for retryable failures.

#### Scenario: Cancel aborts in-flight generation

- **WHEN** the user clicks Cancel during an active generation
- **THEN** the request is aborted promptly, the UI returns to idle with the prompt preserved, and a cancelled status is shown

#### Scenario: Failure shows actionable message and conditional retry

- **WHEN** a generation fails with a retryable error (e.g., server failure) versus a non-retryable error (e.g., invalid key or insufficient credit)
- **THEN** Retry is offered only for retryable failures and the error message tells the user how to fix it
