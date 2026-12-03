import AppKit
import PDFKit
import WebKit
import XCTest
import MacdowsCore
@testable import MacdowsCommander

/// Records the short help clips from the real window, drawn off screen with a sample folder,
/// so no one's own files show. Runs only with MC_VIDEO_DIR set: scripts/make-help-videos.sh.
@MainActor
final class HelpVideoTests: XCTestCase {
    private var out: URL!
    private var demo: URL!
    private var language = "en"
    private var controller: MainWindowController!

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["MC_VIDEO_DIR"] else { throw XCTSkip("Set MC_VIDEO_DIR to record the help clips") }
        language = ProcessInfo.processInfo.environment["MC_VIDEO_LANG"] ?? "en"
        out = URL(fileURLWithPath: dir).appendingPathComponent(language)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        L10n.resourceRoot = sources.appendingPathComponent("Resources")
        L10n.language = language
        _ = NSApplication.shared
        AppVersion.override = (try? String(contentsOf: sources.appendingPathComponent("scripts/build-app.sh"), encoding: .utf8))?
            .components(separatedBy: "\n").first { $0.hasPrefix("VERSION=") }?.dropFirst(8).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        Theme.choice = .defaultDark
        for key in ["favorites.v1", "mark.lastMask", "rename.search", "rename.replace", "rename.regex"] { UserDefaults.standard.removeObject(forKey: key) }
        demo = try SampleFolder.make(language: language)
    }

    override func tearDown() async throws {
        controller?.window?.close()
        controller = nil
    }

    // MARK: Helpers

    private func t(_ en: String, _ tr: String) -> String { language == "tr" ? tr : en }

    private func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    private func until(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            await wait(0.05)
        }
        XCTFail("Timed out: \(what)")
    }

    private func openMain(left: String, right: String) async {
        controller = MainWindowController()
        controller.window?.setContentSize(NSSize(width: 1180, height: 700))
        for (panel, path) in [(controller.left, left), (controller.right, right)] {
            var loaded = false
            panel.load(path: demo.appendingPathComponent(left == path ? left : right).path, select: nil) { _ in loaded = true }
            await until("panel") { loaded }
        }
        controller.window?.makeFirstResponder(controller.left.table)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    private func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], in panel: PanelController? = nil, characters: String = "") {
        let target = panel ?? controller.active
        // The arrows are the table's own keys.
        if code == 125 || code == 126 {
            target.moveCursor(to: target.table.selectedRow + (code == 125 ? 1 : -1))
            return
        }
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: controller.window!.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        _ = target.table.onKey?(event)
    }

    private func cursor(to name: String, in panel: PanelController? = nil) { (panel ?? controller.active).select(name: name) }

    // MARK: Clips

    private var art: String { "zombieart" }
    private var backup: String { t("zombieart-backup", "zombieart-yedek") }

    func testClip1Panels() async throws {
        await openMain(left: art, right: backup)
        let clip = ClipRecorder(window: controller.window!, name: "panels", language: language)
        await clip.hold(1.2, nil)
        for _ in 0..<3 { press(125); await clip.hold(0.35, ("↓", t("Move the cursor", "İmleci taşı"))) }
        for _ in 0..<3 { press(114); await clip.hold(0.5, ("Ins", t("Mark files", "Dosyaları işaretle"))) }
        await clip.hold(1, ("Ins", t("Marked files turn color, the total shows below", "İşaretliler renklenir, toplam altta yazar")))
        press(48); await clip.hold(1.2, ("Tab", t("Switch to the other panel", "Diğer panele geç")))
        press(48)
        controller.left.clearMarks()
        press(12, .control); await wait(0.8); await clip.hold(2.2, ("Ctrl+Q", t("Size and info in the other panel", "Boyut ve bilgi diğer panelde")))
        press(12, .control)
        cursor(to: "A1.jpeg")
        press(99, .option)
        await wait(0.4)
        await clip.hold(1.8, ("⌥F3", t("Preview in the other panel", "Diğer panelde önizleme")))
        for _ in 0..<4 {
            press(125); await wait(0.25)
            await clip.hold(0.9, ("↓", t("Changes as you move", "Gezdikçe değişir")))
        }
        press(99, .option)
        await clip.hold(0.6, nil)
        try clip.finish()
    }

    func testClip2Marking() async throws {
        await openMain(left: art, right: backup)
        let panel = controller.left
        let clip = ClipRecorder(window: controller.window!, name: "marking", language: language)
        await clip.hold(1, nil)
        await clip.hold(1.2, ("Num +", t("Mark by mask: *.mp4", "Kalıpla işaretle: *.mp4")))
        panel.mark(matching: "*.mp4", folders: false, on: true)
        await clip.hold(1.8, ("Num +", t("Every video is marked", "Bütün videolar işaretlendi")))
        press(67); await clip.hold(1.8, ("Num *", t("Invert the marks", "İşaretleri ters çevir")))
        panel.mark(matching: "*", folders: true, on: false)
        await clip.hold(1.2, ("Num -", t("Unmark by mask", "Kalıpla işaret kaldır")))
        if let gif = panel.rows.first(where: { $0.name.hasSuffix(".gif") }) { cursor(to: gif.name) }
        press(69, .option); await clip.hold(1.8, ("⌥ Num +", t("Same extension as the cursor: .gif", "İmleçtekiyle aynı uzantı: .gif")))
        await clip.hold(1.6, ("Ctrl+C", t("Copy the names; Ctrl+Shift+C with paths", "Adları kopyala; Ctrl+Shift+C yoluyla")))
        try clip.finish()
    }

    func testClip3Tabs() async throws {
        await openMain(left: art, right: backup)
        let panel = controller.left
        let clip = ClipRecorder(window: controller.window!, name: "tabs", language: language)
        await clip.hold(1, nil)
        panel.newTab(); await clip.hold(1.4, ("Ctrl+T", t("New tab on the same folder", "Aynı klasörde yeni sekme")))
        press(51); await until("up") { !panel.path.hasSuffix(self.art) }
        cursor(to: backup); press(36); await until("backup") { panel.path.hasSuffix(self.backup) }
        await clip.hold(1.4, ("Enter", t("The tab follows the folder", "Sekme klasörü takip eder")))
        panel.newTab()
        press(51); await until("root") { !panel.path.hasSuffix(self.backup) }
        await clip.hold(1.4, ("Ctrl+T", t("A third tab", "Üçüncü sekme")))
        for _ in 0..<3 {
            press(48, .control); await wait(0.25)
            await clip.hold(1.0, ("Ctrl+Tab", t("Next tab", "Sonraki sekme")))
        }
        panel.closeTab(); await wait(0.25)
        await clip.hold(1.4, ("Ctrl+W", t("Close the tab", "Sekmeyi kapat")))
        try clip.finish()
    }

    func testClip4MultiRename() async throws {
        let folder = demo.appendingPathComponent(art)
        let entries = try LocalSource().list(folder.path).filter { $0.name.hasPrefix("Gemini_Generated") }.sorted { $0.name < $1.name }
        let sheet = MultiRenameSheet(entries: entries, folder: folder.path, others: [])
        sheet.sheetWindow.setContentSize(NSSize(width: 860, height: 470))
        let clip = ClipRecorder(window: sheet.sheetWindow, name: "multi-rename", language: language)
        await clip.hold(1.2, ("Ctrl+M", t("Rename the marked files at once", "İşaretli dosyaların adını toplu değiştir")))
        let mask = t("zombie_[C]", "zombi_[C]")
        sheet.nameMask.stringValue = ""
        for character in mask {
            sheet.nameMask.stringValue += String(character)
            sheet.refresh()
            await clip.hold(0.13, ("[N] [C]", t("Type a mask: the list updates", "Kalıp yazın: liste anında değişir")))
        }
        await clip.hold(1, nil)
        sheet.counterDigits.selectItem(at: 2); sheet.refresh()
        await clip.hold(1.4, ("[C]", t("Counter with 3 digits", "3 basamaklı sayaç")))
        sheet.nameMask.stringValue = mask + "_[Y]-[M]-[D]"; sheet.refresh()
        await clip.hold(1.6, ("[Y]-[M]-[D]", t("Add the file's date", "Dosyanın tarihini ekle")))
        sheet.extensionMask.stringValue = "jpg"; sheet.refresh()
        await clip.hold(1.6, ("[E]", t("A new extension: .jpeg becomes .jpg", "Yeni uzantı: .jpeg → .jpg")))
        sheet.caseMode.selectItem(at: 2); sheet.refresh()
        await clip.hold(1.8, (t("Letters", "Harfler"), t("UPPERCASE, lowercase, Every Word", "BÜYÜK, küçük, Her Kelime")))
        try clip.finish()
    }

    func testClip5Sync() async throws {
        await openMain(left: art, right: backup)
        let sync = SyncWindowController(left: controller.left, right: controller.right)
        sync.window?.setContentSize(NSSize(width: 1000, height: 560))
        sync.window?.contentView?.layoutSubtreeIfNeeded()
        let clip = ClipRecorder(window: sync.window!, name: "sync", language: language)
        await clip.hold(1.2, ("Ctrl+Shift+S", t("Synchronize the two panels' folders", "İki paneldeki klasörleri eşitle")))
        sync.perform(NSSelectorFromString("compare"))
        await until("compared") { !sync.items.isEmpty }
        await wait(0.2)
        await clip.hold(2.4, (t("Compare", "Karşılaştır"), t("→ missing or older on the right", "→ sağda eksik veya eski olanlar")))
        await clip.hold(2.2, ("←", t("← goes to the left", "← sola gider")))
        await clip.hold(2, (t("Synchronize", "Eşitle"), t("Copies the arrows; nothing is deleted", "Okları kopyalar; hiçbir şey silinmez")))
        try clip.finish()
        sync.close()
    }

    func testClip6AIChat() async throws {
        await openMain(left: art, right: backup)
        cursor(to: "ISIMLER.txt")
        press(111)
        await wait(0.4)
        let chat = try XCTUnwrap(controller.window?.contentView?.firstSubview(of: AIChatView.self))
        let clip = ClipRecorder(window: controller.window!, name: "ai-chat", language: language)
        await clip.hold(1.2, ("F12", t("AI chat in the other panel", "Diğer panelde yapay zekâ sohbeti")))
        let question = t("Which videos are zombies, which are the heroine?", "Hangi videolar zombi, hangileri kahraman?")
        for character in question {
            chat.input.string += String(character)
            await clip.hold(0.05, ("F12", t("Ask; the file at the cursor can go with it", "Sorun; imleçteki dosya da eklenebilir")))
        }
        chat.input.string = ""
        chat.transcript.clear()
        chat.transcript.add(.user, question, detail: "ISIMLER.txt")
        let answer = chat.transcript.add(.assistant, "", detail: "llama-3.3-70b", writing: true)
        let reply = t("""
        From **ISIMLER.txt**:

        | File | Who | Action |
        |---|---|---|
        | Z1.mp4 | Zombie | Shambles in place |
        | Z2.mp4 | Zombie | Sprints |
        | Z6.mp4 | Zombie | Screams at the camera |
        | K1.mp4 | Heroine | Walks with a pistol |
        | K8.mp4 | Heroine | Crawls on her stomach |
        | K11.mp4 | Heroine | Fires the minigun |

        To list only the videos:

        ```bash
        ls *.mp4
        ```
        """, """
        **ISIMLER.txt** dosyasına göre:

        | Dosya | Kim | Hareket |
        |---|---|---|
        | Z1.mp4 | Zombi | Yerinde sallanıyor |
        | Z2.mp4 | Zombi | Koşuyor |
        | Z6.mp4 | Zombi | Kameraya bağırıyor |
        | K1.mp4 | Kahraman | Tabancayla yürüyor |
        | K8.mp4 | Kahraman | Yüzüstü sürünüyor |
        | K11.mp4 | Kahraman | Minigun ateşliyor |

        Yalnız videoları listelemek için:

        ```bash
        ls *.mp4
        ```
        """)
        var shown = ""
        for word in reply.split(separator: " ", omittingEmptySubsequences: false) {
            shown += (shown.isEmpty ? "" : " ") + word
            chat.transcript.update(answer, text: shown, writing: true)
            await wait(0.09)
            await clip.hold(0.07, ("Enter", t("The answer is formatted as it arrives", "Cevap gelirken biçimlenir")))
        }
        chat.transcript.update(answer, text: reply, writing: false)
        await wait(0.3)
        await clip.hold(2.5, (t("Copy", "Kopyala"), t("Copy the answer or one code block", "Cevabı veya tek bir kod bloğunu kopyala")))
        try clip.finish()
    }

    func testClip7PDF() async throws {
        let name = t("game-design.pdf", "oyun-tasarimi.pdf")
        let file = demo.appendingPathComponent("\(art)/\(name)")
        let viewer = ImageViewerController(items: [ViewerItem(name: name, size: 1, fetch: { $0(file) })], start: 0)
        await wait(0.6)
        // The viewer fits itself to the page once it opens, so the size is set after that.
        viewer.window?.setContentSize(NSSize(width: 1000, height: 680))
        await wait(0.3)
        let reader = try XCTUnwrap(viewer.window?.contentView?.firstSubview(of: PDFView.self))
        let clip = ClipRecorder(window: viewer.window!, name: "pdf", language: language)
        await clip.hold(1.4, ("F3", t("PDFs open with real text", "PDF gerçek metniyle açılır")))
        if let page = reader.document?.page(at: 0), let text = page.string {
            let length = (text as NSString).length
            for end in stride(from: 4, through: min(length, 140), by: 6) {
                reader.setCurrentSelection(page.selection(for: NSRange(location: 0, length: end)), animate: false)
                await clip.hold(0.06, (t("Drag", "Sürükle"), t("Select text", "Metni seç")))
            }
        }
        await clip.hold(1.8, ("⌘C", t("Copy it", "Kopyala")))
        try clip.finish()
        viewer.window?.close()
    }

    func testClip8Split() async throws {
        await openMain(left: art, right: backup)
        let clip = ClipRecorder(window: controller.window!, name: "split", language: language)
        let big = "Woman_firing_rotary_minigun_8610fac6.gif"
        cursor(to: big)
        await clip.hold(1.6, (t("File > Split", "Dosya > Böl"), t("Split a big file into parts", "Büyük dosyayı parçalara böl")))
        _ = try FileSplitter.split(demo.appendingPathComponent("\(art)/\(big)"), partSize: 1_457_664, into: demo.appendingPathComponent(backup))
        var loaded = false
        controller.right.load(path: controller.right.path, select: big + ".001") { _ in loaded = true }
        await until("parts") { loaded }
        await clip.hold(2.4, (".001 .002 .crc", t("Numbered parts and a .crc file", "Numaralı parçalar ve bir .crc dosyası")))
        await clip.hold(1.8, (t("File > Join", "Dosya > Birleştir"), t("Join checks the CRC", "Birleştirirken CRC kontrol edilir")))
        try clip.finish()
    }

    func testClip9Viewer() async throws {
        let folder = demo.appendingPathComponent(art)
        let names = ["G2.jpeg", "M1.jpeg", "A3.jpeg", "A7.jpeg", "A1.jpeg"].filter { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
        let items = names.map { name in ViewerItem(name: name, size: 1, fetch: { $0(folder.appendingPathComponent(name)) }) }
        let viewer = ImageViewerController(items: items, start: 0)
        viewer.window?.setContentSize(NSSize(width: 1000, height: 680))
        await wait(0.8)
        let clip = ClipRecorder(window: viewer.window!, name: "viewer", language: language)
        await clip.hold(1.6, ("F3", t("View a picture at its size", "Resmi gerçek boyutunda gör")))
        for _ in 0..<3 {
            viewer.window?.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: viewer.window!.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124)!)
            await wait(0.5)
            await clip.hold(1.1, ("→", t("Next picture", "Sonraki resim")))
        }
        await clip.hold(1.6, (t("Tools", "Araçlar"), t("Crop, resize, rotate, text, Save As", "Kırp, boyutlandır, döndür, yazı, Farklı kaydet")))
        try clip.finish()
        viewer.window?.close()
    }
}

