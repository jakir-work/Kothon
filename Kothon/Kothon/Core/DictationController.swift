import AppKit
import Observation

/// What the floating pill shows (PRD §4.3).
enum PillState: Equatable {
    case idle
    /// The microphone is still opening (a Bluetooth headset can take a second or two).
    case startingMic
    case listening(handsFree: Bool)
    case transcribing
    case refining
    /// Live text is showing; final text is on its way (Skip pastes the shown text).
    case polishing
    case pasting
    case done
    case notPasted(String)
    case message(String, isError: Bool)
}

/// One dictation, start to finish (PRD §5.2 / §11 DictationSession).
@MainActor @Observable
final class DictationController {
    static let shared = DictationController()

    private(set) var pill: PillState = .idle
    private(set) var level: Float = 0
    private(set) var recordingSince: Date?
    /// The latest result — used by paste-last (⌃⌥V) and "Copy last".
    private(set) var lastResult: String?
    private(set) var lastResultPasted = false
    var modelState: LocalLLM.State = .notLoaded
    /// What the user said so far, live (pre-pass applied), for the bubble above the pill.
    private(set) var liveText = ""

    let hotkeys = HotkeyMonitor()
    private let recorder = AudioRecorder()
    private let inserter = Inserter()
    private var processing: Task<Void, Never>?
    private var pillReset: Task<Void, Never>?
    private var maxLengthTask: Task<Void, Never>?
    private var startApp: NSRunningApplication?
    private var startTarget: Inserter.Target?
    private var showListeningTask: Task<Void, Never>?
    private var live: GeminiLiveSession?
    private var liveID = UUID()
    /// After a quota error, don't try the live engine again for a while.
    private var liveCooldownUntil = Date.distantPast
    private var polishTask: Task<Polished?, Never>?
    private var skipped = false
    private var skipText = ""

    private let settings = AppSettings.shared
    private var isRecording: Bool { recordingSince != nil }
    var isBusy: Bool { isRecording || processing != nil }

    private init() {
        recorder.onLevel = { [weak self] l in
            Task { @MainActor in self?.level = l }
        }
        recorder.onFailure = { [weak self] message in
            Task { @MainActor in self?.microphoneFailed(message) }
        }
        hotkeys.isBusy = { [weak self] in
            MainActor.assumeIsolated { self?.isBusy ?? false }
        }
        hotkeys.onEvent = { [weak self] e in self?.handle(e) }
        Task {
            await LocalLLM.shared.observe { s in Task { @MainActor in DictationController.shared.modelState = s } }
        }
    }

    func start() {
        hotkeys.pasteLastShortcut = settings.pasteShortcut
        hotkeys.trigger = settings.triggerKey
        hotkeys.start()
    }

    // MARK: Hotkey events

    private func handle(_ e: HotkeyMonitor.Event) {
        switch e {
        case .holdStart: beginRecording(handsFree: false)
        case .toggleStart: beginRecording(handsFree: true)
        case .discard: discardRecording()
        case .holdEnd, .toggleEnd: finishRecording()
        case .cancel: cancel()
        case .pasteLast: pasteLast()
        }
    }

    private func beginRecording(handsFree: Bool) {
        guard processing == nil else { return } // one dictation at a time
        pillReset?.cancel()
        startApp = NSWorkspace.shared.frontmostApplication
        do {
            if !isRecording {
                try recorder.start(deviceUID: settings.micUID)
                startLive()
            }
        } catch {
            hotkeys.reset()
            show(.message("Microphone error: \(error.localizedDescription)", isError: true), for: 4)
            return
        }
        recordingSince = recordingSince ?? Date()
        Task { await LocalLLM.shared.prewarm() } // load the model while you speak
        showListeningTask?.cancel()
        showListeningTask = Task {
            // Don't flash the pill for a quick tap (it may be half of a double-press).
            if !handsFree { try? await Task.sleep(for: .milliseconds(250)) }
            // Say "Listening" only once sound really arrives, so no words are lost while a headset connects.
            let deadline = Date().addingTimeInterval(6)
            while !recorder.hasAudio {
                guard !Task.isCancelled, isRecording else { return }
                if Date() > deadline {
                    microphoneFailed("No sound from \(micName)")
                    return
                }
                if Date().timeIntervalSince(recordingSince ?? Date()) > 0.25 { pill = .startingMic }
                try? await Task.sleep(for: .milliseconds(30))
            }
            guard !Task.isCancelled, isRecording else { return }
            pill = .listening(handsFree: handsFree)
            playSound(start: true)
        }
        maxLengthTask?.cancel()
        maxLengthTask = Task {
            try? await Task.sleep(for: .seconds(300)) // 5-minute cap (F1.5)
            guard !Task.isCancelled, isRecording else { return }
            hotkeys.reset()
            finishRecording()
        }
    }

