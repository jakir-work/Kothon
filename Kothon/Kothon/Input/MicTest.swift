import AppKit
import AVFoundation
import Observation

/// Settings → "Test microphone". Listens only after the user clicks, keeps no audio and sends nothing.
/// Stops on Stop, when Settings or its window closes, when the user leaves Kothon, or after 30 s.
@MainActor @Observable
final class MicTest {
    enum Status: Equatable {
        case idle, connecting, waitingForVoice, heard, noSound, quiet
        case failed(String)
    }

    private(set) var status = Status.idle
    private(set) var isRunning = false
    private(set) var level: Float = 0
    private(set) var micName = ""

    @ObservationIgnored private var recorder: AudioRecorder?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var loudBlocks = 0
    @ObservationIgnored private var peak: Float = 0

    func start(deviceUID: String?) {
        stop()
        micName = AudioDevices.captureDevice(uid: deviceUID)?.localizedName ?? "microphone"
        loudBlocks = 0
        peak = 0
        let recorder = AudioRecorder(keepsSamples: false)
        recorder.onLevel = { [weak self, weak recorder] level in
            Task { @MainActor in
                guard let self, let recorder, self.recorder === recorder else { return }
                self.update(level)
            }
        }
        recorder.onFailure = { [weak self, weak recorder] message in
            Task { @MainActor in
                guard let self, let recorder, self.recorder === recorder else { return }
                self.stop()
                self.status = .failed(message)
            }
        }
        do {
            try recorder.start(deviceUID: deviceUID)
        } catch {
            status = .failed(error.localizedDescription)
            return
        }
        self.recorder = recorder
        isRunning = true
        status = .connecting
        observers = [NSApplication.didResignActiveNotification, NSWindow.willCloseNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            }
        }
        watch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.explainSilence()
            try? await Task.sleep(for: .seconds(25))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        watch?.cancel()
        watch = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        _ = recorder?.stop()
        recorder = nil
        isRunning = false
        level = 0
        // A clear result stays on screen; "waiting" states make no sense once stopped.
        if status == .connecting || status == .waitingForVoice { status = .idle }
    }

    /// Clears an old result, e.g. after another microphone is chosen.
    func reset() { status = .idle }

    private func update(_ new: Float) {
        level = new
        peak = max(peak, new)
        // Same loudness that dictation needs, so "can hear you" means dictation will too.
        if new >= AudioRecorder.speechThreshold * AudioRecorder.levelGain { loudBlocks += 1 }
        if loudBlocks >= 5 {
            status = .heard
        } else if status == .connecting || (status == .noSound && peak > 0) {
            status = .waitingForVoice
        }
    }

    private func explainSilence() {
        guard status != .heard else { return }
        status = peak == 0 ? .noSound : .quiet
    }
}
