# Proposal

## Why

The sidebar's text segmented Models/History control takes vertical space and feels heavier than the compact icon switchers used in native macOS apps like Calendar. Separately, the composer only shows the selected model as static text, so when the sidebar is hidden (or the user is on History) there is no way to see and change the active model without reopening the sidebar and switching tabs.

## What Changes

- Replace the sidebar's Models/History segmented control with a compact, icon-based switcher group in the sidebar's top toolbar area, similar to Calendar.app. Both tabs remain reachable by icon with accessibility labels, tooltips, and a selected state.
- Keep the existing sidebar show/hide toggle as its own separate toolbar button to the right of the switcher, preserving the two distinct button groups.
- Replace the static selected-model text below the prompt editor with an interactive model selector. It displays the active model and, when clicked, opens a searchable panel listing models for the active source (OpenRouter or Local) with name, pricing/availability detail, and selection state.
- Keep one shared selected-model value: choosing a model from the composer selector or the sidebar updates both surfaces, persists the last-used model, updates draft parameters and capabilities identically, and keeps the sidebar list selection in sync even though the selector ignores sidebar search/filter chips.
- The sidebar tab selection remains in-memory and defaults to Models each launch.

## Capabilities

### New Capabilities

- None.

### Modified Capabilities

- `generation-studio`: The static selected model name between the prompt editor and options bar becomes an interactive, searchable model selector that stays in sync with the single selected model.
- `model-browser`: Sidebar Models/History navigation uses an icon switcher in the sidebar top area with the sidebar toggle kept as a separate adjacent button group; model selection from the composer selector shares the same persisted selection state and ignores sidebar search/filters.
- `results-and-history`: History is reached through the icon switcher rather than the removed segmented control.

## Impact

- `GeniferApp/Views/SidebarView.swift`: remove segmented picker, add icon switcher toolbar content and history pane presentation.
- `GeniferApp/Views/StudioView.swift`: keep sidebar toggle separate to the right of the switcher group.
- `GeniferApp/Views/ComposerView.swift`: replace static model label with model selector and searchable picker panel.
- `GeniferApp/AppModel.swift`: continue using `selectedModelID` and `selectModel` as the single source of truth; no new persisted fields required.
- Existing specs for `generation-studio`, `model-browser`, and `results-and-history` need delta updates.
