# Design

## Context

`genifer-gui` is a greenfield native macOS desktop app porting `../genifer` (a Go/BubbleTea TUI with ~2,000 lines of non-test core logic across `provider`, `openrouter`, `config`, and `gen`). See `proposal.md` for motivation and scope.

Environment facts verified during planning:
- Swift 6.4.4 (`arm64-apple-macosx27.0.0`) and `/usr/bin/xcodebuild` are installed.
- `xcodegen` is not currently installed (`brew install xcodegen` required before generating `.xcodeproj`).
- Target distribution is GitHub Releases (non-sandboxed `.app`), not the Mac App Store.

## Goals / Non-Goals

**Goals:**
- Deliver full feature parity with `../genifer` (12 durable specs + `enable-transparent-images`) using native SwiftUI and light AppKit bridges.
- Keep business logic cleanly isolated in a UI-free Swift Package (`GeniferCore`) for fast `swift test` execution.
- Establish clean Pass 2 seams (`ModelSource`, `ModelAvailability`, `AsyncThrowingStream<GenerationEvent>`, extensible `Capabilities`, skip-able onboarding) so downloadable local image models plug into the same UI with zero architectural rewrite.
- Keep config and project files text-based and merge-friendly (`Package.swift` + `project.yml`).

**Non-Goals:**
- Local inference execution, model downloading, or XPC worker targets (Pass 2).
- App Sandbox entitlements, Mac App Store compliance, or Sparkle/notarization CI (deferred).
- Browser/webview UI frameworks (Tauri, Wails, Electron).
- Live syncing with `~/.config/genifer/` or executing `{env:}` / `{cmd:}` shell directives.

## Decisions