    private var micName: String {
        AudioDevices.captureDevice(uid: settings.micUID)?.localizedName ?? "the microphone"
    }

    private func microphoneFailed(_ message: String) {
        guard isRecording else { return }
        hotkeys.reset()
        discardRecording()
        show(.message(message, isError: true), for: 5)
    }

    private func discardRecording() {
        showListeningTask?.cancel()
        maxLengthTask?.cancel()
        _ = recorder.stop()
        stopLive()
        recordingSince = nil
        switch pill {
        case .listening, .startingMic: pill = .idle
        default: break
        }
    }

    private func finishRecording() {
        showListeningTask?.cancel()
        maxLengthTask?.cancel()
        guard let since = recordingSince else { return }
        let samples = recorder.stop()
        recorder.setSampleSink(nil)
        let session = live
        live = nil // the session now belongs to this job; liveText stays on screen
        recordingSince = nil
        level = 0
        playSound(start: false)
        let audioSeconds = Date().timeIntervalSince(since)
        // Remember the exact text field now, so the result lands there even if the user switches away.
        let target = inserter.captureTarget()
        let app = target?.app ?? startApp
        processing = Task { [weak self] in
            await self?.process(samples: samples, audioSeconds: audioSeconds, app: app, paste: true, live: session,
                                target: target)
            self?.processing = nil
        }
    }

    func cancel() {
        showListeningTask?.cancel()
        maxLengthTask?.cancel()
        hotkeys.reset()
        stopLive()
        if isRecording {
            let samples = recorder.stop()
            recordingSince = nil
            if let trimmed = AudioRecorder.trimSilence(samples) {
                try? WAV.encode(trimmed).write(to: AppPaths.lastRecording) // kept for “Try again”
            }
        }
        processing?.cancel()
        processing = nil
        show(.message("Cancelled", isError: false), for: 1.2)
    }

    // MARK: Pipeline

    private func process(samples: [Float], audioSeconds: Double, app: NSRunningApplication?, paste: Bool,
                         live: GeminiLiveSession? = nil, target: Inserter.Target? = nil) async {
        guard let speech = AudioRecorder.trimSilence(samples) else {
            live?.cancel()
            liveText = ""
            if samples.contains(where: { $0 != 0 }) {
                show(.message("No speech heard", isError: false), for: 1.5)
            } else { // muted, or released before the mic was ready
                show(.message("No sound from \(micName)", isError: true), for: 4)
            }
            return
        }
        let wav = WAV.encode(speech)
        try? wav.write(to: AppPaths.lastRecording)
        await run(wav: wav, audioSeconds: audioSeconds, app: app, paste: paste, live: live, target: target)
    }

    /// Re-transcribe the last recording (Home → Last recording → Try again).
    func retryLastRecording() {
        guard processing == nil, let wav = try? Data(contentsOf: AppPaths.lastRecording) else { return }
        processing = Task { [weak self] in
            await self?.run(wav: wav, audioSeconds: Double(wav.count - 44) / 32000, app: nil, paste: false)
            self?.processing = nil
        }
    }

    var hasLastRecording: Bool { FileManager.default.fileExists(atPath: AppPaths.lastRecording.path) }

    // MARK: Live transcript (design: docs/superpowers/specs/2026-12-19-live-transcript-design.md)

    /// Live text only when Gemini is the first enabled engine, so audio goes nowhere new.
    private func startLive() {
        guard live == nil, Date() >= liveCooldownUntil,
              settings.providerOrder.first(where: { settings.enabledProviders.contains($0) }) == .gemini,
              let key = KeyVault.get(.gemini), !key.isEmpty else { return }
        let session = GeminiLiveSession(apiKey: key, vocabulary: PersonalStore.shared.dictionary.map(\.term))
        let id = UUID()
        liveID = id
        liveText = ""
        session.onText = { raw in
            Task { @MainActor in DictationController.shared.updateLive(raw, id: id) }
        }
        live = session
        session.start()
        recorder.setSampleSink { session.send(samples: $0) }
    }

    private func updateLive(_ raw: String, id: UUID) {
        guard id == liveID else { return } // a newer or cancelled dictation
        let style = PersonalStore.shared.style
        liveText = PrePass(dictionary: PersonalStore.shared.dictionary, keepBanglaFillers: style.keepBanglaFillers).run(raw)
    }

