import XCTest

/// 判斷輸入法是否會組字：組字型輸入法不能收到已經算好的字元（見 InputInjector.key）
final class InputSourceRoutingTests: XCTestCase {
    func testComposingIMEsAreDetected() {
        XCTAssertTrue(InputSourceManager.isComposingIME("com.apple.inputmethod.TCIM.Zhuyin"))
        XCTAssertTrue(InputSourceManager.isComposingIME("com.apple.inputmethod.SCIM.Shuangpin"))
    }

    func testPlainLayoutsAreNotComposing() {
        XCTAssertFalse(InputSourceManager.isComposingIME("com.apple.keylayout.ABC"))
        XCTAssertFalse(InputSourceManager.isComposingIME("com.apple.keylayout.US"))
        XCTAssertFalse(InputSourceManager.isComposingIME(nil))
    }
}
