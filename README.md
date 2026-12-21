# Genifer

Genifer is a native macOS image generation studio built with SwiftUI and AppKit. It brings OpenRouter's image models into a focused desktop workflow for composing prompts, generating images, and iterating on results.

## Features

- Browse OpenRouter image models with search, favorites, capability filters, and pricing information.
- Compose prompts with reference images from files, drag and drop, or the clipboard.
- Adjust aspect ratio, seed, transparency, and animated GIF output when supported by the selected model.
- Preview generated images, including transparency, animated GIFs, and SVGs, and open, copy, or reveal saved files in Finder.
- Reuse prompts and compatible settings from searchable generation history.
- Save images to a custom folder with optional descriptive filenames.

## Install and use

Genifer targets macOS 14 (Sonoma) and later on Apple Silicon and Intel Macs. Download the latest universal app ZIP from [GitHub Releases](https://github.com/rewdy/genifer-app/releases/latest), extract it, and move `Genifer.app` to Applications.

The current releases are ad-hoc signed development builds. They have not been Developer ID signed or notarized, so macOS Gatekeeper may require approval before opening them. See [Apple's guidance on opening apps safely](https://support.apple.com/en-us/102445).

1. Create an [OpenRouter API key](https://openrouter.ai/keys).
2. Launch Genifer and enter the key during onboarding or in Settings (`⌘,`). Genifer stores the key in macOS Keychain.
3. Choose an image model, enter a prompt, and press `⌘Return` to generate.

Images are saved to `~/Pictures/genifer` by default. Settings lets you change the output directory, configure smart filenames, and opt out of generation history. Model usage is billed by OpenRouter under your account.

## Development

Install Xcode 26 or newer, [XcodeGen](https://github.com/yonaskolb/XcodeGen), and [just](https://github.com/casey/just). The Xcode 26 SDK is required to compile the glass toolbar controls, with availability checks for earlier macOS versions.

```sh
git clone https://github.com/rewdy/genifer-app.git
cd genifer-app
brew install xcodegen just
just test
just run
```

`just generate` creates `Genifer.xcodeproj` from `project.yml`, `just build` builds the Debug app, and `just run` builds and launches it. The app bundle is located at `build/Build/Products/Debug/Genifer.app`.

### Project layout

| Path | Contents |
| --- | --- |
| `GeniferApp/` | SwiftUI views, AppKit bridges, and application state |
| `GeniferCore/` | Swift package for providers, generation, validation, and storage |
| `project.yml` | XcodeGen project definition |
| `openspec/` | Product specifications and change history |

The core tests use mocked provider responses and temporary storage. They do not require an OpenRouter API key.

## CI and releases

The [macOS workflow](.github/workflows/macos.yml) runs on pushes to `main`, pull requests, and version tags. It tests GeniferCore, verifies a Release build, and attaches a ZIP containing the macOS app bundle to the workflow run.

To publish a new version, push a tag in `vMAJOR.MINOR.PATCH` format from the intended commit. For example:

```sh
git tag -a v0.1.1 -m "Genifer v0.1.1"
git push origin v0.1.1
```

The tag supplies the app version, and the workflow publishes the ZIP with generated release notes after the checks succeed. If a tagged build fails due to the workflow configuration, dispatch the workflow from `main` with the existing `release_tag` to rebuild the tagged source using the corrected workflow. Developer ID signing and notarization can be added when release credentials are configured.
