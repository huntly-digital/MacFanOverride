import AppKit
import CoolingCore

extension StatusIcon {
    @MainActor var image: NSImage? {
        switch self {
        case .color: return Self.colorImage
        case .mono, .spin: return Self.templateImage
        case .none: return nil
        }
    }

    @MainActor static let templateImage: NSImage? = {
        let file = Bundle.main.url(forResource: "RotorTemplate", withExtension: "png")
        let image = file.flatMap { NSImage(contentsOf: $0) }
            ?? NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: nil)
        image?.size = NSSize(width: 18, height: 18)
        image?.isTemplate = true
        return image
    }()

    @MainActor private static let colorImage: NSImage? = {
        guard let file = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
              let source = NSImage(contentsOf: file) else { return templateImage }
        // Keep only a menu-sized bitmap; the app icon contains large Dock representations.
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size)
        image.lockFocus()
        source.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1)
        image.unlockFocus()
        image.isTemplate = false
        return image
    }()
}
