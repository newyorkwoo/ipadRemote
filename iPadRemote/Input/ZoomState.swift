import CoreGraphics

/// 遠端畫面的本機縮放狀態（只影響 iPad 上的顯示，不改變 Mac 的解析度）
struct ZoomState: Equatable {
    static let maxScale: CGFloat = 5

    private(set) var scale: CGFloat = 1
    private(set) var offset: CGPoint = .zero

    var isZoomed: Bool { scale > 1 }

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
        let safe = bounds.insetBy(dx: min(margin, bounds.width / 2), dy: min(margin, bounds.height / 2))
        pan(by: CGPoint(x: min(max(point.x, safe.minX), safe.maxX) - point.x,
                        y: min(max(point.y, safe.minY), safe.maxY) - point.y), in: bounds)
    }

    mutating func reset() { self = ZoomState() }

    /// 不讓畫面被拖到露出空白；旋轉或分割畫面後也要重新限制
    mutating func clamp(in bounds: CGRect) {
        offset.x = min(max(offset.x, bounds.width * (1 - scale)), 0)
        offset.y = min(max(offset.y, bounds.height * (1 - scale)), 0)
    }
}
