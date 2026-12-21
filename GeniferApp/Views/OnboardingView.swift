import SwiftUI

struct OnboardingView: View {
    @Bindable var model: AppModel
    @State private var apiKey: String = ""
    @State private var errorMessage: String?
    @State private var isSaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.system(size: 36))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to Genifer")
                        .font(.title2.bold())
                    Text("Simple, fast image generation with OpenRouter.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Text("Enter your OpenRouter API key to browse and run cloud image models. Your key is stored securely in the macOS Keychain.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                SecureField("sk-or-v1-...", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
                Link("Get an API key at openrouter.ai", destination: URL(string: "https://openrouter.ai/keys")!)
                    .font(.caption)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Skip for Now") {
                    Task { await model.completeOnboarding(apiKey: nil) }
                }
                .disabled(isSaving)

                Spacer()

                Button("Continue") {
                    let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        errorMessage = "Enter an API key or choose Skip for Now."
                        return
                    }
                    isSaving = true
                    errorMessage = nil
                    Task {
                        await model.completeOnboarding(apiKey: trimmed)
                        isSaving = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isSaving)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}
