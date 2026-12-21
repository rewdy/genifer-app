# Proposal

## Why

The existing `genifer` tool in `../genifer` provides a focused, capability-driven image generation workflow over OpenRouter, but only as a terminal UI. Building a native macOS desktop app delivers a more approachable, visual experience (drag-and-drop reference images, full-resolution previews with alpha/GIF/SVG support, thumbnail history, native Settings) while establishing a clean provider and UI architecture that can seamlessly add downloadable local image generation models in a second pass—without becoming as complex as ComfyUI.

## What Changes

- Introduce a greenfield native macOS **SwiftUI** application (with light AppKit bridges) targeting GitHub Releases (non-sandboxed `.app`), structured as:
  - `GeniferCore`: a standalone, UI-free Swift Package testable via `swift test`.
  - `GeniferApp`: a thin XcodeGen-managed (`project.yml`) macOS app shell wrapping `GeniferCore`.
- Achieve functional parity with all 12 capabilities in `../genifer` plus transparent background generation (currently an active change in `../genifer`):
  - OpenRouter model discovery, capability parsing, pricing badges (cached 24h), image generation, reference image validation (20 MiB cap, header-only inspection, Recraft media/dimension rules), text completion for smart filenames, and classified error mapping.
  - Model picker with favorites pinning, text search, and composable capability filters (`transparent`, `gif`, `refs`, `seed`, `svg`).
  - Prompt composition with inline Up/Down history recall preserving in-progress drafts, plus capability-adaptive controls for aspect ratio, seed (auto-generate, lock/reproduce, vary), transparent background, animated GIF (mutually exclusive with transparency), and reference images (clipboard paste, file picker, drag-and-drop, remove).
  - Asynchronous, cancellable generation with saving (media-type extension, collision avoidance), optional smart filenames, cost reporting, auto-open, and post-generation actions (Open, Reveal in Finder, Copy image, Edit prompt, Try new model, New image, Re-generate, Vary seed).
  - Unbounded, opt-out generation history with visual thumbnails, search, and one-click reuse restoring prompt and supported parameters.
- Adapt terminal-only UX to native macOS desktop conventions:
  - Replace the TUI's separate Review screen with a single-window `NavigationSplitView` studio and an inline cost hint on the `Generate` action (`Cmd+Return`).
  - Replace `~/.config/genifer/` and `{env:}/{cmd:}` config with macOS-native storage under `~/Library/Application Support/Genifer/` plus **macOS Keychain** for the OpenRouter API key.
  - Replace `genifer config` / starter YAML with a native Settings window (`Cmd+,`).
  - Replace Ghostty/iTerm2 thumbnail escape sequences with a native preview canvas (alpha checkerboard, GIF playback, SVG display, drag-out).
- Bake in **Pass 2 readiness seams** (without implementing local inference or model downloads in this change):
  - Unified `ModelInfo` model carrying `source` (`cloud` / `local`) and `availability` (e.g., ready, not downloaded, downloading).
  - `ImageProvider` returning a progress-event stream (`AsyncThrowingStream`) so future local step progress and model loading plug into the same UI.
  - Extensible capability-driven options layout and onboarding that allows skipping OpenRouter API key entry (so local-only mode works later).

### Non-Goals (Deferred to Pass 2+)
- Local image generation inference (`mlx-swift` or `stable-diffusion.cpp`), model catalog, downloading, and disk/RAM management.
- One-time import tool from CLI `~/.config/genifer/`.
- Developer ID notarization pipeline, DMG packaging automation, and Sparkle auto-updater.
- Windows/Linux cross-platform builds or Mac App Store sandboxing.

## Capabilities

### New Capabilities
- `image-provider`: Provider-agnostic `ImageProvider` protocol, unified `ModelInfo` (`source`, `availability`), progress-streaming `GenerationEvent`, `ModelRegistry`, and the OpenRouter implementation (discovery, pricing, generation, text completion, reference validation, error mapping, capability guards for GIF/transparency/SVG).
- `storage-and-settings`: macOS-native persistence under `~/Library/Application Support/Genifer/` (settings, app state, pricing cache, history), macOS Keychain API-key storage, native Settings window (`Cmd+,`) with validation and live session application, and skip-able first-run onboarding.
- `model-browser`: Searchable model picker sidebar with favorites pinning, persistence across launches, composable capability filters, and per-model pricing/availability display.
- `generation-studio`: Single-window prompt + capability-adaptive options studio, inline Up/Down history recall preserving drafts, reference image attachment (drag-and-drop, paste, picker), mutual exclusion for GIF/transparency, inline cost badge, `Cmd+Return` submission, async progress, and cancellation.
- `results-and-history`: Native image preview canvas, file saving with media-type extensions and collision avoidance, best-effort sanitized smart filenames, post-generation actions (Open, Reveal in Finder, Copy, Re-generate, Vary seed, Edit prompt, Try new model, New image), and visual history gallery with parameter reuse.

### Modified Capabilities
<!-- None — this is a greenfield repository. -->

## Impact

- New Swift Package `GeniferCore/` (zero UI dependencies, unit-testable with `swift test`).
- New XcodeGen spec `project.yml` and SwiftUI app target `GeniferApp/`.
- Uses Apple system frameworks (`SwiftUI`, `AppKit`, `ImageIO`, `UniformTypeIdentifiers`, `Security`/Keychain, `Foundation`/`URLSession`); no browser/webview dependencies.
- References `../genifer` read-only as the behavioral baseline; does not modify `../genifer` or `~/.config/genifer/`.
- Requires `xcodegen` (via Homebrew) to generate the `.xcodeproj` alongside existing Swift 6.4 / `xcodebuild` tooling.
