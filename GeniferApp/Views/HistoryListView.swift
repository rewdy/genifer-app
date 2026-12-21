import SwiftUI
import AppKit
import GeniferCore

struct HistoryListView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                TextField("Search history...", text: $model.historySearchText)
                    .textFieldStyle(.plain)
                if !model.historySearchText.isEmpty {
                    Button {
                        model.historySearchText = ""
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
            .padding(.top, 10)
            .padding(.bottom, 8)

            Divider()

            if model.filteredHistory.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(model.historyEntries.isEmpty ? "No generations yet" : "No matching history")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(model.filteredHistory) { entry in
                            HistoryRowView(
                                entry: entry,
                                modelDisplayName: model.modelName(for: entry.modelID),
                                onReuse: { model.reuseHistory(entry) }
                            )
                        }
                    }
                    .padding(10)
                }
            }
        }
    }
}

private struct HistoryRowView: View {
    let entry: HistoryEntry
    let modelDisplayName: String
    let onReuse: () -> Void
    @State private var thumbnail: NSImage?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: .controlBackgroundColor))
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.prompt)
                    .font(.caption)
                    .lineLimit(2)
                    .foregroundStyle(.primary)

                Text(entry.modelSource == .local ? "Local · \(modelDisplayName)" : modelDisplayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack {
                    Text(entry.createdAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button("Reuse", action: onReuse)
                        .font(.caption2)
                        .controlSize(.mini)
                }
            }
        }
        .padding(6)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .task(id: entry.path) {
            thumbnail = await loadThumbnail(path: entry.path)
        }
    }

    private func loadThumbnail(path: String) async -> NSImage? {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return nil }
        return await Task.detached(priority: .utility) {
            guard let img = NSImage(contentsOfFile: path) else { return nil }
            let target = NSSize(width: 96, height: 96)
            let resized = NSImage(size: target)
            resized.lockFocus()
            let srcSize = img.size
            if srcSize.width > 0 && srcSize.height > 0 {
                let scale = max(target.width / srcSize.width, target.height / srcSize.height)
                let drawSize = NSSize(width: srcSize.width * scale, height: srcSize.height * scale)
                let origin = NSPoint(x: (target.width - drawSize.width) / 2, y: (target.height - drawSize.height) / 2)
                img.draw(in: NSRect(origin: origin, size: drawSize))
            }
            resized.unlockFocus()
            return resized
        }.value
    }
}
