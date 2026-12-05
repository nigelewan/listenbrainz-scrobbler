import AppKit

/// Menu bar glyphs drawn as template images, so the system tints them for light and dark menu bars.
enum MenuIcon {
    private static let canvas = NSSize(width: 18, height: 18)

    static func image(for state: IconState) -> NSImage {
        let name = state == .alert ? "music.note.list" : "music.note"
        let base = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        let black = NSImage.SymbolConfiguration(paletteColors: [.black])
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: "ListenBrainz Scrobbler")?
            .withSymbolConfiguration(base.applying(black))

        let image = NSImage(size: canvas, flipped: false) { bounds in
            if let symbol {
                let size = symbol.size
                let target = NSRect(
                    x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                    width: size.width, height: size.height)
                // Template images keep their alpha, so 60% renders as a dimmer note.
                symbol.draw(
                    in: target, from: .zero, operation: .sourceOver,
                    fraction: state == .unrecognized ? 0.6 : 1.0)
            }
            if state == .paused { drawSlash(in: bounds) }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "ListenBrainz Scrobbler"
        return image
    }

    /// A top-left to bottom-right slash with a clear gap around it, like the muted speaker glyph.
    private static func drawSlash(in bounds: NSRect) {
        let slash = NSBezierPath()
        slash.move(to: NSPoint(x: 2.5, y: bounds.height - 2.5))
        slash.line(to: NSPoint(x: bounds.width - 2.5, y: 2.5))
        slash.lineCapStyle = .round

        NSGraphicsContext.current?.compositingOperation = .clear
        slash.lineWidth = 4
        NSColor.black.setStroke()
        slash.stroke()

        NSGraphicsContext.current?.compositingOperation = .sourceOver
        slash.lineWidth = 1.6
        slash.stroke()
    }
}
