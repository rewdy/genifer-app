import SwiftUI
import AppKit
import GeniferCore

struct ComposerView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Non-fatal inline warnings or failure banner
            if let warning = model.inlineWarning {
                BannerRow(
                    icon: "exclamationmark.triangle.fill",
                    color: .orange,
                    text: warning,
                    dismissAction: { model.inlineWarning = nil }
                )
            } else if let outcome = model.lastOutcome, !outcome.isSuccess, outcome.failure != .cancelled {
                HStack(spacing: 8) {
                    Image(systemName: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                    Text(outcome.errorMessage ?? "Generation failed.")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer()
                    if outcome.isRetryable {
                        Button("Retry") { model.generate() }
                            .controlSize(.small)
                    } else if outcome.failure == .auth || outcome.failure == .noAPIKey {
                        SettingsLink { Text("Settings") }
                            .controlSize(.small)
                    }
                    Button {
                        model.lastOutcome = nil
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            // Reference image chips (only when model supports references and any are attached)
            if let caps = model.selectedModel?.capabilities,
               caps.acceptsReferenceImages,
               !model.draft.referenceImages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.draft.referenceImages) { ref in
                            ReferenceChipView(reference: ref) {
                                model.removeReference(id: ref.id)
                            }
                        }
                    }
                }
            }

            // Multi-line prompt editor
            PromptTextView(
                text: $model.draft.prompt,
                acceptsImagePaste: model.selectedModel?.capabilities.acceptsReferenceImages == true,
                onSubmit: { model.generate() },
                onPasteImage: { data in
                    model.attachReferenceData(data, filename: "pasted-image")
                },
                onRecallOlder: { model.recallOlder() },
                onRecallNewer: { model.recallNewer() },
                onDirectEdit: { model.noteDirectPromptEdit() },
                focusToken: 0
            )
            .frame(minHeight: 74, maxHeight: 140)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
            )
            .overlay(alignment: .topLeading) {
                if model.draft.prompt.isEmpty {
                    Text(placeholderText)
                        .font(.system(size: 13.5))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 13)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                }
            }

            if let selected = model.selectedModel {
                Text(selected.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.leading, 2)
            }

            if model.source == .local {
                Text(model.selectedModel?.availability.isReady == true ? "On-device · No provider charge" : "Select and install a fitting local model to generate.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // Capability-adaptive options bar + Generate / Cancel
            HStack(spacing: 10) {
                if let caps = model.selectedModel?.capabilities {
                    if caps.acceptsReferenceImages {
                        Button {
                            model.pickReferenceFiles()
                        } label: {
                            Label("Ref", systemImage: "paperclip")
                        }
                        .controlSize(.small)
                        .help("Attach reference image (or drag & drop / ⌘V)")
                    }

                    if model.source == .local, !model.fittingConfigurations.isEmpty {
                        Picker("Size", selection: Binding(get: { model.draft.local?.configuration.id ?? "" }, set: { id in
                            if let configuration = model.fittingConfigurations.first(where: { $0.id == id }) { model.chooseLocalConfiguration(configuration) }
                        })) {
                            ForEach(model.fittingConfigurations) { configuration in Text(configuration.id).tag(configuration.id) }
                        }
                        .labelsHidden().pickerStyle(.menu).controlSize(.small)
                        .help("Qualified local image dimensions")
                        .help(unavailableSizeExplanation)
                    } else if model.source == .cloud, !caps.aspectRatios.isEmpty {
                        Picker("Aspect Ratio", selection: $model.draft.aspectRatio) {
                            ForEach(caps.aspectRatios, id: \.self) { ratio in
                                Text(ratio).tag(ratio)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 92)
                        .controlSize(.small)
                        .help("Output aspect ratio")
                    }

                    if caps.supportsSeed {
                        HStack(spacing: 4) {
                            TextField("Auto seed", text: Binding(
                                get: { model.seedText },
                                set: { model.setSeedInput($0) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .frame(width: 96)
                            .help("Seed (blank for random)")

                            Button {
                                model.seedLocked.toggle()
                                if model.seedLocked && model.draft.seed == nil {
                                    model.randomizeSeed()
                                }
                            } label: {
                                Image(systemName: model.seedLocked ? "lock.fill" : "lock.open")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(model.seedLocked ? Color.accentColor : Color.secondary)
                            .help(model.seedLocked ? "Seed locked (click to unlock)" : "Lock seed")
                        }
                    }

                    if caps.supportsTransparentBackground {
                        Toggle("Transparent", isOn: Binding(
                            get: { model.isTransparentEnabled },
                            set: { model.setTransparent($0) }
                        ))
                        .toggleStyle(.button)
                        .controlSize(.small)
                    }

                    if caps.supportsAnimatedGIF {
                        Toggle("GIF", isOn: Binding(
                            get: { model.isAnimatedGIFEnabled },
                            set: { model.setAnimatedGIF($0) }
                        ))
                        .toggleStyle(.button)
                        .controlSize(.small)
                    }
                }

                Spacer(minLength: 8)

                if model.isGenerating {
                    HStack(spacing: 8) {
                        if let fraction = model.progressFraction {
                            ProgressView(value: fraction)
                                .frame(width: 80)
                        } else {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(model.progressLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Cancel") {
                            model.cancelGeneration()
                        }
                        .keyboardShortcut(.cancelAction)
                    }
                } else {
                    Button {
                        model.generate()
                    } label: {
                        Text(model.generateButtonTitle)
                            .fontWeight(.medium)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canGenerate)
                    .help("Generate image (⌘↩)")
                }
            }
        }
        .padding(14)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var unavailableSizeExplanation: String {
        let detail = model.selectedModel.flatMap { model.localDetails[$0.id] }
        let qualified = detail?.variant.identity.configurations ?? []
        guard qualified.count > model.fittingConfigurations.count else { return "Qualified local image dimensions" }
        let names = qualified.filter { !model.fittingConfigurations.contains($0) }.map(\.id).joined(separator: ", ")
        return "Larger sizes unavailable for this Mac's memory or storage: \(names)"
    }

    private var placeholderText: String {
        if model.selectedModel?.capabilities.acceptsReferenceImages == true {
            return "Describe your image… (⌘↩ to generate, ↑/↓ recall, ⌘V paste ref)"
        }
        return "Describe your image… (⌘↩ to generate, ↑/↓ recall history)"
    }
}

private struct ReferenceChipView: View {
    let reference: ReferenceImage
    let onRemove: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let nsImage = NSImage(data: reference.data) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.secondary.opacity(0.2))
                    .frame(width: 52, height: 52)
            }
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.75))
            }
            .buttonStyle(.plain)
            .offset(x: 4, y: -4)
            .help("Remove reference image")
        }
        .padding(4)
    }
}

private struct BannerRow: View {
    let icon: String
    let color: Color
    let text: String
    let dismissAction: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            Text(text).font(.caption).lineLimit(2)
            Spacer()
            Button(action: dismissAction) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}
