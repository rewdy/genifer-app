## MODIFIED Requirements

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
