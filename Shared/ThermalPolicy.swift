import Foundation

/// 過熱節流：裝置發熱（serious 以上）時，Mac 把串流降到每秒 30 張。
/// 編碼與解碼的工作量約減半，iPad 與 Mac 都比較不燙；解析度與畫質設定不變。
enum ThermalPolicy {
    static let normalFPS = 60
    static let throttledFPS = 30

    static func isHot(_ state: ProcessInfo.ThermalState) -> Bool {
        switch state {
        case .serious, .critical: return true
        default: return false
        }
    }

    /// Mac 端是否要節流：iPad 回報過熱，或 Mac 本身過熱，任一成立即節流
    static func shouldThrottle(peerHot: Bool, localState: ProcessInfo.ThermalState) -> Bool {
        peerHot || isHot(localState)
    }
}
