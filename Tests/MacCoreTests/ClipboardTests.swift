import XCTest
import AppKit

final class ClipboardTests: XCTestCase {
    private var board: NSPasteboard!
    private var monitor: ClipboardMonitor!
    private var received: [String] = []

    override func setUp() {
        board = NSPasteboard(name: .init("ipadremote-test-\(UUID().uuidString)"))   // 不碰使用者的剪貼簿
        board.clearContents()
        received = []
    }

    override func tearDown() {
        monitor?.stop()
        board.releaseGlobally()
    }

    private func startMonitor() {
        monitor = ClipboardMonitor(pasteboard: board)
        monitor.onText = { [unowned self] in self.received.append($0) }
        monitor.start(interval: 0.05)
    }

    private func copy(_ text: String, marking type: NSPasteboard.PasteboardType? = nil) {
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if let type { item.setData(Data(), forType: type) }
        board.writeObjects([item])
    }

    private func settle(_ seconds: TimeInterval = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func testOnlyNewCopiesAreReported() {
        copy("連線前就有的")
        startMonitor()
        settle()
        XCTAssertEqual(received, [])
        copy("新拷貝的")
        settle()
        XCTAssertEqual(received, ["新拷貝的"])
    }

    func testSecretsAreNeverReported() {
        startMonitor()
        for type in ClipboardMonitor.skippedTypes {
            copy("password", marking: type)
            settle(0.15)
        }
        XCTAssertEqual(received, [])
    }

    func testTextFromIPadIsNotEchoedBack() {
        startMonitor()
        monitor.apply("iPad 的文字")
        settle()
        XCTAssertEqual(board.string(forType: .string), "iPad 的文字")
        XCTAssertEqual(received, [])
    }

    func testRestoringClipboardAfterPasteIsNotReported() {
        copy("使用者原本的內容")
        let injector = InputInjector()
        injector.post = { _ in }
        injector.pasteboard = board
        injector.pasteRestoreDelay = 0.1
        startMonitor()
        monitor.isOwnChange = { $0 == injector.ownPasteboardChange }
        injector.paste("貼上的文字")
        settle(0.5)
        XCTAssertEqual(board.string(forType: .string), "使用者原本的內容")
        XCTAssertEqual(received, [], "還原剪貼簿不是新的拷貝")
    }

    func testStoppedMonitorReportsNothing() {
        startMonitor()
        monitor.stop()
        copy("停止後拷貝")
        settle()
        XCTAssertEqual(received, [])
    }
}
