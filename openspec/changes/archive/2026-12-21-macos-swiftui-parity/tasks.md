# Tasks

## 1. Project Scaffolding & Build Setup

- [x] 1.1 Install or verify `xcodegen` availability (`which xcodegen`) and configure `.gitignore` for generated `*.xcodeproj`, `.build/`, and DerivedData; verify `xcodegen --version` succeeds.
- [x] 1.2 Create the `GeniferCore` Swift Package (`GeniferCore/Package.swift` targeting macOS 14+) with `GeniferCore` library and `GeniferCoreTests` target; verify `swift test --package-path GeniferCore` runs cleanly.
- [x] 1.3 Create `project.yml` (XcodeGen spec referencing local package `GeniferCore`, non-sandboxed macOS `GeniferApp` target, bundle ID `com.genifer.app`, minimal `Info.plist`) and a `justfile` with `generate`, `test`, `build`, and `run` recipes; verify `just generate && just build` produces a launchable `.app` bundle.

## 2. Core Models & Provider Seam (`GeniferCore`)

- [x] 2.1 Define `ModelInfo`, `ModelSource` (`cloud`/`local`), `ModelAvailability`, `Capabilities`, `ModelPrice`, `ReferenceImage`, `GenerationRequest`, `GenerationEvent`, `GenerationResult`, `TextRequest`, `Draft`, `HistoryEntry`, and classified error types (`GenerationFailureKind`) in `GeniferCore/Sources/GeniferCore/Models/`; verify `swift test --package-path GeniferCore` covers Codable round-trips and availability/capability defaults.
- [x] 2.2 Define the `ImageProvider` protocol and `ModelRegistry` actor supporting multiple registered providers; verify unit tests confirm aggregation of cloud and mock local models with independent availability states.
- [x] 2.3 Implement header-only `ReferenceValidator` using `ImageIO` (20 MiB cap, PNG/JPEG/GIF/WebP detection, media-type consistency, per-model allowed media types, min width/height, min/max reference counts with minimum enforced only on submit); verify unit tests pass for oversized, corrupt, wrong-type, under-min-dimension, and count-bound cases.
- [x] 2.4 Implement `OpenRouterClient` actor conforming to `ImageProvider` (`GET /images/models` with 5-minute cache, Recraft v4 Styles constraint supplement, `GET /images/models/{id}/endpoints` pricing classification, `POST /images` with `n=1`, GIF/transparency guards and mutual exclusion, native SVG preservation, `POST /chat/completions`, cancellation propagation, HTTP 401/402/403/502 error mapping, and indeterminate `GenerationEvent` stream); verify `URLProtocol`-mocked unit tests cover discovery, pricing, guards, SVG passthrough, error mapping, and cancellation.

## 3. Native Storage, Keychain & Workflow Services (`GeniferCore`)

- [x] 3.1 Implement `AppPaths` (`~/Library/Application Support/Genifer/` and default `~/Pictures/genifer`), output directory resolver/tilde expander/writability probe, and atomic JSON stores (`SettingsStore`, `StateStore`, `PricingCacheStore` with 24h TTL, unbounded newest-first `HistoryStore`); verify unit tests in temp dirs cover missing/corrupt/wrong-version degradation, sibling-field preservation on `state.json` updates, pricing TTL freshness, and tilde/writability validation.
- [x] 3.2 Implement `KeychainStore` using the standard macOS file-based Keychain (`Security` framework, `service: "com.genifer.app"`, `account: "openrouter-api-key"`) with save, load, delete, and existence checks; verify unit/integration tests handle save, overwrite, read, delete, and missing item gracefully.
- [x] 3.3 Implement `FilenameSanitizer`, `ImageSaver` (media-type extension mapping including `.gif`/`.svg`, timestamp fallback `yyyy-MM-dd-HHmmss`, `-1`/`-2` collision avoidance), and `GenerationService` (orchestrates request validation, progress streaming, cancellation, best-effort smart naming, saving, cost/seed return, and history append); verify unit tests cover sanitization edge cases, 64-char cap, collisions, smart-naming fallback, and cancellation outcomes.

## 4. App State & First-Run / Settings UI (`GeniferApp`)

