# results-and-history Specification

## Purpose

Handles displaying generated images natively, saving outputs reliably with optional smart filenames, providing desktop post-generation actions, and browsing/reusing unbounded generation history with thumbnails.

## Requirements

### Requirement: Saving generated images with collision avoidance

On successful generation, the system SHALL save the raw image bytes into the resolved output directory (creating it if missing) using an extension derived from the response media type (`image/png` -> `.png`, `image/jpeg` -> `.jpg`, `image/webp` -> `.webp`, `image/svg+xml` -> `.svg`, `image/gif` -> `.gif`, fallback `.img`). When no smart filename is derived, the base name SHALL use a timestamp (`yyyy-MM-dd-HHmmss`). If a file already exists at the target path, the system SHALL append a numeric suffix (`-1`, `-2`, ...) rather than overwriting it.

#### Scenario: Extension follows response media type

- **WHEN** a generation returns `image/gif` or `image/svg+xml`
- **THEN** the file is saved with `.gif` or `.svg` respectively, preserving raw bytes

#### Scenario: Same-second collision avoided

- **WHEN** a file with the derived base name and extension already exists in the output directory
- **THEN** the app saves under `<base>-1<ext>`, `<base>-2<ext>`, etc. without overwriting existing files

### Requirement: Best-effort sanitized smart filenames

When smart filenames are enabled and a filename text model is configured for cloud generation, the system SHALL attempt to derive a descriptive base name via the provider's text completion API. Returned names SHALL strip any trailing extension and unsafe characters (keeping letters, digits, spaces, hyphens, and underscores), trim leading/trailing separators, collapse whitespace runs, and cap length at 64 characters. If smart naming is disabled, unconfigured, fails, is cancelled, or sanitizes to empty, the system SHALL silently fall back to a timestamped base name without failing or discarding the saved image. Successful local generations SHALL use timestamped names, with no cloud text completion or network request for naming regardless of the global smart filenames setting.

#### Scenario: Smart name sanitized and applied

- **WHEN** smart filenames are enabled and the text model returns `"red fox / snow!.png"`
- **THEN** the saved file uses a sanitized base name such as `red fox snow.png` with no path separators or double extensions

#### Scenario: Smart naming failure falls back silently

- **WHEN** the text completion request fails or returns empty text
- **THEN** the image is still saved successfully using a timestamped filename

#### Scenario: Local filename never transmits prompt

- **WHEN** a local generation succeeds while smart filenames and an OpenRouter text model are configured
- **THEN** the image is saved using a timestamped filename, and no prompt or reference data is transmitted for naming

### Requirement: Native image preview canvas

The preview canvas SHALL display the active result scaled proportionally to fit the available area, render transparent PNG/WebP images over a subtle checkerboard backdrop, play animated GIFs natively, render SVG outputs cleanly, support dragging the saved image file directly out of the app, and show generation metadata (saved filename, actual USD cost when reported, and seed when applicable).

#### Scenario: Transparent image rendered on checkerboard

- **WHEN** a PNG or WebP image with transparency is displayed
- **THEN** a subtle checkerboard background makes transparent regions clearly visible

#### Scenario: Animated GIF plays in preview

- **WHEN** a generated `.gif` result is displayed
- **THEN** the preview animates the GIF natively

#### Scenario: Drag-out shares saved file

- **WHEN** the user drags the preview image to Finder or another app
- **THEN** the saved image file URL is provided as the drag payload

### Requirement: Post-generation desktop actions

When a generation succeeds, the app SHALL display actions to: Open (default viewer), Reveal in Finder, Copy image to clipboard, Quick Look (`Space`), Re-generate (repeats with the same parameters, keeping seed when seed-capable), and Vary seed (for seed-capable models, generates a fresh random seed and re-runs). A New Image action (`Cmd+N`, standard compose icon in the top toolbar) SHALL clear the prompt, references, and per-run seed. Because the composer remains visible alongside the preview, editing the prompt or switching the selected model happens directly in place, and the composer SHALL display the currently selected model through the interactive model selector between the prompt editor and options bar. If auto-open is enabled in Settings, the saved file SHALL open automatically in the default system viewer on completion.

