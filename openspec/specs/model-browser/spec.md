# model-browser Specification

## Purpose

Provides a searchable, filterable, favorites-first model picker sidebar showing per-model pricing and availability badges so users can quickly pick between capable models.

## Requirements

### Requirement: Searchable model selection with remembered default

The model browser SHALL display discovered models with their human-readable name, pricing or availability detail, and capability cues. Selecting a model SHALL persist it as the last-used model for its source, and on subsequent launches that model SHALL be pre-selected when still offered by the active provider. If model discovery fails or no OpenRouter API key is configured, only the affected source pane SHALL show an actionable empty/error state (distinguishing authentication failures) with a Retry action for discovery errors and a `Set API Key…` action for missing OpenRouter credentials. The other source and History SHALL remain accessible.

#### Scenario: Selecting a model persists it

- **WHEN** the user selects a model in the sidebar
- **THEN** that model becomes active in the generation studio and is saved as the last-used model for its source

#### Scenario: Last-used model pre-selected on launch

- **WHEN** the app loads models and the remembered last-used model for the active source is present
- **THEN** it is automatically selected

#### Scenario: Discovery failure offers recovery

- **WHEN** loading models fails due to network or authentication error
- **THEN** the affected source pane shows an actionable error distinguishing auth issues, a Retry button, and a button to open Settings

#### Scenario: Missing OpenRouter credentials

- **WHEN** the user selects OpenRouter without a saved API key
- **THEN** the cloud list shows a `Set API Key…` button and Local and History remain accessible

### Requirement: Model favorites pinning and persistence

Users SHALL be able to toggle any model as a favorite directly from its row or action without confirmation. Favorited models SHALL display a visible yellow star indicator and SHALL persist in app state. Within OpenRouter, favorites SHALL be pinned above all non-favorited models. Within Local, downloaded models SHALL appear first, with favorites pinned within downloaded and available groups. Relative catalog order SHALL be preserved within each resulting group, including while search or filters are active. Favorite IDs for models no longer returned by the provider SHALL be retained silently so they light up again if the model returns.

#### Scenario: Toggle favorite reorders immediately

- **WHEN** the user toggles favorite on a non-favorited model
- **THEN** the model displays a yellow star, moves to the favorites portion of its group, and remains selected if it was selected

#### Scenario: Unfavorited model returns to provider order

- **WHEN** the user removes a favorite
- **THEN** its star is removed and it returns to its provider-defined position among non-favorited models in its group

#### Scenario: Favorites preserved across missing provider models

- **WHEN** a persisted favorite ID is absent from the current model list
- **THEN** the app does not error and keeps that ID stored for future discovery responses

#### Scenario: Downloaded models always appear first

- **WHEN** the Local catalog contains a downloaded non-favorite and an available favorite
- **THEN** the downloaded model appears above the available favorite

### Requirement: Composable capability filters and text search

The model browser SHALL offer toggleable capability filter chips for Transparent, GIF, Refs, Seed, and SVG, driven strictly by each model's advertised capabilities. Multiple active filters SHALL combine with logical AND and SHALL compose with the text search query (matching model name or ID case-insensitively) and the selected source. Local variants SHALL additionally be searchable by family and quantization. A single Clear action SHALL reset active capability filters while preserving the selected source and text search. The filter model SHALL accommodate source and availability without altering filter composition.

#### Scenario: Single capability filter narrows list

- **WHEN** the user enables the GIF filter chip
- **THEN** only models in the selected source advertising animated GIF support remain visible

#### Scenario: Multiple filters combine with search

- **WHEN** the user enables Refs and Seed and enters a search string
- **THEN** only models in the selected source supporting both capabilities and matching the search text appear, with favorites ordered within their groups

#### Scenario: Clear resets active filters

- **WHEN** active filters yield zero matches and the user clicks Clear
- **THEN** all capability filters deactivate and the list restores according to the selected source and any remaining search query

### Requirement: Secondary pricing and availability display

Each cloud model row SHALL display a visually muted secondary badge reflecting its classified pricing or availability: flat per-image price (e.g., `$0.02/img`), tiered minimum price (e.g., `from $0.02/img`), `per token`, `free`, loading indicator while unresolved, or omitted when unknown. Local model rows SHALL show download or installed state, quantization, known download size, and a hardware fitness indicator. The row or an accessible model detail SHALL expose the explanation and appropriate download, cancel, retry, repair, access, or removal actions. Installed status and current generation fitness SHALL be distinguishable.

#### Scenario: Flat and tiered prices displayed

- **WHEN** a model's price resolves to flat per-image or tiered per-image
- **THEN** the row displays the compact dollar-per-image label in a muted style

#### Scenario: Non-flat prices displayed clearly

- **WHEN** a model is priced per token or is free
- **THEN** the row displays `per token` or `free` rather than a dollar-per-image figure

#### Scenario: Unknown price omitted

- **WHEN** pricing for a model fails or is unavailable
- **THEN** no misleading price label is shown

#### Scenario: Available and installed local variants shown together

- **WHEN** the user views Local
- **THEN** one list displays both downloaded and available local variants, with fitness and availability information and without requiring a downloaded-only segmented control

### Requirement: Provider source selection

The Models tab SHALL provide an `OpenRouter | Local` segmented control in that order beneath the existing Models / History picker. Source selection SHALL filter the model list and determine the active generation provider, restore the last selected usable model for that source where available, and preserve the prompt and compatible draft parameters. When no usable model is selected, generation SHALL be disabled. Viewing or selecting a model in one source SHALL NOT implicitly send generation to another source. The selected source SHALL persist across app launches.

#### Scenario: Switch source with an active draft

- **WHEN** a user with a draft switches from OpenRouter to Local and back
- **THEN** the prompt persists, each source's prior selection is restored where available, and generation always targets the selected source's model

#### Scenario: Source has no installed model

- **WHEN** the user opens Local with no ready installed models
- **THEN** the catalog remains browsable and provides installation actions while Generate remains disabled

#### Scenario: History presentation remains accessible

- **WHEN** either source is selected and the user switches to History
- **THEN** the existing History tab remains accessible and displays entries from both sources
