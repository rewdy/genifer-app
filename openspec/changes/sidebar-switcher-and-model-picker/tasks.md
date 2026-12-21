# Tasks

## 1. Sidebar icon switcher and toggle grouping

- [x] 1.1 Replace the segmented Models/History picker in `GeniferApp/Views/SidebarView.swift` with a compact icon switcher group (icon-only Models and History buttons, accessibility labels, tooltips, selected state) and verify the old picker is gone and both panes still render
- [x] 1.2 Own `NavigationSplitViewVisibility` in `GeniferApp/Views/StudioView.swift`, remove the system sidebar toggle, and render the switcher plus a separate sidebar toggle button to its right in the leading toolbar area, hiding the switcher while the sidebar is collapsed; verify via `just build` and manual launch that the two groups are visually distinct and the toggle restores the sidebar
- [x] 1.3 Confirm the sidebar tab resets to Models on relaunch (no new persisted state) and verify in a manual launch that the icon selection and History pane behave correctly

## 2. Composer model selector

- [x] 2.1 Replace the static selected-model text in `GeniferApp/Views/ComposerView.swift` with a button-style model selector showing the active model name (or placeholder) and chevron, keeping its position between the prompt editor and options bar; verify via `just build` and manual launch that the label updates when selection changes
- [x] 2.2 Add a searchable popover panel listing models for the active source (ignoring sidebar search and capability filters) with name, pricing or availability detail, active checkmark, and empty/error states for missing API key or empty local catalog; selecting a row calls the existing model selection path and dismisses, and verify with manual launches in both OpenRouter and Local, including with the sidebar collapsed
- [x] 2.3 Verify selection sync in both directions: choosing from the composer updates sidebar highlight, capabilities, options bar, and persisted last-used model; choosing in the sidebar updates the composer selector; confirm behavior with sidebar search/filter active and across source switches

## 3. Integration and documentation

- [x] 3.1 Run `just test` and `just build`, then perform a manual UI check covering icon switcher, collapsed sidebar toggle, composer selector search, and model sync
- [x] 3.2 Update `README.md` flow wording if the model selector or sidebar switcher changes user-facing instructions, and verify the documented directions still match the UI
