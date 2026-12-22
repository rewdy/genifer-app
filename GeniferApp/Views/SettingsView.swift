import SwiftUI
import AppKit
import GeniferCore

struct SettingsView: View {
    @Bindable var model: AppModel

    @State private var apiKeyDraft: String = ""
    @State private var hfDraft = ""
    @State private var outputDir: String = ""
    @State private var autoOpen: Bool = false
    @State private var historyEnabled: Bool = true
    @State private var smartFilenames: Bool = false
    @State private var filenameModel: String = ""

    @State private var statusText: String?
    @State private var errorText: String?

    var body: some View {
        Form {
            Section("OpenRouter API Key") {
                HStack {
                    SecureField(
                        model.hasAPIKey ? "Saved in Keychain (enter to replace)" : "sk-or-v1-...",
                        text: $apiKeyDraft
                    )
                    .onSubmit {
                        saveKey()
                    }
                    Button("Save Key") {
                        saveKey()
                    }
                    .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if model.hasAPIKey {
                        Button("Clear", role: .destructive) {
                            clearKey()
                        }
                    }
                }
                HStack {
                    Label(
                        model.hasAPIKey ? "Key stored in macOS Keychain" : "No API key stored",
                        systemImage: model.hasAPIKey ? "checkmark.shield.fill" : "exclamationmark.shield"
                    )
                    .font(.caption)
                    .foregroundStyle(model.hasAPIKey ? Color.green : Color.secondary)

                    Spacer()

                    Link("openrouter.ai/keys", destination: URL(string: "https://openrouter.ai/keys")!)
                        .font(.caption)
                }
            }

            Section("Local Models") {
                HStack {
                    SecureField(model.hasHFToken ? "Saved in Keychain (enter to replace)" : "Optional Hugging Face read token", text: $hfDraft)
                        .onSubmit {
                            saveToken()
                        }
                    Button("Save Token") {
                        saveToken()
                    }.disabled(hfDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if model.hasHFToken {
                        Button("Clear", role: .destructive) { do { try model.clearHFToken() } catch { errorText = error.localizedDescription } }
                    }
                }
                Link("Hugging Face access tokens", destination: URL(string: "https://huggingface.co/settings/tokens")!).font(.caption)
                Text("Public checkpoints require no token. A read token may be needed for gated models.").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Model and runtime storage: \(ByteCountFormatter.string(fromByteCount: model.localDiskBytes, countStyle: .file))")
                    Spacer()
                    Button("Reveal Models") { model.revealModels() }
                }
            }
            Section("Output & Workflow") {
                HStack {
                    TextField("~/Pictures/genifer", text: $outputDir)
                    Button("Choose…") {
                        chooseFolder()
                    }
                }
                Text("Defaults to ~/Pictures/genifer when left blank.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Auto-open generated images", isOn: $autoOpen)
                Toggle("Record generation history", isOn: $historyEnabled)
            }

            Section("Smart Filenames") {
                Toggle("Generate descriptive filenames", isOn: $smartFilenames)
                TextField("Filename text model ID (e.g. openai/gpt-4o-mini)", text: $filenameModel)
                    .disabled(!smartFilenames)
                Link("Browse OpenRouter models", destination: URL(string: "https://openrouter.ai/models")!)
                    .font(.caption)
            }

            HStack {
                if let errorText {
                    Text(errorText)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if let statusText {
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
                Spacer()
                Button("Save Settings") {
                    savePreferences()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .formStyle(.grouped)
        .frame(width: 550, height: 600)
        .onAppear(perform: loadCurrentValues)
    }

    private func loadCurrentValues() {
        model.updateLocalDiskUsage()
        outputDir = model.settings.outputDir
        autoOpen = model.settings.autoOpen
        historyEnabled = model.settings.historyEnabled
        smartFilenames = model.settings.smartFilenames
        filenameModel = model.settings.filenameModel
        errorText = nil
        statusText = nil
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            outputDir = url.path
        }
    }

    private func saveKey() {
        let raw = apiKeyDraft
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        errorText = nil
        statusText = nil
        Task {
            do {
                try await model.saveAPIKey(raw)
                apiKeyDraft = ""
                statusText = "API key saved to Keychain and models refreshed."
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func saveToken() {
        do {
            try model.saveHFToken(hfDraft)
            hfDraft = ""
            errorText = nil
            statusText = "Hugging Face token saved"
        } catch {
            statusText = nil
            errorText = error.localizedDescription
        }
    }

    private func clearKey() {
        do {
            try model.clearAPIKey()
            statusText = "API key cleared."
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func savePreferences() {
        do {
            try model.saveSettings(
                outputDir: outputDir,
                autoOpen: autoOpen,
                historyEnabled: historyEnabled,
                smartFilenames: smartFilenames,
                filenameModel: filenameModel
            )
        } catch {
            // Preserve prior active value in UI and show error.
            outputDir = model.settings.outputDir
            errorText = error.localizedDescription
            statusText = nil
            return
        }

        let pendingKey = apiKeyDraft
        let pendingToken = hfDraft
        let hasKey = !pendingKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasToken = !pendingToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasKey || hasToken else {
            errorText = nil
            statusText = "Settings saved."
            return
        }

        errorText = nil
        statusText = nil
        Task {
            do {
                if hasKey {
                    try await model.saveAPIKey(pendingKey)
                    apiKeyDraft = ""
                }
                if hasToken {
                    try model.saveHFToken(pendingToken)
                    hfDraft = ""
                }
                statusText = hasKey ? "Settings and API key saved to Keychain." : "Settings and Hugging Face token saved."
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}
