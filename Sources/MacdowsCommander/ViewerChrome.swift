import AppKit
import MacdowsCore

/// What every F3 preview window has in common: the full path of the file under the title, and a Share button.
enum ViewerChrome {
    /// Set by tests, which must not open the system's share menu.
    nonisolated(unsafe) static var presentShare: (([URL]) -> Void)?

    /// Puts the file's path under the title. A file on this Mac also gets the proxy icon, so ⌘-click on the title shows the folders.
    static func setPath(_ item: ViewerItem, on window: NSWindow?) {
        window?.subtitle = item.displayPath.isEmpty ? item.name : item.displayPath
        if let folder = item.localFolder {
            window?.representedURL = URL(fileURLWithPath: PathUtil.join(folder, item.name))
        } else {
            window?.representedURL = nil
        }
    }

    /// A Share button at the right end of the title bar.
    static func installShare(on window: NSWindow?, target: AnyObject, action: Selector) {
        guard let window else { return }
        let button = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: L10n.t("share.title")) ?? NSImage(), target: target, action: action)
        button.bezelStyle = .texturedRounded
        button.toolTip = L10n.t("share.title")
        button.refusesFirstResponder = true
        button.frame = NSRect(x: 0, y: 0, width: 36, height: 24)
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 46, height: 28))
        button.frame.origin = NSPoint(x: 4, y: 2)
        holder.addSubview(button)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = holder
        accessory.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(accessory)
    }

    /// Opens the Mac's share menu for the files, under the button that was pressed.
    static func present(_ urls: [URL], from view: NSView) {
        guard !urls.isEmpty else { return }
        if let presentShare { return presentShare(urls) }
        NSSharingServicePicker(items: urls).show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    /// A picture that was edited and not saved: what is on screen is shared, as a PNG, not the older file.
    static func temporaryPNG(_ image: CGImage, named name: String) -> URL? {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mc-share-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent((name as NSString).deletingPathExtension + ".png")
        return (try? data.write(to: url)) != nil ? url : nil
    }
}
