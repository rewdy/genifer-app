# AGENTS.md

Guidance for agents working in the Genifer repository. Genifer is a native macOS image generation studio (SwiftUI + AppKit) supporting OpenRouter cloud models and on-device MLX image models.

## Commands

Use the `justfile` recipes (requires Xcode 26+, `xcodegen`, `just`):

```sh
just generate   # runs scripts/prepare-local-runtime.sh then xcodegen generate
just test       # swift test --package-path GeniferCore
just build      # generate + xcodebuild Debug app into build/
just run        # build + open build/Build/Products/Debug/Genifer.app
just clean      # remove generated xcodeproj, build/, GeniferCore/.build
```

Python worker protocol tests (no MLX import, fake adapter):

```sh
python3 -B scripts/test-local-worker.py
```

CI (`.github/workflows/macos.yml`) runs `swift test --package-path GeniferCore`, the Python worker tests, then a universal Release build (`ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO`) and verifies the app bundle/runtime resources. It creates and unlocks a temporary Keychain before tests because the Keychain tests write real generic-password items.

Smoke helpers:
- `scripts/smoke-cloud.py` serves a loopback fake OpenRouter on `127.0.0.1:48763`.
- Launch with env `GENIFER_SMOKE_ROOT=<dir>` to isolate Application Support data and use a per-root Keychain service. Combine with `GENIFER_SMOKE_CLOUD_URL=http://127.0.0.1:48763` (only `127.0.0.1` hosts are accepted) to point the cloud provider at the mock.

## Layout and architecture

- `GeniferApp/` — SwiftUI app target. `GeniferApp.swift` is `@main` and wires `AppModel`; `AppModel.swift` is the single `@Observable @MainActor` app state/service coordinator (stores, providers, generation flow, selection, history). `Views/` are SwiftUI screens; `Bridges/` are AppKit `NSViewRepresentable` wrappers (`PromptTextView`, `ImagePreviewView`). `Resources/LocalRuntime/` is bundled as a folder resource (must be excluded from normal source compilation in `project.yml`).
- `GeniferCore/` — Swift package (library target) with no SwiftUI dependencies. Subfolders:
  - `Models/` — shared Codable domain types: `ModelSource` (`.cloud` / `.local`), `ModelInfo`, `Capabilities`, `GenerationRequest`/`GenerationEvent`/`Draft`, `LocalGenerationConfiguration`, `LocalGenerationProvenance`, persistence models.
  - `Provider/` — `ImageProvider` protocol and `ModelRegistry` actor (aggregates providers, refreshes catalogs concurrently, routes generation/pricing by exact model ID and source). `OpenRouterClient` implements cloud API calls.
  - `Workflow/` — `GenerationService` (runs a draft end-to-end: stream events, best-effort smart filename via text model, save image, append history), `ReferenceValidator` (header-only ImageIO inspection, 20 MiB cap).
  - `Storage/` — `AppPaths` (all files under `~/Library/Application Support/Genifer/`), JSON stores (`SettingsStore`, `StateStore`, `HistoryStore`, `PricingCacheStore` with version fields and legacy decoding defaults), `KeychainStore` implementing `SecretStore`.
  - `Local/` — local MLX pipeline: `LocalCatalog`/`HuggingFaceClient` (curated catalog validation, checkpoint download), `LocalHardware` (fitness policy), `LocalInstallation` (`LocalModelLibrary` download/verify/activate/remove), `LocalRuntime` (`LocalRuntimeManager`, pinned uv/Python/MLX provisioning), `LocalProcess` (subprocess runner with cancellation/SIGKILL fallback), `LocalWorker` (`LocalWorkerSupervisor`, JSONL schema v1 protocol over stdin/stdout), `LocalMLXProvider`.
- `GeniferApp/Resources/LocalRuntime/` — bundled Python worker (`worker.py`), `catalog.json`, hashed `requirements.txt`; `uv` binary is downloaded/verified by `prepare-local-runtime.sh` and gitignored.
- `openspec/` — spec-driven product docs. `openspec/specs/*/spec.md` are specs; `openspec/changes/local-mlx-generation/` is the in-progress change with `progress.md` tracking status. The `openspec-*` skills (`.crush/skills/`, `.agents/skills/`) are used for OpenSpec workflow; verify changes with `openspec validate <change> --strict` when relevant.
- `project.yml` — XcodeGen source of truth; `Genifer.xcodeproj` is generated and gitignored. Edit `project.yml`, not the pbxproj. Deployment target is macOS 14, but local MLX runtime requires Apple Silicon + macOS 15+.

## Key patterns and conventions

- **Two model sources share one registry**: Cloud model IDs are provider IDs; local IDs always have prefix `local:` and must match `request.source == .local`. `ModelRegistry.generate` requires exactly one provider discovery matching the ID, matching source, a ready availability state, and `(source == .local) == id.hasPrefix("local:")`; otherwise it fails with `GenerationError(.invalidInput, ...)`. Local text generation is explicitly rejected; cloud smart naming always routes to the cloud provider.
- **Errors** are `GenerationError(kind, detail)` with `GenerationFailureKind` categories; map cancellation to `.cancelled`. User-facing messages are plain English, and local validation errors and stale metadata must cause hard rejection.
- **Local integrity boundary is strict**: `LocalMLXProvider` and `LocalWorkerSupervisor` verify runtime/revision/configuration/seed/dimensions and reject mismatched or symlinked outputs. Worker protocol is single-line JSON with `schema: 1`, events `status`, `progress`, `validated`, `completed`, `failed`. Update `worker.py`, Swift `LocalWorker` types, and `scripts/test-local-worker.py` together if protocol changes; runtime version strings (`LocalRuntimeManager.runtimeVersion` and `worker.py:RUNTIME`) must match and align with `catalog.json` variants.
- **JSON persistence** uses `JSONFileIO` (ISO-8601 dates, pretty sorted keys) and versioned caches; new persisted fields/old files must stay backward-compatible via custom Codable `decodeIfPresent` defaults (see `Models.swift`, `PersistenceModels.swift`).
- **`AppModel` is the only app-level coordinator**: it owns the `ModelRegistry`, `GenerationService`, Keychain stores (cloud key and Hugging Face token use separate accounts, `KeychainStore.huggingFace`), and local install tasks. Polling/cancellation is done with `Task`s stored on the model; keep UI logic out of `GeniferCore`.
- **Local installation** validates catalog entries (`LocalVariant.isQualified`), allowed file paths/extensions, hashes, active/pending directories, and runtime manifest before considering models ready. Downloads are resumable per-file with progress callbacks; `LocalFitnessPolicy` checks arm64/macOS 15/memory pressure/available disk.
- **Tests** use Swift Testing (`import Testing`, `@Suite`, `@Test`, `#expect`), not XCTest. Mock `URLProtocol`, fake `ImageProvider`, fake `LocalProcessRunning`, and temp directories/stores. Python tests use `unittest` with fake adapter and must not import MLX.
- **Formatting/style**: Swift 6 concurrency (`Sendable` modeled throughout; actors for providers/registry/runtime/supervisor; `@MainActor` UI). Match existing code style, no comments unless necessary, no em dashes in code. Do not add files/phases manually to the pbxproj; use `project.yml`.
