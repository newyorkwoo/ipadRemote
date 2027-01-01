import XCTest
@testable import iPadRemote

final class ZoomTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)

    func testContentUnderFingersStaysPut() {
        var zoom = ZoomState()
        let anchor = CGPoint(x: 300, y: 200)
        zoom.zoom(by: 2, at: anchor, in: bounds)
        let frame = zoom.frame(in: bounds)
        XCTAssertEqual((anchor.x - frame.minX) / frame.width, 0.3, accuracy: 0.0001)
        XCTAssertEqual((anchor.y - frame.minY) / frame.height, 0.25, accuracy: 0.0001)
    }

    func testScaleIsLimitedAndZoomingOutRestoresFullScreen() {
        var zoom = ZoomState()
        zoom.zoom(by: 100, at: CGPoint(x: 900, y: 700), in: bounds)
        XCTAssertEqual(zoom.scale, ZoomState.maxScale)
        zoom.zoom(by: 0.001, at: .zero, in: bounds)
        XCTAssertFalse(zoom.isZoomed)
        XCTAssertEqual(zoom.frame(in: bounds), bounds)
    }

    func testPanNeverShowsEmptySpace() {
        var zoom = ZoomState()
        zoom.zoom(by: 2, at: CGPoint(x: 500, y: 400), in: bounds)
        for delta in [CGPoint(x: 9999, y: 9999), CGPoint(x: -9999, y: -9999)] {
            zoom.pan(by: delta, in: bounds)
            XCTAssertTrue(zoom.frame(in: bounds).contains(bounds))
        }
    }

    func testRevealBringsPointInsideMargin() {
        var zoom = ZoomState()
        zoom.zoom(by: 2, at: .zero, in: bounds)
        zoom.reveal(CGPoint(x: 1200, y: 400), margin: 80, in: bounds)
        XCTAssertEqual(zoom.offset.x, -280, accuracy: 0.0001)   // 1200 → 920
        XCTAssertEqual(zoom.offset.y, 0, accuracy: 0.0001)
    }

    func testKeyboardLiftsOnlyAsMuchAsNeeded() {
        var zoom = ZoomState()
        zoom.bottomInset = 300   // 可見範圍 0…500
        zoom.reveal(CGPoint(x: 500, y: 200), margin: 80, in: bounds)
        XCTAssertEqual(zoom.offset, .zero, "游標沒被擋住就不移動")
        zoom.reveal(CGPoint(x: 500, y: 600), margin: 80, in: bounds)
        XCTAssertEqual(zoom.offset.y, -180, accuracy: 0.0001)   // 600 → 420
        zoom.bottomInset = 0
        zoom.clamp(in: bounds)
        XCTAssertEqual(zoom.frame(in: bounds), bounds, "收起鍵盤後回到原位")
    }

    func testKeyboardLiftStopsAtBottomOfMacScreen() {
        var zoom = ZoomState()
        zoom.contentBottom = 700   // 下方有 100 點黑邊
        zoom.bottomInset = 300
        zoom.revealBottom(in: bounds)
        XCTAssertEqual(zoom.offset.y, -200, accuracy: 0.0001)
        zoom.bottomInset = 50      // 鍵盤只蓋到黑邊，不用移動
        zoom.revealBottom(in: bounds)
        XCTAssertEqual(zoom.offset.y, 0, accuracy: 0.0001)
    }

    func testZoomedWithKeyboardCanReachBottomAndResetKeepsInset() {
        var zoom = ZoomState()
        zoom.bottomInset = 300
        zoom.zoom(by: 2, at: .zero, in: bounds)
        zoom.revealBottom(in: bounds)
        XCTAssertEqual(zoom.frame(in: bounds).maxY, 500, accuracy: 0.0001)
        zoom.reset()
        XCTAssertFalse(zoom.isZoomed)
        XCTAssertEqual(zoom.bottomInset, 300)
    }
}