extension NSView {
    func firstSubview<T: NSView>(of type: T.Type) -> T? {
        for view in subviews {
            if let match = view as? T, !match.isHiddenOrHasHiddenAncestor { return match }
            if let match = view.firstSubview(of: type) { return match }
        }
        return nil
    }

    var allSubviews: [NSView] { subviews + subviews.flatMap(\.allSubviews) }
}

/// Draws a window again and again into numbered PNG frames, with a caption of the key that was pressed,
/// then lets ffmpeg make a small MP4 and a poster picture.
@MainActor
final class ClipRecorder {
    static let fps = 15
    let window: NSWindow
    let name: String
    let folder: URL
    let output: URL
    private var count = 0
    private var last: URL?

    init(window: NSWindow, name: String, language: String) {
        self.window = window
        self.name = name
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MC_VIDEO_DIR"]!)
        output = root.appendingPathComponent(language)
        folder = root.appendingPathComponent("frames-\(language)-\(name)")
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Shows the current state for `seconds`, under a caption: (keys, what they do).
    func hold(_ seconds: Double, _ caption: (String, String)?) async {
        let image = await render(caption: caption)
        let first = folder.appendingPathComponent(String(format: "%05d.png", count))
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: first)
        }
        count += 1
        for _ in 1..<max(1, Int((seconds * Double(Self.fps)).rounded())) {
            try? FileManager.default.copyItem(at: first, to: folder.appendingPathComponent(String(format: "%05d.png", count)))
            count += 1
        }
        last = first
    }

    /// The window is really drawn, behind the desktop where no one sees it, and photographed:
    /// buttons and web pages only come out right that way.
    private func render(caption: (String, String)?) async -> NSImage {
        if window.level.rawValue != Self.hiddenLevel {
            window.level = NSWindow.Level(rawValue: Self.hiddenLevel)
            window.orderFrontRegardless()
        }
        window.displayIfNeeded()
        try? await Task.sleep(nanoseconds: 40_000_000)
        guard let shot = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else { return NSImage() }
        let size = window.frame.size
        let framed = NSImage(size: size)
        framed.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: shot, size: size).draw(in: NSRect(origin: .zero, size: size))
        if let caption { Self.drawCaption(caption, in: NSRect(origin: .zero, size: size)) }
        framed.unlockFocus()
        return framed
    }

    static let hiddenLevel = Int(CGWindowLevelForKey(.desktopWindow)) - 1

    private static func drawCaption(_ caption: (String, String), in bounds: NSRect) {
        // The caption grows with the window, so it reads the same in every clip.
        let scale = max(1, bounds.width / 1180)
        let keyFont = NSFont.monospacedSystemFont(ofSize: 17 * scale, weight: .bold)
        let textFont = NSFont.systemFont(ofSize: 17 * scale, weight: .medium)
        let key = NSAttributedString(string: caption.0, attributes: [.font: keyFont, .foregroundColor: NSColor.black])
        let text = NSAttributedString(string: caption.1, attributes: [.font: textFont, .foregroundColor: NSColor.white])
        let keySize = key.size(), textSize = text.size()
        let height: CGFloat = 40 * scale
        let width = keySize.width + 20 * scale + 14 * scale + textSize.width + 28 * scale
        let box = NSRect(x: (bounds.width - width) / 2, y: 58 * scale, width: width, height: height)
        NSColor(white: 0.05, alpha: 0.88).setFill()
        NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).fill()
        let keyBox = NSRect(x: box.minX + 8 * scale, y: box.minY + 7 * scale, width: keySize.width + 20 * scale, height: height - 14 * scale)
        NSColor(calibratedRed: 1, green: 0.78, blue: 0.25, alpha: 1).setFill()
        NSBezierPath(roundedRect: keyBox, xRadius: 6, yRadius: 6).fill()
        key.draw(at: NSPoint(x: keyBox.minX + 10 * scale, y: keyBox.midY - keySize.height / 2))
        text.draw(at: NSPoint(x: keyBox.maxX + 14 * scale, y: box.midY - textSize.height / 2))
    }

    func finish() throws {
        guard let last else { return }
        let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first { FileManager.default.isExecutableFile(atPath: $0) } ?? "ffmpeg"
        let movie = output.appendingPathComponent("\(name).mp4")
        try? FileManager.default.removeItem(at: movie)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = ["-loglevel", "error", "-y", "-framerate", String(Self.fps), "-i", folder.appendingPathComponent("%05d.png").path,
                             "-vf", "scale='trunc(min(1280,iw)/2)*2':-2:flags=lanczos,format=yuv420p", "-c:v", "libx264", "-preset", "slow", "-crf", "27", "-tune", "stillimage", "-movflags", "+faststart", movie.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "ffmpeg failed for \(name)")
        // The poster is the last frame, the finished state.
        let poster = output.appendingPathComponent("\(name).jpg")
        if let image = NSImage(contentsOf: last), let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            let small = NSImage(size: NSSize(width: 1280, height: 1280 * image.size.height / max(1, image.size.width)))
            small.lockFocus()
            rep.draw(in: NSRect(origin: .zero, size: small.size))
            small.unlockFocus()
            if let data = small.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) {
                try data.write(to: poster)
            }
        }
        if process.terminationStatus == 0 { try? FileManager.default.removeItem(at: folder) }
    }
}

