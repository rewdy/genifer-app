import SwiftUI
import UniformTypeIdentifiers
import GeniferCore

struct StudioView: View {
    @Bindable var model: AppModel
    @State private var isDropTargeted = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        studio
    }

    @ToolbarContentBuilder
    private var mainToolbarItems: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.newImage()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 17, height: 17)
                        .offset(x: 1.5, y: -0.5)
                }
                .accessibilityLabel("New Image")
                .help("New Image (⌘N)")
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.extraLarge)
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .primaryAction) {
                newImageButton
            }
        }
        utilityToolbarItems
    }

    private var studio: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(model: model, columnVisibility: $columnVisibility)
                .navigationSplitViewColumnWidth(min: 250, ideal: 290, max: 380)
        } detail: {
            VStack(spacing: 0) {
                PreviewCanvasView(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()

                ComposerView(model: model)
            }
            .overlay {
                if isDropTargeted && model.selectedModel?.capabilities.acceptsReferenceImages == true {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8]))
                        .background(Color.accentColor.opacity(0.08))
                        .padding(10)
                        .overlay {
                            Label("Drop reference image", systemImage: "photo.badge.plus")
                                .font(.headline)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(.regularMaterial, in: Capsule())
                        }
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers)
            }
            .toolbar(removing: .sidebarToggle)
            .toolbar { mainToolbarItems }
        }
    }

    private var newImageButton: some View {
        Button {
            model.newImage()
        } label: {
            Label("New Image", systemImage: "square.and.pencil")
        }
        .help("New Image (⌘N)")
    }

    private var utilityToolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                Task { await model.refreshModels(force: true) }
            } label: {
                Label("Refresh Models", systemImage: "arrow.clockwise")
            }
            .help("Refresh available models")
            .disabled(model.isLoadingModels)

            Button {
                model.openOutputFolder()
            } label: {
                Label("Output Folder", systemImage: "folder")
            }
            .help("Open output folder in Finder")

            SettingsLink {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Open Settings (⌘,)")
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL?
                    if let u = item as? URL {
                        url = u
                    } else if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else {
                        url = nil
                    }
                    guard let url else { return }
                    Task { @MainActor in
                        model.attachReferenceURLs([url])
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                handled = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in
                        model.attachReferenceData(data, filename: "dropped-image")
                    }
                }
            }
        }
        return handled
    }
}
