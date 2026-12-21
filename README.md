# Genifer

Genifer is a native macOS image generation studio built with SwiftUI and AppKit. It brings OpenRouter and on-device MLX image models into a focused desktop workflow for composing prompts, generating images, and iterating on results.

## Features

- Browse OpenRouter and Local image models with search, favorites, capability filters, and pricing or availability information. Switch between Models and History with the icon switcher in the sidebar toolbar, and hide or show the sidebar with the separate toggle beside it.
- Choose the active model from the sidebar or the searchable model selector between the prompt editor and options bar. The selector groups OpenRouter and downloaded Local models under headings, puts the active source first, and can switch sources directly.
- Compose prompts with reference images from files, drag and drop, or the clipboard.
- Adjust aspect ratio, seed, transparency, and animated GIF output when supported by the selected model.
- Preview generated images, including transparency, animated GIFs, and SVGs, and open, copy, or reveal saved files in Finder.
- Reuse prompts and compatible settings from searchable generation history.
- Save images to a custom folder with optional descriptive filenames.

## Install and use

Genifer targets macOS 14 (Sonoma) and later on Apple Silicon and Intel Macs. Download the latest universal app ZIP from [GitHub Releases](https://github.com/rewdy/genifer-app/releases/latest), extract it, and move `Genifer.app` to Applications.

The current releases are ad-hoc signed development builds. They have not been Developer ID signed or notarized, so macOS Gatekeeper may require approval before opening them. See [Apple's guidance on opening apps safely](https://support.apple.com/en-us/102445).

1. Launch Genifer and select OpenRouter or Local in the Models pane.
2. For OpenRouter, create an [API key](https://openrouter.ai/keys) and save it in Settings (`⌘,`). For Local, choose a fitting model and select Download.
3. Choose a ready image model from the sidebar or the composer model selector (which lists downloaded Local models), enter a prompt, and press `⌘Return` to generate.

Images are saved to `~/Pictures/genifer` by default. Settings lets you change the output directory, configure smart filenames, and opt out of generation history. OpenRouter model usage is billed under your account. Local images have no provider charge and use timestamped filenames.

### Local models

Local generation requires Apple Silicon and macOS 15 or newer. Genifer automatically installs its pinned Python, MLX, and MFLUX environment in Application Support when you explicitly start setup. No existing Python installation, package manager, or terminal is required. The first setup downloads the runtime and selected model, and subsequent generation works offline. The Local list shows required storage, installation state, license, and hardware fitness based on measured configurations. Public model downloads require no token. An optional Hugging Face read token for gated checkpoints can be saved separately in Keychain through Settings.

Initial qualified models include FLUX.2 Klein 4B Q4 (4.62 GB, supports a qualified PNG reference), FLUX.2 Klein 4B Q6 (6.59 GB, small text-to-image preset), and Z-Image Turbo Q4 (5.90 GB). Fitting presets are selected according to memory, pressure, and volume capacity. Only downloaded Local models appear in the composer model selector; install other variants from the Local browser in the sidebar. Installation and generation can be cancelled. Remove individual downloads through the Local browser and reveal the model directory in Settings.

## Development

Install Xcode 26 or newer, [XcodeGen](https://github.com/yonaskolb/XcodeGen), and [just](https://github.com/casey/just). The Xcode 26 SDK is required to compile the glass toolbar controls, with availability checks for earlier macOS versions.

```sh
git clone https://github.com/rewdy/genifer-app.git
cd genifer-app
brew install xcodegen just
just test
just run
```

`just generate` verifies and prepares the pinned arm64 uv bootstrap and creates `Genifer.xcodeproj` from `project.yml`, `just build` builds the Debug app, and `just run` builds and launches it. The app bundle is located at `build/Build/Products/Debug/Genifer.app`.

### Project layout

| Path | Contents |
| --- | --- |
| `GeniferApp/` | SwiftUI views, AppKit bridges, and application state |
| `GeniferCore/` | Swift package for providers, generation, validation, and storage |
| `project.yml` | XcodeGen project definition |
| `openspec/` | Product specifications and change history |

The core tests use mocked provider responses and temporary storage. They do not require an OpenRouter API key. Run `python3 -B scripts/test-local-worker.py` for the isolated worker protocol tests. The active [local generation change](openspec/changes/local-mlx-generation/progress.md) records the current implementation and validation status.

## CI and releases

The [macOS workflow](.github/workflows/macos.yml) runs on pushes to `main`, pull requests, and version tags. It tests GeniferCore, verifies the universal Release build and packaged runtime resources, and attaches a ZIP containing the macOS app bundle to the workflow run.

To publish a new version, push a tag in `vMAJOR.MINOR.PATCH` format from the intended commit. For example:

```sh
git tag -a v0.1.1 -m "Genifer v0.1.1"
git push origin v0.1.1
```

The tag supplies the app version, and the workflow publishes the ZIP with generated release notes after the checks succeed. If a tagged build fails due to the workflow configuration, dispatch the workflow from `main` with the existing `release_tag` to rebuild the tagged source using the corrected workflow. Developer ID signing and notarization can be added when release credentials are configured.
