import Foundation
import ScreenCaptureKit
import CoreMedia
import AppKit
import AVFoundation

/// 擷取螢幕 → H.264 編碼 → 透過 onPacket 送出；系統聲音 → AAC → onAudio
final class ScreenStreamer: NSObject, SCStreamOutput, SCStreamDelegate {
    var onPacket: ((Data) -> Void)?
    /// 回傳 false 時表示網路壅塞，略過這一幀（不影響解碼，因為是在編碼前丟）
    var canSend: () -> Bool = { true }
    var onStopped: ((Error?) -> Void)?
    var onAudio: ((Data) -> Void)?
    /// iPad 關閉聲音時不編碼、不傳送
    var audioEnabled: Bool {
        get { lock.withLock { _audioEnabled } }
        set { lock.withLock { _audioEnabled = newValue } }
    }

    private var stream: SCStream?
    private var encoder: H264Encoder?
    private let captureQueue = DispatchQueue(label: "ipadremote.capture", qos: .userInteractive)
    private let lock = NSLock()
    private var lastPixelBuffer: CVPixelBuffer?
    private var _audioEnabled = true
    /// 因網路忙碌或節流略過了最新畫面 → 之後要補送，否則畫面靜止後會停在舊的一幀
    private var skippedLatest = false
    private let audioQueue = DispatchQueue(label: "ipadremote.audio", qos: .userInteractive)
    private var audioEncoder = AACEncoder()

    /// 過熱節流（見 ThermalPolicy）。以下欄位都由 lock 保護
    private var normalFPS = ThermalPolicy.normalFPS
    private var peerHot = false                 // iPad 回報它過熱
    private var isThrottled = false
    private var configuration: SCStreamConfiguration?
    private var gate = FrameGate()
    private var flushPending = false            // 已排了一次補送，避免重複排程
    private var thermalObserver: NSObjectProtocol?