    private func stopLive() {
        recorder.setSampleSink(nil)
        live?.cancel()
        live = nil
        liveID = UUID()
        liveText = ""
    }

    /// Pill "Skip": paste the text on screen now and drop the polishing.
    func skipPolishing() {
        guard pill == .polishing, polishTask != nil, !liveText.trimmed.isEmpty else { return }
        skipped = true
        skipText = liveText
        polishTask?.cancel()
    }

    /// While live text is on screen every waiting stage shows "Polishing…" with Skip.
    private func waiting(_ stage: PillState) {
        pill = liveText.trimmed.isEmpty ? stage : .polishing
    }

    // MARK: Pipeline

    private struct Polished {
        var stt: ProviderChain.Output
        var sttSeconds: Double
        var refined: Refiner.Result
    }

    private func run(wav: Data, audioSeconds: Double, app: NSRunningApplication?, paste: Bool,
                     live: GeminiLiveSession? = nil, target: Inserter.Target? = nil) async {
        let job = UUID()
        skipped = false
        let polish = Task { await self.polish(wav: wav, app: app, live: live) }
        polishTask = polish
        let result = await withTaskCancellationHandler { await polish.value } onCancel: { polish.cancel() }
        polishTask = nil
        if Task.isCancelled { liveText = ""; return }

        // Skip → the shown live text, as is. Otherwise the polished text.
        let entryRaw, entryPre, final, note: String
        var provider = ProviderID.gemini
        var sttSeconds = 0.0, refineSeconds = 0.0, usedModel = false
        if skipped {
            (entryRaw, entryPre, final, note) = (skipText, skipText, skipText, "skipped polishing")
        } else if let r = result {
            (entryRaw, entryPre, final) = (r.stt.text, r.refined.prePass, r.refined.final)
            note = ([r.stt.note, r.refined.note].compactMap { $0 } + r.stt.errors).joined(separator: " · ")
            provider = r.stt.provider
            (sttSeconds, refineSeconds, usedModel) = (r.sttSeconds, r.refined.seconds, r.refined.usedModel)
        } else {
            liveText = "" // polish() already showed the error
            return
        }
        liveText = ""

        // 3. Paste (or hold for ⌃⌥V)
        lastResult = final
        lastResultPasted = false
        var pasted = false
        if paste {
            pill = .pasting
            switch await inserter.insert(final, job: job, target: target) {
            case .pasted:
                pasted = true
                lastResultPasted = true
                show(.done, for: 0.6)
            case .notPasted(let reason):
                show(.notPasted(reason), for: 6)
            }
        } else {
            show(.notPasted("ready"), for: 6)
        }
        // "Copy to system clipboard" mode: every result also goes on the clipboard. Default: never.
        if settings.clipboardMode == .copyToClipboard { Inserter.copyToClipboard(final) }

        HistoryStore.shared.add(HistoryEntry(
            appName: app?.localizedName, raw: entryRaw, prePass: entryPre, final: final,
            provider: provider, pasted: pasted, note: note,
            audioSeconds: audioSeconds, sttSeconds: sttSeconds, refineSeconds: refineSeconds,
            usedModel: usedModel))
    }

    /// Speech → raw text (live final, else the engine chain) → refined text. Nil when it failed or was cancelled.
    private func polish(wav: Data, app: NSRunningApplication?, live: GeminiLiveSession?) async -> Polished? {
        let personal = PersonalStore.shared
        let t0 = Date()

        // 1. Speech → raw text: the live engine's final text, if it arrived; else the batch chain.
        var stt: ProviderChain.Output?
        var liveNote: String?
        if let live {
            waiting(.transcribing)
            if let text = await live.finish(), !text.trimmed.isEmpty {
                stt = ProviderChain.Output(text: text, provider: .gemini, errors: [], note: "Gemini Live ✓")
            } else if !Task.isCancelled {
                let why = live.failure ?? "no final text in time"
                liveNote = "Live failed (\(String(why.prefix(60)))) → batch"
                if why.localizedCaseInsensitiveContains("quota") { liveCooldownUntil = Date().addingTimeInterval(3600) }
            }
        }
        if Task.isCancelled { return nil }
        if stt == nil {
            waiting(.transcribing)
            let options = SpeechOptions(vocabulary: personal.dictionary.map(\.term))
            do {
                var out = try await makeChain().transcribe(wav: wav, options: options)
                if let liveNote { out.note = [liveNote, out.note].compactMap { $0 }.joined(separator: " · ") }
                stt = out
            } catch {
                if Task.isCancelled { return nil }
                log.error("STT failed: \(error.localizedDescription, privacy: .public)")
                show(.message("Couldn't transcribe — Home › Try again", isError: true), for: 5)
                return nil
            }
        }
        guard var stt, !Task.isCancelled else { return nil }

        // 1b. Short dictation with words still in Bengali letters: they may be English the engine
        //     spelled in Bengali ("গো এডেড"). Let Flash-Lite listen to the audio again.
        if let rechecked = await recheckShort(stt, wav: wav) { stt = rechecked }
        if Task.isCancelled { return nil }
        let sttSeconds = Date().timeIntervalSince(t0)

        // 2. Raw text → refined text
        var style = personal.style
        if let bundle = app?.bundleIdentifier, settings.rawModeApps.contains(bundle) { style.cleanup = .off }
        let refiner = Refiner(style: style, dictionary: personal.dictionary,
                              corrections: personal.corrections, timeout: settings.refineTimeout)
        if refiner.willUseModel(stt.text) { waiting(.refining) }
        let refined = await refiner.refine(stt.text)
        if Task.isCancelled { return nil }
        return Polished(stt: stt, sttSeconds: sttSeconds, refined: refined)
    }

