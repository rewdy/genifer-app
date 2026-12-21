## ADDED Requirements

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
