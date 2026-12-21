## ADDED Requirements

### Requirement: Composer model selector

Between the prompt editor and the options bar, the composer SHALL display an interactive model selector showing the active model's name (and source-appropriate availability detail) rather than static text. Clicking the selector SHALL open a searchable panel listing models for the active OpenRouter or Local source, with search filtering by model name or identifier, per-model pricing or availability detail, and a clear indication of the active selection. Choosing a model from the panel SHALL update the single shared selection immediately and dismiss the panel. When no model is selected, the selector SHALL show a placeholder that still opens the panel and explains when no selectable models exist, including missing cloud credentials or an empty Local catalog. The selector SHALL remain usable while the sidebar is hidden.

#### Scenario: Selector opens searchable model panel

- **WHEN** the user clicks the model selector below the prompt
- **THEN** a searchable panel opens listing models for the active source and marks the currently selected model

#### Scenario: Search narrows selector results

- **WHEN** the user types a model name or identifier in the selector panel search field
- **THEN** only matching models for the active source are shown and selecting one makes it active

#### Scenario: Selector works with sidebar hidden

- **WHEN** the sidebar is collapsed and the user changes the model from the composer selector
- **THEN** the active model and its capability-adaptive options update without reopening the sidebar

#### Scenario: Empty or unavailable model list explained

- **WHEN** the active source has no models available or OpenRouter lacks an API key
- **THEN** the selector panel explains the condition and offers the same recovery path as the sidebar where applicable