    /// Dictations this short have no context, so a Bengali-script word could be English or Bangla
    /// ("নো", "দুই"). The text alone can't tell; the audio can. Max ~1 extra Gemini call, 3 s cap.
    static let shortRecheckMaxWords = 4

    private func recheckShort(_ stt: ProviderChain.Output, wav: Data) async -> ProviderChain.Output? {
        guard stt.provider == .gemini, !(stt.note ?? "").contains("Flash-Lite"),
              settings.enabledProviders.contains(.gemini), let key = KeyVault.get(.gemini) else { return nil }
        let personal = PersonalStore.shared
        let pre = PrePass(dictionary: personal.dictionary, keepBanglaFillers: personal.style.keepBanglaFillers).run(stt.text)
        guard ScriptStats.wordCount(pre) <= Self.shortRecheckMaxWords,
              pre.unicodeScalars.contains(where: { (0x0980...0x09FF).contains($0.value) }) else { return nil }

        let vocab = personal.dictionary.map(\.term)
        let flash: String? = await withTaskGroup(of: String?.self) { group in
            group.addTask { try? await CodeSwitch.flashTranscribe(wav: wav, apiKey: key, vocabulary: vocab) }
            group.addTask { try? await Task.sleep(for: .seconds(3)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        var out = stt
        guard let flash else {
            out.note = [stt.note, "short recheck: no answer"].compactMap { $0 }.joined(separator: " · ")
            return out
        }
        switch await CodeSwitch.check(flash: flash, reference: stt.text, knownTerms: vocab) {
        case .accept(let text):
            out.text = text
            out.note = [stt.note, "short recheck ✓"].compactMap { $0 }.joined(separator: " · ")
        case .reject(let why):
            out.note = [stt.note, "short recheck rejected (\(why))"].compactMap { $0 }.joined(separator: " · ")
        }
        return out
    }

    private func makeChain() -> ProviderChain {
        let providers: [any SpeechProvider] = settings.providerOrder.compactMap { id in
            guard settings.enabledProviders.contains(id) else { return nil }
            switch id {
            case .gemini: return KeyVault.get(.gemini).map { GeminiTranscriber(apiKey: $0) }
            case .elevenlabs: return KeyVault.get(.elevenlabs).map { ElevenLabsTranscriber(apiKey: $0) }
            case .apple: return AppleTranscriber(localeID: settings.appleLocale)
            }
        }
        return ProviderChain(providers: providers)
    }

    // MARK: Paste last / copy last

    /// The newest result from History (falls back to memory if History is turned off).
    var latestResult: String? { HistoryStore.shared.entries.first?.final ?? lastResult }

    func pasteLast() {
        guard let text = latestResult else {
            show(.message("Nothing to paste yet", isError: false), for: 1.5)
            return
        }
        Task {
            if case .notPasted(let why) = await inserter.pasteNow(text) {
                show(.message("Can't paste: \(why)", isError: true), for: 3)
            } else {
                show(.done, for: 0.6)
            }
        }
    }

    func copyLast() {
        guard let text = latestResult else { return }
        Inserter.copyToClipboard(text)
        show(.message("Copied", isError: false), for: 1)
    }

    // MARK: Pill helpers

    private func show(_ state: PillState, for seconds: Double) {
        pill = state
        pillReset?.cancel()
        pillReset = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            if pill == state { pill = .idle }
        }
    }

    private func playSound(start: Bool) {
        guard settings.sounds else { return }
        let s = NSSound(named: start ? "Tink" : "Pop")
        s?.volume = 0.25
        s?.play()
    }
}
