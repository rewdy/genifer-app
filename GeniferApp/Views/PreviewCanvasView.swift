import SwiftUI
import QuickLook
import GeniferCore

struct PreviewCanvasView: View {
    @Bindable var model: AppModel
    @State private var quickLookURL: URL?

    var body: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)

            if let outcome = model.lastOutcome, outcome.isSuccess, let data = outcome.data, let url = outcome.path {
                ZStack {
                    if showsCheckerboard(for: outcome.mediaType) {
                        CheckerboardBackground()
                    } else {
                        Color(nsColor: .underPageBackgroundColor).opacity(0.4)
                    }
                    ImagePreviewView(data: data)
                        .padding(12)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.secondary.opacity(0.15), lineWidth: 1)
                )
                .padding(.horizontal, 24)
                .onDrag {
                    NSItemProvider(contentsOf: url) ?? NSItemProvider()
                }

                // Metadata row
                HStack(spacing: 16) {
                    Label(url.lastPathComponent, systemImage: "doc")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let local = outcome.local {
                        Label("Local · \(local.configuration.width)×\(local.configuration.height)", systemImage: "desktopcomputer")
                    } else if outcome.costUSD > 0 {
                        Label(ModelPrice.formatUSD(outcome.costUSD), systemImage: "dollarsign.circle")
                    }
                    if let seed = outcome.seed {
                        Label("Seed \(seed)", systemImage: "number")
                    }
                    if let msg = model.statusMessage {
                        Text(msg).foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                // Post-generation actions
                HStack(spacing: 8) {
                    Button { model.openResultInViewer() } label: {
                        Label("Open", systemImage: "arrow.up.forward.app")
                    }
                    Button { model.revealResultInFinder() } label: {
                        Label("Finder", systemImage: "folder")
                    }
                    Button { model.copyResultToClipboard() } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    Button { quickLookURL = url } label: {
                        Label("Quick Look", systemImage: "eye")
                    }
                    .keyboardShortcut(.space, modifiers: [])

                    Divider().frame(height: 18)

                    Button("Re-generate") { model.regenerate() }
                        .disabled(model.isGenerating)

                    if model.canVarySeed {
                        Button("Vary Seed") { model.varySeedAndGenerate() }
                            .disabled(model.isGenerating)
                    }
                }
                .controlSize(.small)
                .padding(.bottom, 8)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 42))
                        .foregroundStyle(.tertiary)
                    if let selected = model.selectedModel {
                        Text(selected.name)
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        Text("Write a prompt below and press ⌘↩ to generate.")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                    } else if model.source == .local {
                        Text("Select a local model to get started").font(.headline).foregroundStyle(.secondary)
                    } else if model.hasAPIKey {
                        Text("Select a model to get started")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Welcome to Genifer")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        Text("Add your OpenRouter API key in Settings (⌘,) to start generating.")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                        SettingsLink {
                            Text("Open Settings")
                        }
                        .padding(.top, 4)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .quickLookPreview($quickLookURL)
    }

    private func showsCheckerboard(for mediaType: String?) -> Bool {
        guard let mt = mediaType?.lowercased() else { return false }
        return mt == "image/png" || mt == "image/webp" || mt == "image/svg+xml"
    }
}
