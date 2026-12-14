import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

public enum SpeakFreeError: LocalizedError {
    case message(String)

    public var errorDescription: String? {
        switch self { case .message(let message): return message }
    }
}

public final class SessionFiles: @unchecked Sendable {
    public let root: URL

    public init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SpeakFree-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }

    deinit { try? FileManager.default.removeItem(at: root) }
    public func file(_ name: String) -> URL { root.appendingPathComponent(name) }
}

public struct Microphone: Identifiable, Sendable {
    public let id: String
    public let name: String
    fileprivate let device: AudioDeviceID

    public static func available() -> [Self] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var devices = Array(repeating: AudioDeviceID(), count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard devices.withUnsafeMutableBytes({
            AudioObjectGetPropertyData(system, &address, 0, nil, &size, $0.baseAddress!)
        }) == noErr else { return [] }

        return devices.compactMap { device in
            var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            var bytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &bytes) == noErr,
                  bytes > 0, let id = property(kAudioDevicePropertyDeviceUID, of: device),
                  let name = property(kAudioObjectPropertyName, of: device) else { return nil }
            return Microphone(id: id, name: name, device: device)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func property(_ selector: AudioObjectPropertySelector, of device: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

public final class AudioRecorder {
    private let engine = AVAudioEngine()
    private let sink = AudioSink()
    private var hasTap = false

    public init() {}

    public func start(output: URL, microphone: String) throws {
        guard !hasTap else { throw SpeakFreeError.message("The microphone is already recording.") }
        let input = engine.inputNode
        if !microphone.isEmpty {
            guard let selected = Microphone.available().first(where: { $0.id == microphone }),
                  let unit = input.audioUnit else {
                throw SpeakFreeError.message("The selected microphone is unavailable.")
            }
            var device = selected.device
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
                                              0, &device, UInt32(MemoryLayout.size(ofValue: device)))
            guard status == noErr else { throw SpeakFreeError.message("Could not select the microphone.") }
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw SpeakFreeError.message("No audio input is available.")
        }
        var settings = format.settings
        settings.removeValue(forKey: AVLinearPCMIsNonInterleaved)
        let file = try AVAudioFile(forWriting: output, settings: settings,
                                   commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        sink.open(file)
        let sink = self.sink
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            sink.write(buffer)
        }
        hasTap = true
        do {
            try engine.start()
        } catch {
            discard()
            throw error
        }
    }

    public var level: Float { sink.level }

    @discardableResult
    public func stop() throws -> Int64 {
        if hasTap {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            hasTap = false
            engine.reset()
        }
        return try sink.close()
    }

    public func discard() { _ = try? stop() }
    deinit { discard() }
}

private final class AudioSink: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var failure: Error?
    private var peak: Float = 0

    var level: Float { lock.withLock { peak } }

    func open(_ file: AVAudioFile) {
        lock.withLock {
            self.file = file
            failure = nil
            peak = 0
        }
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard let file, failure == nil else { return }
            do { try file.write(from: buffer) } catch { failure = error }
            if let firstChannel = buffer.floatChannelData?[0], buffer.frameLength > 0 {
                var sum: Float = 0
                for frame in 0..<Int(buffer.frameLength) {
                    let sample = firstChannel[frame * buffer.stride]
                    sum += sample * sample
                }
                peak = min(1, sqrt(sum / Float(buffer.frameLength)) * 5)
            }
        }
    }

    func close() throws -> Int64 {
        try lock.withLock {
            let frames = file?.framePosition ?? 0
            file = nil
            peak = 0
            if let failure {
                self.failure = nil
                throw failure
            }
            return frames
        }
    }
}

public enum AudioPreparation {
    public static let mimeType = "audio/flac"

    public static func uploadClip(from source: URL, in files: SessionFiles) async throws -> (data: Data, seconds: Double) {
        let target = files.file("upload.flac")
        let duration = try writeFLAC(from: source, to: target)
        try Task.checkCancellation()
        let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize
        // Allow room for base64 expansion and request fields within the inline request limit.
        guard let size, size <= 14_000_000 else {
            throw SpeakFreeError.message("This recording is too large to send. Try a shorter dictation.")
        }
        return (try Data(contentsOf: target), duration)
    }

    static func writeFLAC(from source: URL, to target: URL) throws -> Double {
        try convert(from: source, to: target, compressed: true)
    }

    public static func pcmClip(from source: URL, in files: SessionFiles) async throws -> (data: Data, seconds: Double) {
        let target = files.file("stream.wav")
        let duration = try convert(from: source, to: target, compressed: false)
        try Task.checkCancellation()
        let input = try AVAudioFile(forReading: target, commonFormat: .pcmFormatInt16, interleaved: true)
        guard input.length > 0, input.length <= 16_000 * 120,
              let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: AVAudioFrameCount(input.length)) else {
            throw SpeakFreeError.message("Use a clip up to two minutes long for the live comparison.")
        }
        try input.read(into: buffer)
        guard let samples = buffer.int16ChannelData?[0] else {
            throw SpeakFreeError.message("Could not read PCM audio.")
        }
        return (Data(bytes: samples, count: Int(buffer.frameLength) * MemoryLayout<Int16>.size), duration)
    }

    private static func convert(from source: URL, to target: URL, compressed: Bool) throws -> Double {
        let input = try AVAudioFile(forReading: source)
        let duration = Double(input.length) / input.processingFormat.sampleRate
        guard duration >= 0.20 else { throw SpeakFreeError.message("No speech was recorded. Hold the shortcut a little longer.") }
        guard let outputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                               channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input.processingFormat, to: outputFormat),
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 4096) else {
            throw SpeakFreeError.message("Could not convert microphone audio.")
        }
        converter.downmix = true
        let settings: [String: Any] = compressed ? [
            AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1, AVEncoderBitDepthHintKey: 16
        ] : outputFormat.settings
        let output = try AVAudioFile(forWriting: target, settings: settings,
                                     commonFormat: .pcmFormatInt16, interleaved: true)
        let feeder = AudioFeeder(input)
        while true {
            try Task.checkCancellation()
            outputBuffer.frameLength = 0
            var error: NSError?
            let status = converter.convert(to: outputBuffer, error: &error, withInputFrom: feeder.read)
            if let failure = feeder.failure ?? error { throw failure }
            if outputBuffer.frameLength > 0 { try output.write(from: outputBuffer) }
            if status == .endOfStream { break }
            if status == .error { throw SpeakFreeError.message("Audio conversion failed.") }
        }
        return duration
    }
}

private final class AudioFeeder: @unchecked Sendable {
    let file: AVAudioFile
    var failure: Error?

    init(_ file: AVAudioFile) { self.file = file }

    func read(_ frames: AVAudioPacketCount, _ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        let remaining = file.length - file.framePosition
        guard remaining > 0 else {
            status.pointee = .endOfStream
            return nil
        }
        let count = AVAudioFrameCount(min(Int64(frames), remaining))
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else {
            failure = SpeakFreeError.message("Could not allocate an audio buffer.")
            status.pointee = .endOfStream
            return nil
        }
        do {
            try file.read(into: buffer, frameCount: count)
            status.pointee = buffer.frameLength > 0 ? .haveData : .endOfStream
            return buffer.frameLength > 0 ? buffer : nil
        } catch {
            failure = error
            status.pointee = .endOfStream
            return nil
        }
    }
}
