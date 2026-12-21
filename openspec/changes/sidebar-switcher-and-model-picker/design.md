# Design

## Context

See `proposal.md` for motivation. Today `SidebarView` renders a segmented `Picker` bound to `AppModel.sidebarTab`, and `StudioView` uses a `NavigationSplitView` whose sidebar toggle is provided by the system. `ComposerView` displays `model.selectedModel?.name` as a static `Text` between the prompt editor and the options bar. `AppModel` already exposes a single `selectedModelID` with `selectModel(_:)` and `selectSource(_:)`, which persist the last-used model per source and apply capability/draft validation.

## Goals / Non-Goals

**Goals:**
- Move Models/History switching into a compact icon switcher in the sidebar's toolbar area, matching the Calendar.app pattern.
- Keep two visually distinct control groups: the switcher and the sidebar show/hide toggle to its right.
- Make the composer's model label interactive with a searchable selector for the active source, sharing the single `selectedModelID` source of truth.

**Non-Goals:**
- No changes to model discovery, pricing, favorites, filtering, or persistence schema.
- No cross-source switching inside the composer selector; source remains controlled by the sidebar `OpenRouter | Local` picker.
- No new keyboard shortcuts or menu commands.
- No persistence of the sidebar tab.

## Decisions

- **Switcher in the sidebar toolbar area, custom toggle kept separate.** Replace the segmented picker inside `SidebarView` with toolbar content rendered as a single rounded control containing icon-only Models and History buttons, using SF Symbols (e.g. `square.grid.2x2` or `rectangle.stack` for Models, `clock.arrow.circlepath` for History), with `.help` tooltips, accessibility labels, and an accent-filled selected state. Because the system sidebar toggle cannot be reordered relative to custom items and a toggle placed inside sidebar content would vanish when collapsed, the approach is to own `NavigationSplitViewVisibility` state in `StudioView`, hide the system toggle with `.toolbar(removing: .sidebarToggle)`, and render the switcher and a separate toggle `ToolbarItem` in the leading toolbar area: switcher only when the sidebar is visible, toggle always for restoring the sidebar. Alternative considered: putting the switcher inside `ToolbarItem` on the sidebar view and leaving the system toggle in place; rejected because ordering the toggle to the right of the switcher is not controllable.
- **Composer selector as a searchable popover.** Replace the static `Text` with a button styled as a compact selector showing the active model name and a chevron (or placeholder when none). Clicking opens a `.popover` containing a search field and a scrollable list built from `model.models.filter { $0.source == model.source }`, ignoring sidebar `searchText` and `filters`. Rows show model name, secondary detail using existing pricing/availability presentation, and a checkmark for `model.selectedModelID`. Selecting calls `model.selectModel(id)` and dismisses, so the sidebar highlight, draft parameters, and persisted last-used model all update through the existing path. Empty states mirror sidebar conditions (missing API key with `SettingsLink`, local catalog error/empty, no matches) without duplicating model discovery logic.
- **Selection state stays in `AppModel`.** No new synced published value is introduced; both surfaces read `selectedModelID` and write via `selectModel`, which already guarantees one value. The selector uses a local `@State` for its search query and popover presentation only.
- **Sidebar tab remains in-memory.** `sidebarTab` keeps its default `.models` with no persistence, matching the user's choice.

## Risks / Trade-offs

- [Hiding the system sidebar toggle may affect window state restoration or toolbar layout on macOS 26 glass toolbars] -> Keep a custom toggle bound to `NavigationSplitViewVisibility` and verify on macOS 14 and 26 layouts; `.toolbar(removing: .sidebarToggle)` is available on the minimum deployment target.
- [Popover list duplicates row visuals from the sidebar and could drift] -> Factor small shared detail helpers where practical and keep the selector's rows intentionally lighter than the sidebar (no favorite/filter controls).
- [Selector ignores sidebar filters, so a sidebar filtered list may not show the chosen model] -> Required by spec; show the selected model in the selector and preserve sidebar search/filter state unchanged.
