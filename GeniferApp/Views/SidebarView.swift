import SwiftUI
import GeniferCore

struct SidebarView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Sidebar", selection: $model.sidebarTab) {
                ForEach(SidebarTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            switch model.sidebarTab {
            case .models:
                modelsPane
            case .history:
                HistoryListView(model: model)
            }
        }
    }

    private var modelsPane: some View {
        VStack(spacing: 0) {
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

            if !model.hasAPIKey && model.models.isEmpty {
                emptyState(
                    icon: "key",
                    title: "Add an API Key",
                    message: "Connect your OpenRouter API key in Settings to browse cloud image models.",
                    showRetry: false
                )
            } else if model.isLoadingModels && model.models.isEmpty {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Loading models...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = model.discoveryError, model.models.isEmpty {
                emptyState(
                    icon: err.kind == .auth ? "lock.slash" : "wifi.exclamationmark",
                    title: err.kind == .auth ? "Authentication Failed" : "Could Not Load Models",
                    message: err.errorDescription ?? "Check your connection and try again.",
                    showRetry: true
                )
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
                    ForEach(model.visibleModels) { item in
                        ModelRowView(
                            modelInfo: item,
                            isFavorite: model.appState.favoriteSet.contains(item.id),
                            price: model.prices[item.id] ?? .unknown,
                            isPricingLoading: model.pricingLoadingIDs.contains(item.id),
                            onToggleFavorite: { model.toggleFavorite(item.id) }
                        )
                        .tag(item.id)
                    }
                }
                .listStyle(.sidebar)
            }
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
                    Text("Open Settings")
                }
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    if modelInfo.source == .local {
                        Text(localStatusLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if let badge = price.badgeText {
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

    private var localStatusLabel: String {
        switch modelInfo.availability {
        case .ready: return "local"
        case .notDownloaded(let bytes):
            if let bytes {
                return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            }
            return "download"
        case .downloading(let progress):
            return "\(Int(progress * 100))%"
        case .unavailable:
            return "unavailable"
        }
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
