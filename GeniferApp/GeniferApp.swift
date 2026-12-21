import SwiftUI
import AppKit
import GeniferCore

@main
struct GeniferApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("Genifer") {
            StudioView(model: model)
                .frame(minWidth: 920, minHeight: 620)
                .task {
                    await model.start()
                }
                .sheet(isPresented: $model.showOnboarding) {
                    OnboardingView(model: model)
                        .interactiveDismissDisabled()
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
                    model.selectedModel?.capabilities.supportsSeed != true
                )
            }
        }

        Settings {
            SettingsView(model: model)
        }
    }
}