- [ ] 4.1 Implement `@Observable @MainActor AppModel` wiring `ModelRegistry`, stores, `KeychainStore`, `GenerationService`, bounded background pricing refresh (max 6 concurrent), favorites-first ordering, composable capability filters (`Transparent`, `GIF`, `Refs`, `Seed`, `SVG`, search text), and draft/result state transitions; verify core sorting/filtering/parameter-preservation helpers have unit tests passing via `swift test`.
- [ ] 4.2 Implement `OnboardingView` (first-run sheet when no Keychain key and onboarding not completed/skipped, allowing save-to-Keychain or Skip to main window); verify launching with clean state shows onboarding once and skipping persists dismissal across relaunch.
- [ ] 4.3 Implement native `SettingsView` (`Cmd+,` Settings scene) covering OpenRouter API key save/clear + refresh trigger, save location with `NSOpenPanel` folder picker + tilde expansion + writability validation, auto-open toggle, history toggle, smart filenames toggle, and filename model text field with OpenRouter models link; verify invalid save locations are rejected while valid edits persist and apply to the next generation without restarting.

## 5. Main Studio UI (`GeniferApp`)

- [ ] 5.1 Implement `StudioView` (`NavigationSplitView`), `SidebarView` (`Models | History` segmented tabs, search field, filter chips with Clear action), and `ModelRowView` (yellow favorite star toggle, model name, muted price/availability badge, auth/error recovery state with Retry + Settings shortcut); verify model selection persists `lastModelID`, favorites stay pinned above non-favorites in provider order while filtering, and capability filters AND together properly.
- [ ] 5.2 Implement `PromptTextView` (`NSTextView` `NSViewRepresentable` bridge) handling multi-line editing with `Return` newline, `Cmd+Return` submit, `Cmd+V` image paste (falling back to normal text paste), and edge `Up`/`Down` inline history recall preserving the in-progress draft and ending recall on edits; verify text paste, image paste, edge recall, and draft restoration interactively in the running app.
- [ ] 5.3 Implement `ComposerView` with capability-adaptive options bar (aspect ratio picker with `lastAspectRatio` default/persistence, seed display + auto/lock toggle, transparent background and animated GIF toggles with mutual exclusion and remembered transparency default, reference image drag-and-drop/picker/removable chips with non-fatal validation banner), inline cost badge on `Generate`, progress status indicator, Cancel button (`Esc`), and classified error banner with conditional Retry; verify switching models hides unsupported controls and clears unsupported toggles.

## 6. Preview Canvas, Post-Gen Actions & History Gallery (`GeniferApp`)

- [ ] 6.1 Implement `PreviewCanvasView` and `ImagePreviewView` (proportional fit, SwiftUI `Canvas` checkerboard behind transparent PNG/WebP, animated GIF playback, SVG display with Quick Look fallback, `.onDrag` file URL export, metadata footer showing filename, USD cost, and seed); verify PNG alpha, animated GIF, and SVG outputs render cleanly and drag out to Finder.
- [ ] 6.2 Implement post-generation action bar (`Open`, `Reveal in Finder`, `Copy`, `Quick Look` on `Space`, `Edit prompt`, `Try new model`, `New image`, `Re-generate` preserving seed, `Vary seed` minting a fresh seed) and `autoOpen` hook; verify each action preserves/clears parameters per spec and opens files via `NSWorkspace`.
- [ ] 6.3 Implement `HistoryListView` (lazy scrolling newest-first gallery with async cached thumbnails, placeholder for missing/deleted files, search filtering, and one-click Reuse restoring prompt + compatible aspect ratio, seed, transparency, and output format); verify reuse restores supported fields and history opt-out stops recording new entries.

## 7. Integration Verification

- [x] 7.1 Run `just test && just generate && just build` and verify zero errors/warnings for `GeniferCoreTests` and the `GeniferApp` build.
- [ ] 7.2 Smoke-test the built `.app` end-to-end (onboarding skip -> Settings key entry -> model discovery/pricing -> favorites/filters -> reference attach -> generate -> cancel -> Re-generate/Vary seed -> history reuse -> restart persistence) and verify all flows match the five change specs.
