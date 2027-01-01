import XCTest
import CoreVideo
import CoreMedia
import VideoToolbox

/// HEVC 編碼與封包格式（H.264 的既有測試在 MacSystemTests）
final class VideoCodecTests: XCTestCase {
    func testPacketFlagsKeepH264FormatUnchanged() throws {
        // 舊版格式：flags 只有 bit0；H.264 封包的 flags 必須仍是 0 或 1
        let h264 = VideoPacket(isKeyframe: true, parameterSets: [Data([1])], payload: Data([9]))
        XCTAssertEqual(h264.serialized().first, 1)
        let parsed = try XCTUnwrap(VideoPacket(data: h264.serialized()))
        XCTAssertFalse(parsed.isHEVC)
    }

    func testHEVCFlagRoundTrips() throws {
        let hevc = VideoPacket(isKeyframe: true, parameterSets: [Data([1]), Data([2]), Data([3])],
                               payload: Data([7, 8]), isHEVC: true)
        XCTAssertEqual(hevc.serialized().first, 3, "bit0 關鍵幀 + bit1 HEVC")
        let parsed = try XCTUnwrap(VideoPacket(data: hevc.serialized()))
        XCTAssertTrue(parsed.isHEVC)
        XCTAssertTrue(parsed.isKeyframe)
        XCTAssertEqual(parsed.parameterSets.count, 3)
        XCTAssertEqual(parsed.payload, Data([7, 8]))

        let delta = VideoPacket(isKeyframe: false, parameterSets: [], payload: Data([5]), isHEVC: true)
        let parsedDelta = try XCTUnwrap(VideoPacket(data: delta.serialized()))
        XCTAssertTrue(parsedDelta.isHEVC)
        XCTAssertFalse(parsedDelta.isKeyframe)
    }

    func testHardwareHEVCEncoderProducesHEVCPackets() throws {
        // 沒有 HEVC 編碼能力的 Mac 建不出編碼器，這時略過而不是失敗（正式程式會退回 H.264）
        guard let encoder = H264Encoder(width: 640, height: 400, fps: 30, bitRate: 2_000_000, codec: .hevc) else {
            throw XCTSkip("此 Mac 無法建立 HEVC 編碼器")
        }
        XCTAssertEqual(encoder.codec, .hevc)

        let packets = LockedArray<VideoPacket>()
        let done = expectation(description: "HEVC 封包")
        done.assertForOverFulfill = false
        encoder.onPacket = { packet in
            packets.append(packet)
            if packets.count == 3 { done.fulfill() }
        }
        for i in 0..<3 {
            encoder.encode(makeBuffer(shade: UInt8(i * 60)), presentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        wait(for: [done], timeout: 10)

        let all = packets.snapshot()
        let key = try XCTUnwrap(all.first)
        XCTAssertTrue(key.isHEVC)
        XCTAssertTrue(key.isKeyframe)
        XCTAssertEqual(key.parameterSets.count, 3, "HEVC 關鍵幀應含 VPS、SPS、PPS 三組參數集")
        XCTAssertTrue(all.allSatisfy { $0.isHEVC })

        // 封包可以正確往返序列化
        let parsed = try XCTUnwrap(VideoPacket(data: key.serialized()))
        XCTAssertEqual(parsed.parameterSets, key.parameterSets)
        XCTAssertEqual(parsed.payload, key.payload)
    }

    private func makeBuffer(shade: UInt8) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 400, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        let base = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRow(buffer!)
        for y in 0..<400 {
            for x in 0..<640 {
                let p = base + y * bpr + x * 4
                p[0] = UInt8((x + Int(shade)) & 255); p[1] = UInt8(y & 255); p[2] = shade; p[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        return buffer!
    }
}

/// 測試用：編碼器回呼在背景執行緒，收集結果時需要加鎖
private final class LockedArray<T> {
    private var items: [T] = []
    private let lock = NSLock()
    func append(_ item: T) { lock.withLock { items.append(item) } }
    var count: Int { lock.withLock { items.count } }
    func snapshot() -> [T] { lock.withLock { items } }
}
