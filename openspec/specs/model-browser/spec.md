# model-browser Specification

## Purpose

Provides a searchable, filterable, favorites-first model picker sidebar showing per-model pricing and availability badges so users can quickly pick between capable models.

## Requirements

### Requirement: Searchable model selection with remembered default

The model browser SHALL display discovered models with their human-readable name, pricing or availability detail, and capability cues. Selecting a model SHALL persist it as the last-used model, and on subsequent launches that model SHALL be pre-selected when still offered by the provider. If model discovery fails or no API key is configured, the browser SHALL show an actionable empty/error state (distinguishing auth failures) with a Retry action and a shortcut to Settings.

#### Scenario: Selecting a model persists it

- **WHEN** the user selects a model in the sidebar
- **THEN** that model becomes active in the generation studio and is saved as the last-used model

#### Scenario: Last-used model pre-selected on launch

- **WHEN** the app loads models and the remembered last-used model is present
- **THEN** it is automatically selected

#### Scenario: Discovery failure offers recovery

- **WHEN** loading models fails due to network or authentication error
- **THEN** the sidebar shows an actionable error distinguishing auth issues, a Retry button, and a button to open Settings

### Requirement: Model favorites pinning and persistence

Users SHALL be able to toggle any model as a favorite directly from its row or action without confirmation. Favorited models SHALL display a visible yellow star indicator, SHALL be pinned above all non-favorited models (preserving provider relative order within each group, including while search or filters are active), and SHALL persist in app state. Favorite IDs for models no longer returned by the provider SHALL be retained silently so they light up again if the model returns.

#### Scenario: Toggle favorite reorders immediately

- **WHEN** the user toggles favorite on a non-favorited model
- **THEN** the model displays a yellow star, moves into the favorites group at the top, and remains selected if it was selected

#### Scenario: Unfavorited model returns to provider order

- **WHEN** the user removes a favorite
- **THEN** its star is removed and it returns to its provider-defined position among non-favorited models

#### Scenario: Favorites preserved across missing provider models

- **WHEN** a persisted favorite ID is absent from the current model list
- **THEN** the app does not error and keeps that ID stored for future discovery responses

### Requirement: Composable capability filters and text search

The model browser SHALL offer toggleable capability filter chips for Transparent, GIF, Refs, Seed, and SVG, driven strictly by each model's advertised capabilities. Multiple active filters SHALL combine with logical AND and SHALL compose with the text search query (matching model name or ID case-insensitively). A single Clear action SHALL reset all active capability filters. The filter model SHALL accommodate future source/availability filters (such as Local or Downloaded) without altering filter composition.

#### Scenario: Single capability filter narrows list

- **WHEN** the user enables the GIF filter chip
- **THEN** only models advertising animated GIF support remain visible

#### Scenario: Multiple filters combine with search

- **WHEN** the user enables Refs and Seed and enters a search string
- **THEN** only models supporting both capabilities and matching the search text appear, with matching favorites first

#### Scenario: Clear resets active filters

- **WHEN** active filters yield zero matches and the user clicks Clear
- **THEN** all capability filters deactivate and the list restores according to any remaining search query

### Requirement: Secondary pricing and availability display

Each model row SHALL display a visually muted secondary badge reflecting its classified pricing or availability: flat per-image price (e.g., `$0.02/img`), tiered minimum price (e.g., `from $0.02/img`), `per token`, `free`, loading indicator while unresolved, or omitted when unknown.

#### Scenario: Flat and tiered prices displayed

- **WHEN** a model's price resolves to flat per-image or tiered per-image
- **THEN** the row displays the compact dollar-per-image label in a muted style

#### Scenario: Non-flat prices displayed clearly

- **WHEN** a model is priced per token or is free
- **THEN** the row displays `per token` or `free` rather than a dollar-per-image figure

#### Scenario: Unknown price omitted

- **WHEN** pricing for a model fails or is unavailable
- **THEN** no misleading price label is shown