/// The clips use a copy of a real game art folder (oyun/zombieart), cloned so the original is never touched,
/// with a backup copy beside it that is a little behind.
enum SampleFolder {
    static let original = URL(fileURLWithPath: "/Applications/MAMP/htdocs/oyun/zombieart")

    static func make(language: String) throws -> URL {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: "/tmp/Macdows Demo")
        try? fm.removeItem(at: root)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let tr = language == "tr"
        let art = root.appendingPathComponent("zombieart")
        try fm.copyItem(at: original, to: art)
        let backup = root.appendingPathComponent(tr ? "zombieart-yedek" : "zombieart-backup")
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
        let names = try fm.contentsOfDirectory(atPath: art.path).filter { !$0.hasPrefix(".") }.sorted()
        // The backup has most of the files, some of them older, and one the original no longer has.
        for (index, name) in names.enumerated() where index % 3 != 0 {
            let copy = backup.appendingPathComponent(name)
            try fm.copyItem(at: art.appendingPathComponent(name), to: copy)
            let date = (try fm.attributesOfItem(atPath: art.appendingPathComponent(name).path)[.modificationDate] as? Date) ?? Date()
            try fm.setAttributes([.modificationDate: index % 5 == 0 ? date.addingTimeInterval(-5 * 86_400) : date], ofItemAtPath: copy.path)
        }
        try (tr ? "Eski zombi çizimleri\n" : "Old zombie sketches\n").write(to: backup.appendingPathComponent(tr ? "eski-notlar.txt" : "old-notes.txt"), atomically: true, encoding: .utf8)
        try pdf(art.appendingPathComponent(tr ? "oyun-tasarimi.pdf" : "game-design.pdf"), tr: tr)
        return root
    }

    private static func pdf(_ url: URL, tr: Bool) throws {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { throw MCError("pdf") }
        context.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let title = NSAttributedString(string: tr ? "Zombie Art — Oyun Tasarımı" : "Zombie Art — Game Design", attributes: [.font: NSFont.boldSystemFont(ofSize: 26)])
        title.draw(at: NSPoint(x: 60, y: 760))
        let body = tr
            ? "Kahraman şehrin yıkıntılarında zombilere karşı hayatta kalmaya çalışır. Her bölümde yeni bir silah açılır: tabanca, tüfek, bıçak ve sonunda minigun. Zombiler yavaş yürür, koşar ya da saklandığı yerden saldırır. Animasyonlar K ile başlayan videolarda, zombi hareketleri Z ile başlayanlardadır."
            : "The heroine tries to survive against zombies in the ruins of the city. Each level unlocks a new weapon: pistol, rifle, knife and at last the minigun. Zombies shamble, sprint or attack from hiding. The heroine's moves are in the videos starting with K, the zombies' in those starting with Z."
        NSAttributedString(string: body, attributes: [.font: NSFont.systemFont(ofSize: 15)]).draw(in: NSRect(x: 60, y: 520, width: 475, height: 220))
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
        context.closePDF()
    }
}
