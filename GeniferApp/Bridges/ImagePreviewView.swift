import SwiftUI
import AppKit

/// Displays PNG/JPEG/WebP/GIF/SVG image data natively via `NSImageView`
/// with proportional scaling and animated GIF playback enabled.
struct ImagePreviewView: NSViewRepresentable {
    let data: Data

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        view.animates = true
        view.canDrawSubviewsIntoLayer = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateNSView(_ nsView: NSImageView, context: Context) {
        if context.coordinator.lastData != data {
            context.coordinator.lastData = data
            nsView.image = NSImage(data: data)
            nsView.animates = true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastData: Data?
    }
}

/// Subtle checkerboard rendered behind transparent images.
struct CheckerboardBackground: View {
    var tileSize: CGFloat = 12

    var body: some View {
        Canvas { context, size in
            let light = Color(white: 0.94, opacity: 1.0)
            let dark = Color(white: 0.84, opacity: 1.0)
            let rows = Int(ceil(size.height / tileSize))
            let cols = Int(ceil(size.width / tileSize))
            for r in 0..<rows {
                for c in 0..<cols {
                    let rect = CGRect(
                        x: CGFloat(c) * tileSize,
                        y: CGFloat(r) * tileSize,
                        width: tileSize,
                        height: tileSize
                    )
                    context.fill(Path(rect), with: .color((r + c).isMultiple(of: 2) ? light : dark))
                }
            }
        }
    }
}