### 1. Project layout: `GeniferCore` SwiftPM + XcodeGen `project.yml`
- **Choice**: Put all core types, networking, validation, persistence, and workflow orchestration in `GeniferCore/` (a pure Swift Package with zero SwiftUI/AppKit imports where possible; `ImageIO`/`Security` are available on macOS). Define the macOS app target in `project.yml` (XcodeGen), generating `Genifer.xcodeproj` (ignored in git).
- **Why**: Text-only diffing (no `.pbxproj` churn), fast headless `swift test`, and unblocked Pass 2 support for Metal shaders (`mlx-swift` requires Xcode's Metal build pipeline), Asset Catalogs (`AppIcon`), and future XPC/helper targets.
- **Alternatives considered**:
  - *Pure SwiftPM + shell bundle script*: struggles with `mlx-swift` `.metallib` compilation, icons, and helper target embedding.
  - *Hand-maintained `.xcodeproj`*: noisy `.pbxproj` merge conflicts and awkward CLI/agent edits.
  - *Wails / Tauri*: rejected because a browser-based frontend was explicitly out of scope.

### 2. Core directory layout
```text
genifer-gui/
  Package.swift                 # Root or GeniferCore/Package.swift
  project.yml                   # XcodeGen spec for GeniferApp
  justfile                      # Dev recipes (generate, build, test, run)
  GeniferCore/
    Package.swift
    Sources/GeniferCore/
      Models/                   # ModelInfo, Capabilities, Price, ReferenceImage, Draft, HistoryEntry
      Provider/                 # ImageProvider protocol, ModelRegistry, OpenRouterClient
      Storage/                  # AppPaths, SettingsStore, StateStore, PricingCacheStore, HistoryStore, KeychainStore
      Workflow/                 # ReferenceValidator, FilenameSanitizer, ImageSaver, GenerationService
    Tests/GeniferCoreTests/
  GeniferApp/
    GeniferApp.swift            # @main, WindowGroup, Settings scene, commands (Cmd+Return, Cmd+,, Cmd+V)
    AppModel.swift              # @Observable @MainActor state coordinator
    Views/
      StudioView.swift          # NavigationSplitView shell
      SidebarView.swift         # Models | History tabs, search, filter chips
      ModelRowView.swift        # Favorite star, name, muted price/availability
      PreviewCanvasView.swift   # Image/GIF/SVG display, checkerboard, drag-out, Quick Look
      ComposerView.swift        # Prompt editor (Up/Down recall), Ref chips, options bar, Generate button
      HistoryListView.swift     # Visual history thumbnails, search, reuse
      OnboardingView.swift      # First-run sheet (save key or skip)
      SettingsView.swift        # Cmd+, native settings form
    Bridges/
      PromptTextView.swift      # NSTextView wrapper for reliable Cmd+V image paste & edge Up/Down recall
      ImagePreviewView.swift    # NSImageView / WK-free SVG+GIF rendering + drag-out support
```

### 3. Pass 2-ready provider contract
- `ModelSource`: `enum ModelSource: String, Codable { case cloud, local }`
- `ModelAvailability`: `enum ModelAvailability: Codable, Equatable { case ready, notDownloaded(bytes: Int64?), downloading(progress: Double), unavailable(reason: String) }`
- `ImageProvider` protocol:
  - `func models() async throws -> [ModelInfo]`
  - `func pricing(for modelID: String) async throws -> ModelPrice`
  - `func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error>`
  - `func generateText(_ request: TextRequest) async throws -> String`
- `GenerationEvent`: `.status(String)` | `.progress(step: Int, total: Int)` | `.completed(GenerationResult)`
  - OpenRouter emits `.status("Generating...")` then `.completed(...)`.
  - Pass 2 local providers emit `.status("Loading model...")`, `.progress(step:total:)`, and `.completed(...)` with zero UI changes.
- `ModelRegistry` aggregates one or more `ImageProvider` instances (Pass 1 registers only `OpenRouterClient`; Pass 2 adds `LocalModelProvider`).
- `Capabilities` carries Pass 1 fields plus optional defaults for future simple local controls (without exposing them until a model advertises them).

### 4. Swift Concurrency & cancellation
- Use Swift 6 structured concurrency (`async/await`, `Task`, `actor` for `OpenRouterClient` model cache, `@MainActor @Observable` for `AppModel`).
- `GenerationService` tracks the active `Task`; cancelling it cancels the underlying `URLSession` data task immediately and emits a `.cancelled` outcome while preserving the user's draft.
- Pricing lookups run in a bounded `TaskGroup` (e.g., max 6 concurrent requests) in the background so the model picker stays immediately interactive and never hits rate-limit spikes.

### 5. macOS-native storage & Keychain
- Directory: `~/Library/Application Support/Genifer/` (resolved via `FileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)`).
  - `settings.json`: `outputDir`, `autoOpen`, `historyEnabled`, `smartFilenames`, `filenameModel`, `onboardingCompleted`.
  - `state.json`: `lastModelID`, `lastAspectRatio`, `lastTransparentBackground`, `favorites`.
  - `pricing-cache.json`: `{ version: 1, fetchedAt, prices }`, 24-hour TTL.
  - `history-cache.json`: `{ version: 1, entries }` (newest-first, unbounded).
  - Future Pass 2 models directory: `~/Library/Application Support/Genifer/models/`.
- Atomic writes (`Data.write(to:options:.atomic)`) for every JSON file.
- Keychain via `Security` framework generic password (`service: "com.genifer.app"`, `account: "openrouter-api-key"`), using the standard macOS file-based keychain (not `kSecUseDataProtectionKeychain`) so unsigned/Developer-ID GitHub Release builds work without provisioning profiles.

### 6. AppKit bridges kept deliberately minimal
Two small `NSViewRepresentable` wrappers where pure SwiftUI falls short on macOS:
1. **`PromptTextView` (`NSTextView`)**: cleanly intercepts `Cmd+V` (checking `NSPasteboard` for image data before falling back to normal text paste), handles `Cmd+Return` submit, and detects exact first-line/last-line cursor position for inline `Up`/`Down` history recall without breaking multi-line editing or native undo/spellcheck.
2. **Preview rendering & drag-out**: `NSImage` renders PNG/JPEG/WebP/GIF natively (use `NSImageView` with `animates = true` for reliable GIF playback and crisp SVG via `NSImage(data:)` or `CoreSVG` fallback? Standard AppKit `NSImage(data:)` supports PDF/vector well, and let's verify SVG support on macOS 15+/26/27 — if `NSImage(data:)` fails for any SVG edge case, QuickLook / `QLThumbnailGenerator` handles it cleanly without pulling in a full webview!). Checkerboard rendered as a SwiftUI `Canvas` behind the image. Drag-out uses SwiftUI `.onDrag { NSItemProvider(contentsOf: fileURL) }` (or `NSDraggingSource` if needed).

### 7. Direct single-window submission (no Review step)
- Replacing the TUI's `ctrl+s` -> `enter` review modal with `Cmd+Return` / `Generate` button displaying the inline price badge (e.g., `Generate · $0.02`) matches standard macOS expectations and unifies paid cloud models with free local models in Pass 2.
- Bare `Return` inserts a newline in the prompt editor.

## Risks / Trade-offs

- **`xcodegen` not yet installed** → Add an initial setup task (`brew install xcodegen`) and a `just generate` recipe; keep `GeniferCore` independently buildable/testable via `swift test`.
- **OpenRouter SVG rendering in AppKit** → `NSImage(data:)` renders standard SVGs on modern macOS, but complex SVGs may vary; fallback to `QLPreviewPanel` / Open in default viewer ensures the raw `.svg` file is always preserved and viewable.
- **No App Sandbox** → Simplifies arbitrary `output_dir`, Finder reveal, and Pass 2 local model/worker access, at the cost of requiring Developer ID + notarization later for clean Gatekeeper behavior on downloaded GitHub Releases.
- **Unbounded `history-cache.json` growth** → Matches `../genifer` parity; paginate/window rendering in `HistoryListView` (e.g., lazy list + async thumbnail cache) so hundreds or thousands of entries stay smooth.
- **API key in Keychain for local unsigned dev builds** → Standard macOS keychain prompts only if signature changes across rebuilds; keep the service/account stable and handle `errSecItemNotFound` gracefully.
- **Recraft Styles hardcoded input rules** → Mirror `../genifer`'s documented supplement for the 4 Recraft v4 Styles models cleanly in `OpenRouterClient` with a comment pointing to its source so it stays easy to remove once OpenRouter advertises those fields.

## Open Questions

- Exact minimum macOS deployment target (defaulting to macOS 14.0 Sonoma for `@Observable` + modern SwiftUI `NavigationSplitView`; can bump if needed).
- Exact Pass 2 local inference backend (`mlx-swift` vs. `stable-diffusion.cpp`) and curated model catalog — intentionally deferred to Pass 2.