    override init() {
        super.init()
        // Mac 本身發熱時也降頻，不必等 iPad 回報
        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in
            self?.applyThermalPolicy()
        }
    }

    deinit {
        if let thermalObserver { NotificationCenter.default.removeObserver(thermalObserver) }
    }

    struct StartResult {
        let displayID: CGDirectDisplayID
        let pixelWidth: Int
        let pixelHeight: Int
    }

    func start(displayID requested: CGDirectDisplayID?, quality: StreamQuality,
               preferredCodec: VideoCodec = .h264) async throws -> StartResult {
        await stop()

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == requested })
                ?? content.displays.first(where: { $0.displayID == CGMainDisplayID() })
                ?? content.displays.first else {
            throw NSError(domain: "ScreenStreamer", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "找不到可擷取的螢幕"])
        }

        // 以實際像素尺寸為準，依畫質上限縮放，並確保為偶數
        var pixelWidth = display.width
        var pixelHeight = display.height
        if let mode = CGDisplayCopyDisplayMode(display.displayID) {
            pixelWidth = mode.pixelWidth
            pixelHeight = mode.pixelHeight
        }
        if pixelWidth > quality.maxPixelWidth {
            let scale = Double(quality.maxPixelWidth) / Double(pixelWidth)
            pixelWidth = quality.maxPixelWidth
            pixelHeight = Int(Double(pixelHeight) * scale)
        }
        pixelWidth &= ~1
        pixelHeight &= ~1

        let config = SCStreamConfiguration()
        config.width = pixelWidth
        config.height = pixelHeight
        // 先用正常速度；若目前已過熱，start 結尾的 applyThermalPolicy 會立刻降下來
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(quality.framesPerSecond))
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.showsCursor = true
        config.queueDepth = 4
        config.capturesAudio = true
        config.sampleRate = Int(RemoteAudio.sampleRate)
        config.channelCount = Int(RemoteAudio.channels)
        config.excludesCurrentProcessAudio = true

        // HEVC 在相近畫質下位元率約可低 40%，這裡取 60% 作為目標；這台 Mac 建不出 HEVC 時退回 H.264
        var made: H264Encoder?
        if preferredCodec == .hevc {
            made = H264Encoder(width: pixelWidth, height: pixelHeight, fps: quality.framesPerSecond,
                               bitRate: quality.bitRate * 3 / 5, codec: .hevc)
        }
        if made == nil {
            made = H264Encoder(width: pixelWidth, height: pixelHeight,
                               fps: quality.framesPerSecond, bitRate: quality.bitRate, codec: .h264)
        }
        guard let encoder = made else {
            throw NSError(domain: "ScreenStreamer", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "無法建立影像編碼器"])
        }
        encoder.onPacket = { [weak self] packet in
            self?.onPacket?(packet.serialized())
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        try await stream.startCapture()

        lock.withLock {
            self.stream = stream
            self.encoder = encoder
            self.configuration = config
            self.normalFPS = quality.framesPerSecond
        }
        applyThermalPolicy()

        return StartResult(displayID: display.displayID, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
    }

    func stop() async {
        let (stream, encoder) = lock.withLock { () -> (SCStream?, H264Encoder?) in
            defer {
                self.stream = nil
                self.encoder = nil
                self.configuration = nil
                self.lastPixelBuffer = nil
                self.skippedLatest = false
                self.isThrottled = false
                self.flushPending = false
                self.gate = FrameGate()
            }
            return (self.stream, self.encoder)
        }
        try? await stream?.stopCapture()
        encoder?.invalidate()
    }

    /// 要求關鍵幀。若畫面靜止 ScreenCaptureKit 不會送新幀，所以直接重新編碼最後一幀。
    func requestKeyframe() {
        captureQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let encoder = self.encoder
            let last = self.lastPixelBuffer
            self.lock.unlock()
            encoder?.requestKeyframe()
            if let encoder, let last {
                encoder.encode(last, presentationTime: CMClockGetTime(CMClockGetHostTimeClock()))
            }
        }
    }

    /// iPad 回報過熱狀態（控制訊息 thermalHint）
    func setPeerThermalHot(_ hot: Bool) {
        lock.withLock { peerHot = hot }
        applyThermalPolicy()
    }

    /// 依 iPad 與 Mac 的熱狀態在 60 / 30 fps 之間切換。只有狀態改變時才更新 ScreenCaptureKit 的設定。
    func applyThermalPolicy() {
        let throttle = ThermalPolicy.shouldThrottle(peerHot: lock.withLock { peerHot },
                                                    localState: ProcessInfo.processInfo.thermalState)
        let update: (SCStream, SCStreamConfiguration)? = lock.withLock {
            guard throttle != isThrottled, let stream, let configuration else { return nil }
            isThrottled = throttle
            let fps = throttle ? ThermalPolicy.throttledFPS : normalFPS
            // ScreenCaptureKit 本身就少擷取，WindowServer 與編碼器都跟著省工
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
            // 軟體端也守住同樣的間隔，避免設定生效前的幾幀超速
            gate.minInterval = throttle ? 1.0 / Double(fps) : 0
            return (stream, configuration)
        }
        guard let update else { return }
        // 不解構成 stream / configuration：同名區域變數會遮蔽上面 closure 裡的屬性，新版 Swift 無法編譯
        Task { try? await update.0.updateConfiguration(update.1) }
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio {
            handleAudio(sampleBuffer)
            return
        }
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let rawStatus = attachments.first?[.status] as? Int,
              SCFrameStatus(rawValue: rawStatus) == .complete,
              let pixelBuffer = sampleBuffer.imageBuffer else { return }

        lock.lock()
        lastPixelBuffer = pixelBuffer
        let encoder = self.encoder
        lock.unlock()

        guard canSend() else {
            lock.withLock { skippedLatest = true }
            return
        }
        encodeOrDefer(pixelBuffer, encoder: encoder)
    }

    /// 網路空出來時呼叫：若剛才略過了最新畫面，立刻補送
    func sendSkippedFrameIfNeeded() {
        captureQueue.async { [weak self] in self?.flushSkippedFrame() }
    }

    /// 在 captureQueue 上執行：間隔允許才編碼；不允許就記下來，等間隔到了再補送。
    /// 這樣節流時靜止前的最後一幀也一定會送出，iPad 不會停在舊畫面。
    private func encodeOrDefer(_ pixelBuffer: CVPixelBuffer, encoder: H264Encoder?) {
        let now = Self.hostTimeSeconds()
        let (due, wait, schedule) = lock.withLock { () -> (Bool, TimeInterval, Bool) in
            if gate.shouldEncode(at: now) {
                skippedLatest = false
                return (true, 0, false)
            }
            skippedLatest = true
            let needsTimer = !flushPending
            flushPending = needsTimer
            return (false, gate.waitTime(at: now), needsTimer)
        }
        if due {
            encoder?.encode(pixelBuffer, presentationTime: CMClockGetTime(CMClockGetHostTimeClock()))
        } else if schedule {
            captureQueue.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self else { return }
                // 只有計時器本身才清除「已排程」旗標；網路 ack 觸發的補送不清除，避免每個 ack 都再排一個計時器
                self.lock.withLock { self.flushPending = false }
                self.flushSkippedFrame()
            }
        }
    }

    /// 在 captureQueue 上執行：若有略過的最新畫面，且網路與間隔都允許，補送它
    private func flushSkippedFrame() {
        let (encoder, last, skipped) = lock.withLock { () -> (H264Encoder?, CVPixelBuffer?, Bool) in
            (self.encoder, self.lastPixelBuffer, self.skippedLatest)
        }
        guard skipped, let encoder, let last, canSend() else { return }
        encodeOrDefer(last, encoder: encoder)
    }

    private static func hostTimeSeconds() -> TimeInterval {
        CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
    }

    /// 在 audioQueue 上執行：複製 PCM → AAC 編碼 → 送出
    private func handleAudio(_ sampleBuffer: CMSampleBuffer) {
        guard audioEnabled, sampleBuffer.isValid,
              var asbd = sampleBuffer.formatDescription?.audioStreamBasicDescription,
              let format = AVAudioFormat(streamDescription: &asbd) else { return }
        let frames = AVAudioFrameCount(sampleBuffer.numSamples)
        guard frames > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        pcm.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, at: 0, frameCount: Int32(frames),
                                                          into: pcm.mutableAudioBufferList) == noErr else { return }
        let packets = audioEncoder.encode(pcm)
        if !packets.isEmpty { onAudio?(AudioPacket(packets: packets).serialized()) }
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStopped?(error)
    }
}
