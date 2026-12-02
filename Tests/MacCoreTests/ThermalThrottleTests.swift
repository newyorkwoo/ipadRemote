import XCTest

/// 過熱節流：節流規則、幀間隔閘門，以及影像封包解析（每幀都會經過）
final class ThermalThrottleTests: XCTestCase {
    func testOnlySeriousOrCriticalCountsAsHot() {
        XCTAssertFalse(ThermalPolicy.isHot(.nominal))
        XCTAssertFalse(ThermalPolicy.isHot(.fair))
        XCTAssertTrue(ThermalPolicy.isHot(.serious))
        XCTAssertTrue(ThermalPolicy.isHot(.critical))
    }

    func testThrottleWhenEitherDeviceIsHot() {
        XCTAssertFalse(ThermalPolicy.shouldThrottle(peerHot: false, localState: .nominal))
        XCTAssertTrue(ThermalPolicy.shouldThrottle(peerHot: true, localState: .nominal), "iPad 過熱要節流")
        XCTAssertTrue(ThermalPolicy.shouldThrottle(peerHot: false, localState: .serious), "Mac 過熱也要節流")
        XCTAssertTrue(ThermalPolicy.shouldThrottle(peerHot: true, localState: .critical))
    }

    func testThrottledRateIsHalfOfNormal() {
        XCTAssertEqual(ThermalPolicy.throttledFPS * 2, ThermalPolicy.normalFPS)
    }

    func testGateWithoutIntervalPassesEveryFrame() {
        var gate = FrameGate(minInterval: 0)
        for t in stride(from: 0.0, to: 0.1, by: 0.001) {
            XCTAssertTrue(gate.shouldEncode(at: t))
        }
        XCTAssertEqual(gate.waitTime(at: 0.05), 0)
    }

    func testGateDropsFramesInsideIntervalAndKeepsSchedule() {
        let interval = 1.0 / 30
        var gate = FrameGate(minInterval: interval)
        XCTAssertTrue(gate.shouldEncode(at: 0), "第一幀一定編碼")
        XCTAssertFalse(gate.shouldEncode(at: 0.010), "10 ms 後太早，略過")
        XCTAssertEqual(gate.waitTime(at: 0.010), interval - 0.010, accuracy: 1e-9, "要等到下一個間隔")
        XCTAssertTrue(gate.shouldEncode(at: 0.034), "超過一個間隔才編碼")
        XCTAssertEqual(gate.lastEncoded ?? -1, 0.034, accuracy: 1e-9)
    }

    func testGateToleratesCaptureJitter() {
        var gate = FrameGate(minInterval: 1.0 / 30)
        XCTAssertTrue(gate.shouldEncode(at: 0))
        // 比標準間隔早 1 ms 的抖動仍應編碼，否則 30 fps 會不穩定地掉幀
        XCTAssertTrue(gate.shouldEncode(at: 1.0 / 30 - 0.001))
    }

    func testGateOnlyEncodesAtThrottledRateOverOneSecond() {
        var gate = FrameGate(minInterval: 1.0 / 30)
        var encoded = 0
        // 模擬 60 Hz 的擷取；閘門應只放行約 30 張
        for i in 0..<60 {
            if gate.shouldEncode(at: Double(i) / 60) { encoded += 1 }
        }
        XCTAssertTrue(abs(encoded - 30) <= 1, "實際編碼 \(encoded) 張")
    }

    func testVideoPacketParsesFromSliceWithNonZeroStartIndex() throws {
        let sps = Data([0x67, 0x42, 0xC0, 0x1F])
        let pps = Data([0x68, 0xCE, 0x3C, 0x80])
        let payload = Data((0..<300_000).map { UInt8($0 % 251) })
        let original = VideoPacket(isKeyframe: true, parameterSets: [sps, pps], payload: payload)

        // 前面塞幾個位元組，讓輸入是 startIndex ≠ 0 的 Data 切片（解析不能假設從 0 開始）
        let framed = Data([0xAA, 0xBB, 0xCC]) + original.serialized()
        let sliced = framed.dropFirst(3)
        XCTAssertNotEqual(sliced.startIndex, 0)

        let parsed = try XCTUnwrap(VideoPacket(data: sliced))
        XCTAssertTrue(parsed.isKeyframe)
        XCTAssertEqual(parsed.parameterSets, [sps, pps])
        XCTAssertEqual(parsed.payload, payload)
    }

    func testVideoPacketWithoutParameterSetsRoundTrips() throws {
        let payload = Data([0, 0, 0, 5, 0x41, 1, 2, 3, 4])
        let packet = VideoPacket(isKeyframe: false, parameterSets: [], payload: payload)
        let parsed = try XCTUnwrap(VideoPacket(data: packet.serialized()))
        XCTAssertFalse(parsed.isKeyframe)
        XCTAssertTrue(parsed.parameterSets.isEmpty)
        XCTAssertEqual(parsed.payload, payload)
    }

    func testVideoPacketRejectsTruncatedParameterSet() {
        // 宣稱有 1 組參數集，長度 200，但實際只有 5 個位元組
        let bad = Data([1, 1, 0, 200, 1, 2, 3])
        XCTAssertNil(VideoPacket(data: bad))
        XCTAssertNil(VideoPacket(data: Data([1])))
    }
}
