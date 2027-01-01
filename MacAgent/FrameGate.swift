import Foundation

/// 決定某一幀現在要不要編碼（節流時用）。不讀時鐘，時間由呼叫端傳入，方便測試。
struct FrameGate {
    /// 兩張編碼之間的最小間隔（秒）；0 表示不節流
    var minInterval: TimeInterval
    private(set) var lastEncoded: TimeInterval?

    /// 容許的時間誤差：ScreenCaptureKit 的送幀時間會有些微抖動，避免剛好差一點點就被略過
    static let jitter: TimeInterval = 0.002

    init(minInterval: TimeInterval = 0) {
        self.minInterval = minInterval
    }

    /// 這一幀現在能編碼嗎？能的話同時記下這次編碼的時間。
    mutating func shouldEncode(at now: TimeInterval) -> Bool {
        if minInterval > 0, let last = lastEncoded, now - last < minInterval - Self.jitter {
            return false
        }
        lastEncoded = now
        return true
    }

    /// 距離下一次可以編碼還要等多久（秒）；0 表示現在就可以
    func waitTime(at now: TimeInterval) -> TimeInterval {
        guard minInterval > 0, let last = lastEncoded else { return 0 }
        return max(0, last + minInterval - now)
    }
}
