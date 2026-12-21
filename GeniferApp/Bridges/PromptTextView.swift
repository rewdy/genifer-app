import SwiftUI
import AppKit

/// Minimal `NSTextView` bridge supporting:
/// - `Return` inserts a newline; `Cmd+Return` submits generation.
/// - `Cmd+V` pastes image data as a reference when supported, otherwise normal text paste.
/// - Edge `Up`/`Down` recalls history prompts without breaking multi-line cursor movement.
struct PromptTextView: NSViewRepresentable {
    @Binding var text: String
    var acceptsImagePaste: Bool
    var onSubmit: () -> Void
    var onPasteImage: (Data) -> Void
    var onRecallOlder: () -> Bool
    var onRecallNewer: () -> Bool
    var onDirectEdit: () -> Void
    var focusToken: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let textView = GeniferNSTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.font = NSFont.systemFont(ofSize: 13.5)
        textView.textColor = NSColor.labelColor
        textView.backgroundColor = .clear
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        textView.coordinator = context.coordinator
        textView.string = text

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? GeniferNSTextView else { return }

        if textView.string != text {
            context.coordinator.isProgrammaticUpdate = true
            textView.string = text
            let end = (text as NSString).length
            textView.setSelectedRange(NSRange(location: end, length: 0))
            context.coordinator.isProgrammaticUpdate = false
        }

        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PromptTextView
        var isProgrammaticUpdate = false
        var lastFocusToken: Int = 0

        init(_ parent: PromptTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate,
                  let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            parent.onDirectEdit()
        }

        func handlePaste(_ textView: NSTextView) -> Bool {
            guard parent.acceptsImagePaste else { return false }
            let pb = NSPasteboard.general
            let imageTypes: [NSPasteboard.PasteboardType] = [
                .png,
                NSPasteboard.PasteboardType("public.jpeg"),
                NSPasteboard.PasteboardType("org.webmproject.webp"),
                NSPasteboard.PasteboardType("com.compuserve.gif"),
                .tiff
            ]
            for type in imageTypes {
                if let data = pb.data(forType: type) {
                    if type == .tiff,
                       let rep = NSBitmapImageRep(data: data),
                       let png = rep.representation(using: .png, properties: [:]) {
                        parent.onPasteImage(png)
                    } else {
                        parent.onPasteImage(data)
                    }
                    return true
                }
            }
            if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
                for url in urls {
                    let ext = url.pathExtension.lowercased()
                    if ["png", "jpg", "jpeg", "gif", "webp"].contains(ext),
                       let data = try? Data(contentsOf: url) {
                        parent.onPasteImage(data)
                        return true
                    }
                }
            }
            return false
        }

        func isOnFirstLine(_ textView: NSTextView) -> Bool {
            let loc = textView.selectedRange().location
            let prefix = (textView.string as NSString).substring(to: min(loc, (textView.string as NSString).length))
            return !prefix.contains("\n")
        }

        func isOnLastLine(_ textView: NSTextView) -> Bool {
            let str = textView.string as NSString
            let endLoc = min(textView.selectedRange().location + textView.selectedRange().length, str.length)
            let suffix = str.substring(from: endLoc)
            return !suffix.contains("\n")
        }
    }
}

final class GeniferNSTextView: NSTextView {
    weak var coordinator: PromptTextView.Coordinator?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command && (event.keyCode == 36 || event.keyCode == 76) {
            coordinator?.parent.onSubmit()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func paste(_ sender: Any?) {
        if coordinator?.handlePaste(self) == true {
            return
        }
        super.paste(sender)
    }

    override func moveUp(_ sender: Any?) {
        if let coordinator, coordinator.isOnFirstLine(self), coordinator.parent.onRecallOlder() {
            return
        }
        super.moveUp(sender)
    }

    override func moveDown(_ sender: Any?) {
        if let coordinator, coordinator.isOnLastLine(self), coordinator.parent.onRecallNewer() {
            return
        }
        super.moveDown(sender)
    }
}
