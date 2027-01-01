import CoreGraphics

/// 遠端畫面的本機縮放狀態（只影響 iPad 上的顯示，不改變 Mac 的解析度）
struct ZoomState: Equatable {
    static let maxScale: CGFloat = 5

    private(set) var scale: CGFloat = 1
    private(set) var offset: CGPoint = .zero

    /// 底部被鍵盤擋住的高度
    var bottomInset: CGFloat = 0
    /// 未縮放時 Mac 畫面的下緣（扣掉上下黑邊）；nil = 填滿 bounds
    var contentBottom: CGFloat?

    var isZoomed: Bool { scale > 1 }
    /// 畫面可以平移：已放大，或鍵盤擋住一部分
    var canPan: Bool { isZoomed || bottomInset > 0 }

    /// 沒被鍵盤擋住的範圍
    func visibleArea(in bounds: CGRect) -> CGRect {
        CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: max(bounds.height - bottomInset, 1))
    }

    /// 放大後整個畫面的範圍（會超出 bounds，超出部分看不到）
    func frame(in bounds: CGRect) -> CGRect {
        CGRect(x: bounds.minX + offset.x, y: bounds.minY + offset.y,
               width: bounds.width * scale, height: bounds.height * scale)
    }

    /// 以 anchor 為中心縮放：手指底下的內容保持在手指底下
    mutating func zoom(by factor: CGFloat, at anchor: CGPoint, in bounds: CGRect) {
        guard factor.isFinite, factor > 0 else { return }
        let newScale = min(max(scale * factor, 1), Self.maxScale)
        let ratio = newScale / scale
        let x = anchor.x - bounds.minX, y = anchor.y - bounds.minY
        offset = CGPoint(x: x - (x - offset.x) * ratio, y: y - (y - offset.y) * ratio)
        scale = newScale
        clamp(in: bounds)
    }

    mutating func pan(by delta: CGPoint, in bounds: CGRect) {
        offset.x += delta.x
        offset.y += delta.y
        clamp(in: bounds)
    }

    /// 平移到看得見 point（目前畫面座標），並與邊緣保持 margin 的距離
    mutating func reveal(_ point: CGPoint, margin: CGFloat, in bounds: CGRect) {
        let area = visibleArea(in: bounds)
        let safe = area.insetBy(dx: min(margin, area.width / 2), dy: min(margin, area.height / 2))
        pan(by: CGPoint(x: min(max(point.x, safe.minX), safe.maxX) - point.x,
                        y: min(max(point.y, safe.minY), safe.maxY) - point.y), in: bounds)
    }

    /// 上移到 Mac 畫面的下緣剛好在鍵盤上方
    mutating func revealBottom(in bounds: CGRect) {
        pan(by: CGPoint(x: 0, y: -.greatestFiniteMagnitude), in: bounds)
    }

    /// 還原縮放與位置（鍵盤的遮擋範圍不變）
    mutating func reset() {
        scale = 1
        offset = .zero
    }

    /// 不讓畫面被拖到露出空白；旋轉或分割畫面後也要重新限制
    mutating func clamp(in bounds: CGRect) {
        offset.x = min(max(offset.x, bounds.width * (1 - scale)), 0)
        // 鍵盤打開時可以多往上移，直到 Mac 畫面的下緣碰到鍵盤上緣
        let lifted = bounds.height - bottomInset - (contentBottom ?? bounds.height) * scale
        offset.y = min(max(offset.y, min(bounds.height * (1 - scale), lifted)), 0)
    }
}
