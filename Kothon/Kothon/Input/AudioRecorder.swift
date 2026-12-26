import AVFoundation
import CoreAudio
import Foundation

/// Records the microphone as 16 kHz mono Float32 (PRD §5.1 F1.4).
final class AudioRecorder: @unchecked Sendable {
    static let sampleRate = 16000.0

    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private let lock = NSLock()
    private var samples: [Float] = []
    private(set) var startTime = Date()
    /// Called on the audio thread with a 0…1 level, for the waveform.
    var onLevel: ((Float) -> Void)?
    /// Receives each new block of 16 kHz samples (audio thread), e.g. for live transcription.
    private var sampleSink: (([Float]) -> Void)?

    func setSampleSink(_ sink: (([Float]) -> Void)?) {
        lock.withLock { sampleSink = sink }
    }

    var isRecording: Bool { engine?.isRunning ?? false }

    func start(deviceUID: String?) throws {
        stopEngine()
        lock.withLock { samples.removeAll(keepingCapacity: true) }
        let engine = AVAudioEngine()
        if let uid = deviceUID, let id = AudioDevices.deviceID(forUID: uid),
           let unit = engine.inputNode.audioUnit {
            var dev = id
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &dev, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
            throw SpeechError(message: "No microphone input is available.")
        }
        let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate,
                                      channels: 1, interleaved: false)!
        converter = AVAudioConverter(from: inFormat, to: outFormat)
        input.installTap(onBus: 0, bufferSize: 2048, format: inFormat) { [weak self] buffer, _ in
            self?.process(buffer, outFormat: outFormat)
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        startTime = Date()
    }

    private func process(_ buffer: AVAudioPCMBuffer, outFormat: AVAudioFormat) {
        guard let converter else { return }
        let ratio = outFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let ch = out.floatChannelData?[0] else { return }
        let chunk = Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
        let sink = lock.withLock {
            samples.append(contentsOf: chunk)
            return sampleSink
        }
        sink?(chunk)
        var sum: Float = 0
        for s in chunk { sum += s * s }
        let rms = sqrt(sum / Float(max(chunk.count, 1)))
        onLevel?(min(1, rms * 12))
    }

    /// Stops and returns the recorded samples.
    func stop() -> [Float] {
        stopEngine()
        return lock.withLock { samples }
    }

    private func stopEngine() {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        converter = nil
    }

    /// Trim leading/trailing silence, keeping a little padding. Returns nil if there is no speech.
    static func trimSilence(_ s: [Float], threshold: Float = 0.012) -> [Float]? {
        let win = 320 // 20 ms
        guard s.count > win else { return nil }
        var voiced: [Int] = []
        var i = 0
        while i + win <= s.count {
            var sum: Float = 0
            for j in i ..< i + win { sum += s[j] * s[j] }
            if sqrt(sum / Float(win)) > threshold { voiced.append(i) }
            i += win
        }
        // Need at least ~150 ms of voiced audio.
        guard voiced.count >= 8, let first = voiced.first, let last = voiced.last else { return nil }
        let pad = 4800 // 300 ms
        let start = max(0, first - pad), end = min(s.count, last + win + pad)
        return Array(s[start ..< end])
    }
}

/// Lists audio input devices (for the microphone picker).
enum AudioDevices {
    struct Device: Identifiable, Hashable {
        var id: String { uid }
        let uid: String
        let name: String
    }

    static func inputs() -> [Device] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard inputChannels(id) > 0, let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return Device(uid: uid, name: name)
        }
    }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size)
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids)
        return ids.first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    private static func inputChannels(_ id: AudioDeviceID) -> Int {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                              mScope: kAudioDevicePropertyScopeInput,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }
}
