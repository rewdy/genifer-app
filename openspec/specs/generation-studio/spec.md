# generation-studio Specification

## Purpose

Delivers a simple, single-window prompt and capability-adaptive options studio where users compose prompts, attach reference images, see estimated cost inline, and run cancellable generations.

## Requirements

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

### Requirement: Composer model selector

Between the prompt editor and the options bar, the composer SHALL display an interactive model selector showing the active model's name rather than static text. Clicking the selector SHALL open a searchable panel listing available models grouped under `OpenRouter` and `Local` headings, with the active source's group shown first. Search SHALL filter by model name or identifier across both groups, and each row SHALL show per-model pricing or availability detail plus a clear indication of the active selection. The Local group SHALL include only downloaded, ready local models; models that are not yet downloaded SHALL NOT be selectable from this panel and SHALL direct users to download them in the sidebar Models list. Choosing a model from either group SHALL update the single shared selection immediately, switch the active source when the chosen model belongs to the other source, and dismiss the panel. When no model is selected, the selector SHALL show a placeholder that still opens the panel, and empty or error states SHALL be explained per source, including missing cloud credentials, discovery failures, or an empty local catalog. The selector SHALL remain usable while the sidebar is hidden and SHALL ignore sidebar search and capability filters.

#### Scenario: Selector opens grouped searchable model panel

- **WHEN** the user clicks the model selector below the prompt
- **THEN** a searchable panel opens with `OpenRouter` and `Local` headings, the active source's group first, and the currently selected model marked

#### Scenario: Search narrows selector results

- **WHEN** the user types a model name or identifier in the selector panel search field
- **THEN** only matching models from either source are shown and selecting one makes it active

#### Scenario: Selector works with sidebar hidden

- **WHEN** the sidebar is collapsed and the user changes the model from the composer selector
- **THEN** the active model and its capability-adaptive options update without reopening the sidebar

#### Scenario: Selecting from the other source switches source

- **WHEN** the active source is Local and the user picks an OpenRouter model from the selector panel, or vice versa
- **THEN** the active source switches to the chosen model's source, the chosen model becomes active, and the sidebar source selection reflects the change

#### Scenario: Empty or unavailable group explained

- **WHEN** OpenRouter lacks an API key, discovery fails, or no downloaded Local models are available
- **THEN** the affected selector group explains the condition and offers the same recovery path as the sidebar where applicable
