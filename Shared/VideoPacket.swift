import Foundation

/// 影像編碼格式。H.264 相容所有裝置；HEVC 位元率約可降低 40%，但需要兩端都支援硬體編解碼
enum VideoCodec: Equatable {
    case h264, hevc
}

/// 影像封包格式：
/// [1 byte flags][1 byte 參數集數量 n]{[2 bytes 長度][參數集]} × n [AVCC 資料（4-byte 長度前綴 NAL）]
/// flags：bit0 = 關鍵幀，bit1 = HEVC（0 表示 H.264，與舊版格式相容）
/// 參數集：H.264 為 SPS/PPS；HEVC 為 VPS/SPS/PPS
struct VideoPacket {
    var isKeyframe: Bool
    var parameterSets: [Data]
    var payload: Data
    var isHEVC: Bool = false

    func serialized() -> Data {
        var data = Data()
        data.append((isKeyframe ? 1 : 0) | (isHEVC ? 2 : 0))
        data.append(UInt8(parameterSets.count))
        for set in parameterSets {
            let len = UInt16(set.count)
            data.append(UInt8(len >> 8))
            data.append(UInt8(len & 0xFF))
            data.append(set)
        }
        data.append(payload)
        return data
    }

    init(isKeyframe: Bool, parameterSets: [Data], payload: Data, isHEVC: Bool = false) {
        self.isKeyframe = isKeyframe
        self.parameterSets = parameterSets
        self.payload = payload
        self.isHEVC = isHEVC
    }

    /// 每一幀都會呼叫，所以直接在 Data 上切片，不先把整張畫面複製成 [UInt8]
    init?(data: Data) {
        guard data.count >= 2 else { return nil }
        let base = data.startIndex
        isKeyframe = data[base] & 1 == 1
        isHEVC = data[base] & 2 == 2
        let count = Int(data[base + 1])
        var offset = 2
        var sets: [Data] = []
        for _ in 0..<count {
            guard offset + 2 <= data.count else { return nil }
            let len = Int(data[base + offset]) << 8 | Int(data[base + offset + 1])
            offset += 2
            guard offset + len <= data.count else { return nil }
            sets.append(data.subdata(in: base + offset ..< base + offset + len))
            offset += len
        }
        parameterSets = sets
        payload = data.subdata(in: base + offset ..< data.endIndex)
    }
}
