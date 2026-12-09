import AVFoundation
import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case display, format, waiting
    var errorDescription: String? {
        switch self {
        case .display: return "未找到可用显示器"
        case .format: return "系统返回了无法读取的音频格式，请重新开始监听"
        case .waiting: return "音频不足三秒，请在播放游戏声音后重试"
        }
    }
}

// All sample storage and file writes are serialized on the capture queue.
final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue = DispatchQueue(label: "fishing.audio")
    static let frames = 48_000 * 3
    private var chunks = [Data]()
    private var count = 0
    private var lastUpdate = 0.0
    private var endTime: Double?
    private var formatError = false
    var interrupted: ((Error) -> Void)?
    var stream: SCStream?
    static var folder: URL {
        FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("鱼漂声音样本")
    }

    private var detector: BiteDetector?
    private var matched = false

    func listenForBite(_ enabled: Bool) {
        queue.sync {
            detector = enabled ? BiteDetector() : nil
            matched = false
        }
    }

    var biteDetected: Bool { queue.sync { matched } }
    var hasRecentAudio: Bool {
        queue.sync { !formatError && ProcessInfo.processInfo.systemUptime - lastUpdate < 1 }
    }

    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw CaptureError.display }
        let config = SCStreamConfiguration()
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 1
        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        self.stream = stream
        try await stream.startCapture()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { interrupted?(error) }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        consume(sample)
    }

    func consume(_ sample: CMSampleBuffer) {
        guard sample.isValid, sample.numSamples > 0 else { return }
        guard let desc = sample.formatDescription,
              let f = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
              f.mFormatID == kAudioFormatLinearPCM, f.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              f.mBitsPerChannel == 32, f.mChannelsPerFrame == 1, f.mSampleRate == 48_000,
              let block = sample.dataBuffer, block.dataLength == sample.numSamples * 4 else {
            formatError = true
            return
        }
        var data = Data(count: block.dataLength)
        let size = data.count
        let result = data.withUnsafeMutableBytes { bytes in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size, destination: bytes.baseAddress!)
        }
        guard result == noErr else { return }
        let pts = sample.presentationTimeStamp.seconds
        if let endTime, abs(pts - endTime) > 0.05 {
            chunks.removeAll()
            count = 0
            if detector != nil { detector = BiteDetector() }
        }
        endTime = pts + Double(sample.numSamples) / 48_000
        formatError = false
        if detector != nil {
            let hit = data.withUnsafeBytes { detector?.consume($0.bindMemory(to: Float.self)) == true }
            if hit {
                matched = true
                detector = nil
            }
        }
        chunks.append(data)
        count += size
        while let first = chunks.first, count - first.count >= Self.frames * 4 {
            count -= first.count
            chunks.removeFirst()
        }
        lastUpdate = ProcessInfo.processInfo.systemUptime
    }

    func save(to folder: URL = Recorder.folder) throws -> URL {
        if formatError { throw CaptureError.format }
        guard count >= Self.frames * 4, ProcessInfo.processInfo.systemUptime - lastUpdate < 0.5 else { throw CaptureError.waiting }
        let bytes = chunks.reduce(into: Data()) { $0.append($1) }.suffix(Self.frames * 4)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Self.frames))!
        buffer.frameLength = buffer.frameCapacity
        _ = bytes.copyBytes(to: UnsafeMutableRawBufferPointer(start: buffer.floatChannelData![0], count: bytes.count))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let url = folder.appendingPathComponent("鱼漂-" + stamp.string(from: Date()) + "-" + UUID().uuidString.prefix(4) + ".wav")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings)
            try file.write(from: buffer)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return url
    }
}
