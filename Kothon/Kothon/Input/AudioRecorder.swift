@preconcurrency import AVFoundation
import CoreAudio
import Foundation

/// Records the microphone as 16 kHz mono Float32 (PRD §5.1 F1.4).
///
/// Uses AVCaptureSession, not AVAudioEngine: the engine also opens the *output* device and stops itself when
/// a Bluetooth headset switches to call mode as its mic turns on, so headset recordings came out empty.
/// The session is input-only, follows format changes, and starts on its own queue so the UI never waits for it.
final class AudioRecorder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let sampleRate = 16000.0
    /// `onLevel` and the sample sink get blocks of about this many samples (40 ms).
    private static let blockSize = 640

    private let sessionQueue = DispatchQueue(label: "app.kothon.mic.session", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "app.kothon.mic.audio", qos: .userInteractive)

    // Guarded by `lock`.
    private let lock = NSLock()
    /// Identifies the current recording; work left over from an earlier one is ignored.
    private var runID: UUID?
    private var output: AVCaptureAudioDataOutput?
    private var samples: [Float] = []
    private var pending: [Float] = []
    private var receivedAudio = false
    private var restarts = 0
    private var sampleSink: (([Float]) -> Void)?

    // Used only on `sessionQueue`.
    private var session: AVCaptureSession?
    private var observers: [NSObjectProtocol] = []

    /// False for the microphone test, which only needs the level.
    private let keepsSamples: Bool
    /// Called on the audio thread with a 0…1 level, for the waveform.
    var onLevel: ((Float) -> Void)?
    /// Called on a background thread if the microphone can't be opened or is lost for good.
    var onFailure: ((String) -> Void)?

    init(keepsSamples: Bool = true) {
        self.keepsSamples = keepsSamples
    }

    /// Receives each new block of 16 kHz samples (audio thread), e.g. for live transcription.
    func setSampleSink(_ sink: (([Float]) -> Void)?) {
        lock.withLock { sampleSink = sink }
    }

    /// True once the microphone has delivered sound data. A Bluetooth headset can take a second or two.
    var hasAudio: Bool { lock.withLock { receivedAudio } }

    /// Returns at once; the microphone opens in the background (see `hasAudio` and `onFailure`).
    func start(deviceUID: String?) throws {
        _ = stop()
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .denied, .restricted:
            throw SpeechError(message: "Allow Kothon in System Settings › Privacy › Microphone.")
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            throw SpeechError(message: "Allow microphone access, then try again.")
        default: break
        }
        guard let device = AudioDevices.captureDevice(uid: deviceUID) else {
            throw SpeechError(message: "No microphone input is available.")
        }
        let run = UUID()
        lock.withLock {
            runID = run
            samples.removeAll(keepingCapacity: true)
            pending.removeAll(keepingCapacity: true)
            receivedAudio = false
            restarts = 0
        }
        sessionQueue.async { self.open(device, run: run) }
    }

    /// Stops and returns the recorded samples.
    func stop() -> [Float] {
        let (recorded, tail, sink) = lock.withLock {
            runID = nil
            output = nil
            let tail = pending
            pending = []
            return (samples, tail, sampleSink)
        }
        if !tail.isEmpty { sink?(tail) }
        sessionQueue.async { self.close() }
        return recorded
    }

    // MARK: Session (on sessionQueue)

    private func isCurrent(_ run: UUID) -> Bool { lock.withLock { runID == run } }

    private func open(_ device: AVCaptureDevice, run: UUID) {
        close()
        guard isCurrent(run) else { return } // already stopped (a quick tap)
        let session = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Self.sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(self, queue: audioQueue)
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input), session.canAddOutput(output) else {
                throw SpeechError(message: "\(device.localizedName) can't be used right now.")
            }
            session.addInput(input)
            session.addOutput(output)
        } catch {
            fail(error.localizedDescription, run: run)
            return
        }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] n in
                let why = (n.userInfo?[AVCaptureSessionErrorKey] as? Error)?.localizedDescription ?? "The microphone stopped."
                self?.recover(run: run, reason: why)
            },
            center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) { [weak self] _ in
                self?.recover(run: run, reason: "\(device.localizedName) was disconnected.")
            },
        ]
        self.session = session
        lock.withLock { if runID == run { self.output = output } }
        session.startRunning()
    }

    /// The headset was unplugged or the session broke: carry on with the system's default microphone.
    private func recover(run: UUID, reason: String) {
        sessionQueue.async {
            let retry = self.lock.withLock {
                guard self.runID == run else { return false }
                self.restarts += 1
                return self.restarts <= 3
            }
            guard self.isCurrent(run) else { return }
            log.error("Microphone interrupted: \(reason, privacy: .public)")
            if retry, let device = AudioDevices.captureDevice(uid: nil) {
                self.open(device, run: run)
            } else {
                self.fail(reason, run: run)
            }
        }
    }

    private func fail(_ message: String, run: UUID) {
        guard isCurrent(run) else { return }
        log.error("Microphone failed: \(message, privacy: .public)")
        onFailure?(message)
    }

    private func close() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        session?.stopRunning()
        session = nil
    }

    // MARK: Audio (on audioQueue)

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        var chunk: [Float] = []
        try? buffer.withAudioBufferList { list, _ in
            guard let first = list.first, let data = first.mData else { return }
            chunk = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self),
                                              count: Int(first.mDataByteSize) / MemoryLayout<Float>.size))
        }
        guard !chunk.isEmpty else { return }
        let (block, sink): ([Float]?, (([Float]) -> Void)?) = lock.withLock {
            guard output === self.output else { return (nil, nil) } // left over from an earlier recording
            receivedAudio = true
            if keepsSamples { samples.append(contentsOf: chunk) }
            pending.append(contentsOf: chunk)
            guard pending.count >= Self.blockSize else { return (nil, nil) }
            defer { pending = [] }
            return (pending, sampleSink)
        }
        guard let block else { return }
        sink?(block)
        var sum: Float = 0
        for s in block { sum += s * s }
        onLevel?(min(1, sqrt(sum / Float(block.count)) * Self.levelGain))
    }

    // MARK: Speech detection

    static let levelGain: Float = 12
    /// Sound quieter than this (RMS) counts as silence.
    static let speechThreshold: Float = 0.012

    /// Trim leading/trailing silence, keeping a little padding. Returns nil if there is no speech.
    static func trimSilence(_ s: [Float], threshold: Float = speechThreshold) -> [Float]? {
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

    /// The chosen microphone, or the system default if none is chosen or it isn't connected.
    static func captureDevice(uid: String?) -> AVCaptureDevice? {
        if let uid, let device = AVCaptureDevice(uniqueID: uid), device.isConnected { return device }
        return AVCaptureDevice.default(for: .audio)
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
