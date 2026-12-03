import XCTest
import WebKit
@testable import MacdowsCommander
@testable import MacdowsCore

@MainActor
final class ChatTranscriptTests: XCTestCase {
    func testHTMLInAnAnswerIsShownNotRun() {
        let html = Markdown.safeHTML("<div onclick=x>a</div>\n\nb <img src=http://evil/?q=1> ![p](http://evil/p.png) [ok](https://example.com)")
        XCTAssertFalse(html.contains("<div"), html)
        XCTAssertFalse(html.contains("<img"), html)
        XCTAssertTrue(html.contains("&lt;div"), html)
        XCTAssertTrue(html.contains("title=\"https://example.com\""), html)
        XCTAssertTrue(Markdown.html("<div>a</div>").contains("<div>"), "the F3 viewer still shows HTML")
    }

    func testCodeBlocksAreCopiedAsWritten() {
        let view = ChatTranscriptView()
        let id = view.add(.assistant, "x\n\n```php\nif ($a < 1) { echo \"&\"; }\n```\n\n```\ntwo\n```")
        let board = NSPasteboard(name: NSPasteboard.Name("chat-test"))
        view.copy("\(id)/0", to: board)
        XCTAssertEqual(board.string(forType: .string), "if ($a < 1) { echo \"&\"; }")
        view.copy("\(id)/1", to: board)
        XCTAssertEqual(board.string(forType: .string), "two")
        XCTAssertTrue(ChatTranscriptView.html(for: view.items[0]).contains("mc-copy:\(id)/1"))
        board.releaseGlobally()
    }

    func testMessagesReachThePage() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = ChatTranscriptView(frame: NSRect(x: 0, y: 0, width: 520, height: 760))
        window.contentView = view
        view.add(.user, "PHP'de dizi nasıl sıralanır? <b>", detail: "index.php")
        let answer = view.add(.assistant, "", detail: "openai/gpt-oss-120b", writing: true)
        try await Task.sleep(nanoseconds: 800_000_000)
        view.update(answer, text: "## Sıralama\n\nBir diziyi **`sort()`** ile sıralarsınız:\n\n```php\n$a = [3, 1, 2];\nsort($a);\n```\n\n- Anahtarlar korunmaz\n- Tersten için `rsort()`\n\n| İşlev | Sıra |\n|---|---|\n| asort | değere göre |\n| ksort | anahtara göre |", writing: false)
        view.add(.notice, "eski-model kullanılamıyor; yeni-model modeline geçildi.")
        view.add(.error, "The limit is used up (429)\nTry another model.")
        try await Task.sleep(nanoseconds: 800_000_000)
        let text = try await view.web.evaluateJavaScript("document.body.innerText") as? String ?? ""
        XCTAssertTrue(text.contains("Sıralama"), text)
        XCTAssertTrue(text.contains("<b>"), "what was typed is shown as typed")
        XCTAssertFalse(text.contains("##"), text)
        if let folder = ProcessInfo.processInfo.environment["MC_SHOT_DIR"] {
            let image = try await view.web.takeSnapshot(configuration: nil)
            let data = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
            try data.write(to: URL(fileURLWithPath: folder + "/chat.png"))
        }
        window.close()
    }
}
