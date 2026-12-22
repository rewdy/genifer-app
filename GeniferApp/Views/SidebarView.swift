import SwiftUI
import GeniferCore

struct SidebarView: View {
    @Bindable var model: AppModel
    @Binding var columnVisibility: NavigationSplitViewVisibility
    @State private var showAddModel = false

    var body: some View {
        VStack(spacing: 0) {
            switch model.sidebarTab {
            case .models:
                modelsPane
            case .history:
                HistoryListView(model: model)
            }
        }
        .toolbar {
            if #available(macOS 26.0, *) {
                ToolbarSpacer(.flexible, placement: .automatic)
            }
            if columnVisibility != .detailOnly {
                ToolbarItem(placement: .automatic) {
                    SidebarTabSwitcher(selection: $model.sidebarTab)
                }
            }
            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .automatic)
            }
            ToolbarItem(placement: .automatic) {
                SidebarVisibilityToggle(columnVisibility: $columnVisibility)
            }
        }
        .toolbar(removing: .sidebarToggle)
        .sheet(isPresented: $showAddModel) {
            AddLocalModelSheet(model: model)
        }
    }

    private var modelsPane: some View {
        VStack(spacing: 0) {
            Picker("Provider", selection: Binding(get: { model.source }, set: { model.selectSource($0) })) {
                Text("OpenRouter").tag(ModelSource.cloud)
                Text("Local").tag(ModelSource.local)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
            // Search field
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                TextField("Search models...", text: $model.searchText)
                    .textFieldStyle(.plain)
                if !model.searchText.isEmpty {
                    Button {
                        model.searchText = ""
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
            .padding(.horizontal, 12)

            // Composable capability filter chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    FilterChip(title: "Transparent", isOn: $model.filters.transparent)
                    FilterChip(title: "GIF", isOn: $model.filters.animatedGIF)
                    FilterChip(title: "Refs", isOn: $model.filters.references)
                    FilterChip(title: "Seed", isOn: $model.filters.seed)
                    FilterChip(title: "SVG", isOn: $model.filters.svg)

                    if model.filters.hasActiveFilters {
                        Button("Clear") {
                            model.filters.clear()
                        }
                        .font(.caption)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }

            Divider()
            if model.source == .local, let error = model.localCatalogError {
                HStack {
                    Text(error).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    Button("Retry") { Task { await model.refreshModels(force: true) } }.controlSize(.small)
                }.padding(8)
            }

            if model.source == .cloud && !model.hasAPIKey {
                emptyState(
                    icon: "key",
                    title: "Add an API Key",
                    message: "Connect your OpenRouter API key in Settings to browse cloud image models.",
                    showRetry: false
                )
            } else if model.isLoadingModels && model.visibleModels.isEmpty {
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
                emptyState(icon: "desktopcomputer", title: "Local Models Unavailable", message: "The local catalog could not be loaded. Refresh models to retry.", showRetry: true)
            } else if model.visibleModels.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("No matching models")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if model.filters.hasActiveFilters {
                        Button("Clear Filters") {
                            model.filters.clear()
                        }
                        .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: Binding(
                    get: { model.selectedModelID },
                    set: { id in
                        if let id { model.selectModel(id) }
                    }
                )) {
                    if model.source == .local {
                        let installedIDs = Set(model.localDetails.values.filter { $0.status.isInstalled }.map { $0.variant.id })
                        let items = model.visibleModels
                        let installed = items.filter { installedIDs.contains($0.id) }
                        let available = items.filter { !installedIDs.contains($0.id) }
                        ForEach(installed) { item in
                            modelRow(item)
                        }
                        if !installed.isEmpty && !available.isEmpty {
                            Divider()
                                .listRowSeparator(.hidden)
                                .selectionDisabled(true)
                                .accessibilityHidden(true)
                                .padding(.vertical, 2)
                        }
                        ForEach(available) { item in
                            modelRow(item)
                        }
                    } else {
                        ForEach(model.visibleModels) { item in
                            modelRow(item)
                        }
                    }
                }
                .listStyle(.sidebar)
            }

            if model.source == .local {
                Divider()
                Button {
                    showAddModel = true
                } label: {
                    Label("Add Model from Link…", systemImage: "plus")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder
    private func modelRow(_ item: ModelInfo) -> some View {
        if item.source == .local, let detail = model.localDetails[item.id] {
            LocalVariantRow(model: model, item: item, detail: detail)
                .tag(item.id)
        } else {
            ModelRowView(modelInfo: item, isFavorite: model.appState.favoriteSet.contains(item.id),
                         price: model.prices[item.id] ?? .unknown, isPricingLoading: model.pricingLoadingIDs.contains(item.id),
                         onToggleFavorite: { model.toggleFavorite(item.id) })
                .tag(item.id)
        }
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

struct SidebarVisibilityToggle: View {
    @Binding var columnVisibility: NavigationSplitViewVisibility

    private var isSidebarVisible: Bool {
        columnVisibility != .detailOnly
    }

    var body: some View {
        Button {
            withAnimation {
                columnVisibility = isSidebarVisible ? .detailOnly : .all
            }
        } label: {
            Image(systemName: "sidebar.left")
        }
        .accessibilityLabel(isSidebarVisible ? "Hide Sidebar" : "Show Sidebar")
        .help(isSidebarVisible ? "Hide Sidebar" : "Show Sidebar")
    }
}

struct SidebarTabSwitcher: View {
    @Binding var selection: SidebarTab

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SidebarTab.allCases) { tab in
                let isSelected = selection == tab
                Button {
                    selection = tab
                } label: {
                    Image(systemName: icon(for: tab))
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 28, height: 28)
                        .foregroundStyle(Color.primary)
                        .background(
                            isSelected ? Color.primary.opacity(0.1) : Color.clear,
                            in: Circle()
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.rawValue)
                .help(tab.rawValue)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
    }

    private func icon(for tab: SidebarTab) -> String {
        switch tab {
        case .models: return "sparkles.rectangle.stack"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

struct FilterChip: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Text(title)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    isOn ? Color.accentColor.opacity(0.2) : Color(nsColor: .controlBackgroundColor),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(isOn ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: 1)
                )
                .foregroundStyle(isOn ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

struct ModelRowView: View {
    let modelInfo: ModelInfo
    let isFavorite: Bool
    let price: ModelPrice
    let isPricingLoading: Bool
    let onToggleFavorite: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onToggleFavorite) {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.caption)
                    .foregroundStyle(isFavorite ? Color.yellow : Color.secondary.opacity(0.4))
            }
            .buttonStyle(.plain)
            .help(isFavorite ? "Remove from Favorites" : "Add to Favorites")

            VStack(alignment: .leading, spacing: 2) {
                Text(modelInfo.name)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack(spacing: 6) {
                    if modelInfo.source != .local, let badge = price.badgeText {
                        Text(badge)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if isPricingLoading {
                        Text("…")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    capabilityCues
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var capabilityCues: some View {
        let caps = modelInfo.capabilities
        if caps.acceptsReferenceImages {
            Text("refs").font(.caption2).foregroundStyle(.tertiary)
        }
        if caps.supportsTransparentBackground {
            Text("alpha").font(.caption2).foregroundStyle(.tertiary)
        }
        if caps.supportsAnimatedGIF {
            Text("gif").font(.caption2).foregroundStyle(.tertiary)
        }
        if caps.supportsSVG {
            Text("svg").font(.caption2).foregroundStyle(.tertiary)
        }
    }
}

private struct LocalVariantRow: View {
    @Bindable var model: AppModel
    let item: ModelInfo
    let detail: LocalModelPresentation
    @State private var confirmDownload = false
    @State private var confirmRemove = false
    @State private var confirmRemoveCustom = false
    @State private var showDetails = false

    private var variant: LocalVariant { detail.variant }
    private var size: String { ByteCountFormatter.string(fromByteCount: variant.requiredBytes, countStyle: .file) }
    private var busy: Bool { model.localTasks[item.id] != nil }
    private var isSelected: Bool { model.selectedModelID == item.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ModelRowView(modelInfo: item, isFavorite: model.appState.favoriteSet.contains(item.id), price: .free,
                         isPricingLoading: false, onToggleFavorite: { model.toggleFavorite(item.id) })
            HStack(spacing: 6) {
                Text("\(variant.identity.quantization) · \(detail.status.isInstalled ? "Installed" : size)")
                Text(detail.fitness.level.rawValue).foregroundStyle(detail.fitness.canRun ? Color.green : Color.secondary)
                Spacer(minLength: 0)
                Button { showDetails.toggle() } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Model details")
                    .help("Model details")
                    .popover(isPresented: $showDetails) { information }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            if case .downloading(let received, let total) = detail.status {
                ProgressView(value: Double(received), total: Double(total))
                    .tint(isSelected ? Color.white : Color.accentColor)
                Text("\(ByteCountFormatter.string(fromByteCount: received, countStyle: .file)) of \(size)")
                    .font(.caption2)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
            }
            if case .downloading = detail.status {} else if let message = model.installMessages[item.id] {
                Text(message).font(.caption2).lineLimit(3).foregroundStyle(.secondary)
            }
            if model.selectedModelID == item.id || busy {
                HStack {
                    if busy {
                        Button("Cancel") { model.cancelLocal(item.id) }.accessibilityLabel("Cancel download \(variant.name)")
                    } else if detail.status.isInstalled {
                        if !detail.runtimeReady {
                            Button("Set Up") { confirmDownload = true }.disabled(!detail.fitness.canRun).accessibilityLabel("Set up runtime for \(variant.name)")
                        }
                        if detail.isCustom {
                            Button("Remove Model", role: .destructive) { confirmRemoveCustom = true }.accessibilityLabel("Remove custom model \(variant.name)")
                        } else {
                            Button("Remove Download", role: .destructive) { confirmRemove = true }.accessibilityLabel("Remove download \(variant.name)")
                        }
                    } else {
                        Button(downloadTitle) { confirmDownload = true }.disabled(!detail.fitness.canRun).accessibilityLabel("\(downloadTitle) \(variant.name)")
                        if variant.gated {
                            SettingsLink { Text("Token…") }
                            if let url = variant.sourceURL { Link("Access", destination: url) }
                        }
                        if detail.isCustom {
                            Button("Remove Model", role: .destructive) { confirmRemoveCustom = true }.accessibilityLabel("Remove custom model \(variant.name)")
                        }
                    }
                }.controlSize(.small)
                if !detail.fitness.canRun { Text(detail.fitness.reason).font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
        .confirmationDialog("Download \(variant.name)?", isPresented: $confirmDownload, titleVisibility: .visible) {
            Button("Download") { model.installLocal(item.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(detail.runtimeReady ? "Model files require \(size)." : "First-time setup installs an isolated Python and MLX runtime (up to 3 GiB of setup storage) plus \(size) for this model.")
        }
        .confirmationDialog("Remove \(variant.name)?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove Download", role: .destructive) { model.removeLocal(item.id) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Saved images and history remain available.") }
        .confirmationDialog("Remove \(variant.name) from Local models?", isPresented: $confirmRemoveCustom, titleVisibility: .visible) {
            Button("Remove Model", role: .destructive) { model.removeCustomLocalModel(item.id) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes the custom model link and any downloaded weights. Saved images and history remain available.") }
    }

    private var downloadTitle: String {
        switch detail.status {
        case .repair: return "Repair"
        case .failed, .cancelled: return "Retry"
        default: return "Download"
        }
    }

    private var information: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(variant.name).font(.headline)
            Text("\(variant.identity.quantization) · \(size) · \(variant.license)").font(.caption)
            if let url = variant.sourceURL { Link("View model and license", destination: url) }
            Text(detail.fitness.level.rawValue).font(.subheadline.bold())
            Text(detail.fitness.reason).font(.caption)
            Text(detail.status.isInstalled ? "Weights installed" : "Weights require download").font(.caption)
            Text(detail.runtimeReady ? "Runtime ready" : "Runtime setup required").font(.caption)
            if let recommended = model.localDetails.values.filter({ $0.variant.identity.family == variant.identity.family && $0.fitness.canRun }).max(by: { $0.variant.identity.quantization < $1.variant.identity.quantization }) {
                Text("Recommended fitting variant: \(recommended.variant.name)").font(.caption)
            }
        }.padding(14).frame(width: 260)
    }
}

private struct AddLocalModelSheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var errorText: String?
    @State private var isAdding = false

    private var trimmedLink: String {
        link.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Local Model").font(.headline)
            Text("Paste a link to an mflux model on Hugging Face. Genifer currently supports FLUX.2 Klein 4B, Z-Image Turbo, and Qwen-Image 2.1 Turbo repositories.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("https://huggingface.co/mflux-community/...", text: $link)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    add()
                }
            Link("Browse mflux-community models", destination: URL(string: "https://huggingface.co/mflux-community")!)
                .font(.caption)
            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isAdding ? "Adding…" : "Add") { add() }
                    .disabled(isAdding || trimmedLink.isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func add() {
        guard !isAdding, !trimmedLink.isEmpty else { return }
        isAdding = true
        errorText = nil
        Task {
            do {
                try await model.addCustomLocalModel(link: trimmedLink)
                isAdding = false
                dismiss()
            } catch {
                isAdding = false
                errorText = error.localizedDescription
            }
        }
    }
}