#### Scenario: Switching model preserves parameters

- **WHEN** the user selects a different model after a generation
- **THEN** the prompt, references, and compatible settings stay populated and the model selector below the prompt editor shows the new active model

#### Scenario: New image clears draft

- **WHEN** the user clicks New Image in the toolbar (or presses `Cmd+N`)
- **THEN** the prompt, reference images, and active seed are cleared for a fresh start

#### Scenario: New Image has a distinct toolbar control

- **WHEN** the main window is displayed on macOS with glass toolbar controls
- **THEN** the New Image compose symbol is centered in its own circular control, matching the size of adjacent toolbar controls, while Refresh Models, Output Folder, and Settings share a separate group

#### Scenario: Re-generate vs Vary seed

- **WHEN** a seed-capable model produced a result with seed `42`
- **THEN** Re-generate submits seed `42` while Vary seed mints a different seed and submits immediately

#### Scenario: Auto-open launches default viewer

- **WHEN** auto-open is enabled and a generation saves successfully
- **THEN** macOS opens the saved file in its default viewer automatically

### Requirement: Unbounded visual history gallery and reuse

When history is enabled (the default), every successful generation SHALL prepend a new entry (prompt, model ID, aspect ratio, seed, background, output format, saved path, and timestamp) to the persistent history file without pruning older entries. Local entries SHALL also record their source, stable model variant identifier, exact checkpoint revision, runtime version, and actual local generation configuration including resolved dimensions and seed. The sidebar History pane, reached through the sidebar's top icon switcher, SHALL display recent entries from both sources with thumbnails (when the saved file still exists), prompt snippet, model name, and timestamp, plus text search. Selecting an entry to reuse SHALL restore its prompt and re-apply its aspect ratio, seed, transparency, output format, and local parameters wherever the selected model supports them. Reusing an entry SHALL activate the appropriate source and available model. If the model is missing or unavailable, its prompt SHALL be restored with an explanation and generation SHALL remain blocked until the user chooses or installs a suitable model. Turning history off in Settings SHALL stop recording new entries while keeping existing history readable.

#### Scenario: Successful generation appended newest-first

- **WHEN** a generation succeeds with history enabled
- **THEN** the new entry appears at the top of the History pane and all prior entries remain stored on disk

#### Scenario: Reuse restores supported parameters

- **WHEN** the user clicks Reuse on a history entry whose saved model and parameters are available
- **THEN** the prompt and compatible parameters (aspect ratio, seed, transparency, output format, and local generation configuration where applicable) populate the studio and the source switches accordingly

#### Scenario: Missing saved file handled gracefully

- **WHEN** a history entry points to an image file that has been moved or deleted
- **THEN** the entry remains visible and reusable with a placeholder thumbnail instead of failing

#### Scenario: History opt-out stops recording

- **WHEN** history is disabled in Settings and a generation completes
- **THEN** no new entry is added to history

#### Scenario: Local model removed after generation

- **WHEN** the user reuses a history entry for a local model and revision that are no longer installed
- **THEN** the prompt is restored, Local is displayed with an explanation, and the app does not silently select a cloud model or submit generation

### Requirement: Local result provenance and repeat actions

A local result SHALL retain the generating provider, installed model variant and checkpoint revision, actual seed, resolved dimensions, and runtime configuration. Re-generate and Vary seed for a local result SHALL reuse its generating provider and compatible original model configuration, with Re-generate retaining the seed and Vary seed choosing a fresh seed. If that model configuration is no longer eligible, the action SHALL fail with actionable recovery instead of silently running a different model or using cloud generation. The result metadata SHALL identify local generation without suggesting an external provider charge.

#### Scenario: Source switches after local result

- **WHEN** a user generates locally and subsequently views the OpenRouter list
- **THEN** invoking Re-generate or Vary Seed on the local result uses its eligible local generation configuration or reports why it cannot be reused
