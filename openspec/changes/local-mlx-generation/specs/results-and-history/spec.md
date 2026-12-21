# Spec Delta

## MODIFIED Requirements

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

### Requirement: Unbounded visual history gallery and reuse

When history is enabled (the default), every successful generation SHALL prepend a new entry (prompt, model ID, aspect ratio, seed, background, output format, saved path, and timestamp) to the persistent history file without pruning older entries. Local entries SHALL also record their source, stable model variant identifier, exact checkpoint revision, runtime version, and actual local generation configuration including resolved dimensions and seed. The sidebar History tab SHALL display recent entries from both sources with thumbnails (when the saved file still exists), prompt snippet, model name, and timestamp, plus text search. Selecting an entry to reuse SHALL restore its prompt and re-apply its aspect ratio, seed, transparency, output format, and local parameters wherever the selected model supports them. Reusing an entry SHALL activate the appropriate source and available model. If the model is missing or unavailable, its prompt SHALL be restored with an explanation and generation SHALL remain blocked until the user chooses or installs a suitable model. Turning history off in Settings SHALL stop recording new entries while keeping existing history readable.

#### Scenario: Successful generation appended newest-first

- **WHEN** a generation succeeds with history enabled
- **THEN** the new entry appears at the top of the History tab and all prior entries remain stored on disk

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

## ADDED Requirements

### Requirement: Local result provenance and repeat actions

A local result SHALL retain the generating provider, installed model variant and checkpoint revision, actual seed, resolved dimensions, and runtime configuration. Re-generate and Vary seed for a local result SHALL reuse its generating provider and compatible original model configuration, with Re-generate retaining the seed and Vary seed choosing a fresh seed. If that model configuration is no longer eligible, the action SHALL fail with actionable recovery instead of silently running a different model or using cloud generation. The result metadata SHALL identify local generation without suggesting an external provider charge.

#### Scenario: Source switches after local result

- **WHEN** a user generates locally and subsequently views the OpenRouter list
- **THEN** invoking Re-generate or Vary Seed on the local result uses its eligible local generation configuration or reports why it cannot be reused
