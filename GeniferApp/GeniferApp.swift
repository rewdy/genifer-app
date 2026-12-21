import SwiftUI
import AppKit
import GeniferCore

@main
struct GeniferApp: App {
    @State private var model: AppModel

    init() {
        // An explicit smoke-test root keeps packaged-app validation isolated from live settings and credentials.
        if let root = ProcessInfo.processInfo.environment["GENIFER_SMOKE_ROOT"], !root.isEmpty {
            let paths = AppPaths(supportDirectory: URL(fileURLWithPath: root, isDirectory: true))
            let requestedURL = ProcessInfo.processInfo.environment["GENIFER_SMOKE_CLOUD_URL"].flatMap(URL.init(string:))
            let mockURL = requestedURL.flatMap { $0.host == "127.0.0.1" ? $0 : nil }
            _model = State(initialValue: AppModel(paths: paths, credentialService: "com.genifer.app.smoke.\(paths.supportDirectory.lastPathComponent)", cloudBaseURL: mockURL ?? OpenRouterClient.defaultBaseURL))
        } else {
            _model = State(initialValue: AppModel())
        }
    }

    var body: some Scene {
        WindowGroup("Genifer") {
            StudioView(model: model)
                .frame(minWidth: 920, minHeight: 620)
                .task {
                    await model.start()
                }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Image") {
                    model.newImage()
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandMenu("Generate") {
                Button("Generate Image") {
                    model.generate()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canGenerate)

                Button("Cancel Generation") {
                    model.cancelGeneration()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(!model.isGenerating)

                Divider()

                Button("Re-generate") {
                    model.regenerate()
                }
                .disabled(model.lastOutcome?.isSuccess != true || model.isGenerating)

                Button("Vary Seed") {
                    model.varySeedAndGenerate()
                }
                .disabled(
                    model.lastOutcome?.isSuccess != true ||
                    model.isGenerating ||
                    !model.canVarySeed
                )
            }
        }

        Settings {
            SettingsView(model: model)
        }
    }
}
