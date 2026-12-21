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

            ModelSelectorView(model: model)
                .padding(.leading, 2)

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

private struct ModelSelectorView: View {
    @Bindable var model: AppModel
    @State private var isPresented = false
    @State private var searchText = ""

    private var sourceModels: [ModelInfo] {
        model.models.filter { $0.source == model.source }
    }

    private var filteredModels: [ModelInfo] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return sourceModels }
        return sourceModels.filter {
            $0.name.lowercased().contains(query) || $0.id.lowercased().contains(query)
        }
    }

    var body: some View {
        Button {
            isPresented = true
        } label: {
            HStack(spacing: 4) {
                Text(model.selectedModel?.name ?? "Select Model")
                    .font(.caption)
                    .foregroundStyle(model.selectedModel == nil ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Model")
        .accessibilityValue(model.selectedModel?.name ?? "No model selected")
        .help("Choose model")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            panel
        }
        .onChange(of: isPresented) { _, presented in
            if presented { searchText = "" }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                TextField("Search models...", text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .padding(10)

            Divider()

            panelContent
        }
        .frame(width: 320, height: 360)
    }

    @ViewBuilder
    private var panelContent: some View {
        if model.source == .cloud && !model.hasAPIKey {
            emptyState(
                icon: "key",
                title: "Add an API Key",
                message: "Connect your OpenRouter API key in Settings to browse cloud image models.",
                showRetry: false
            )
        } else if model.isLoadingModels && sourceModels.isEmpty {
            VStack(spacing: 8) {
                ProgressView()
                Text("Loading models...")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.source == .cloud, let err = model.cloudDiscoveryError {
            emptyState(
                icon: err.kind == .auth ? "lock.slash" : "wifi.exclamationmark",
                title: err.kind == .auth ? "Authentication Failed" : "Could Not Load Models",
                message: err.errorDescription ?? "Check your connection and try again.",
                showRetry: true
            )
        } else if model.source == .local && model.localDetails.isEmpty {
            emptyState(
                icon: "desktopcomputer",
                title: "Local Models Unavailable",
                message: model.localCatalogError ?? "The local catalog could not be loaded. Refresh models to retry.",
                showRetry: true
            )
        } else if sourceModels.isEmpty {
            emptyState(
                icon: "square.stack.3d.up.slash",
                title: "No Models Available",
                message: "No models are offered for the active source.",
                showRetry: true
            )
        } else if filteredModels.isEmpty {
            emptyState(
                icon: "magnifyingglass",
                title: "No Matching Models",
                message: "Try a different model name or identifier.",
                showRetry: false
            )
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(filteredModels) { item in
                        modelRow(item)
                    }
                }
                .padding(6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func modelRow(_ item: ModelInfo) -> some View {
        let isSelected = model.selectedModelID == item.id
        return Button {
            model.selectModel(item.id)
            isPresented = false
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(detailText(for: item))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(
                isSelected ? Color.accentColor.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func detailText(for item: ModelInfo) -> String {
        if item.source == .local {
            switch item.availability {
            case .ready:
                return "On-device · Available"
            case .notDownloaded(let bytes):
                if let bytes {
                    return "Download required · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
                }
                return "Download required"
            case .downloading(let progress):
                return "Downloading… \(Int(progress * 100))%"
            case .unavailable(let reason):
                return reason
            }
        }
        let price = model.prices[item.id] ?? .unknown
        if model.pricingLoadingIDs.contains(item.id) && price == .unknown {
            return "Loading pricing…"
        }
        return price.badgeText ?? "Pricing unavailable"
    }

    private func emptyState(icon: String, title: String, message: String, showRetry: Bool) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            HStack(spacing: 8) {
                if showRetry {
                    Button("Retry") {
                        Task { await model.refreshModels(force: true) }
                    }
                    .controlSize(.small)
                }
                SettingsLink {
                    Text(model.source == .cloud && !model.hasAPIKey ? "Set API Key…" : "Open Settings")
                }
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
