import AVFoundation
import Combine
import SwiftUI

private func pageHeader(_ title: String, _ subtitle: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Text(title).font(Theme.display(34))
        Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.secondary)
    }
}

// MARK: - Dictionary

struct DictionaryPage: View {
    @State private var store = PersonalStore.shared
    @State private var term = ""
    @State private var heard = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            pageHeader("Dictionary", "Names and words Kothon should always spell your way. Sent to the speech engine as hints, and fixed after transcription.")
            Card {
                HStack(spacing: 10) {
                    TextField("Word or name (e.g. Kothon)", text: $term).textFieldStyle(.roundedBorder)
                    TextField("Often heard as (optional, e.g. কথন)", text: $heard).textFieldStyle(.roundedBorder)
                    Button("Add") { add() }.buttonStyle(PillButtonStyle(prominent: true)).disabled(term.trimmed.isEmpty)
                }
            }
            VStack(spacing: 0) {
                ForEach(store.dictionary) { e in
                    HStack {
                        if e.auto { Text("✨").help("Learned from your edits") }
                        Text(e.term).font(.system(size: 14, weight: .medium))
                        if let h = e.heard, !h.isEmpty {
                            Image(systemName: "arrow.left").font(.system(size: 10)).foregroundStyle(Theme.tertiary)
                            Text(h).foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        Button { store.dictionary.removeAll { $0.id == e.id } } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain).foregroundStyle(Theme.tertiary)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    if e.id != store.dictionary.last?.id { Divider().overlay(Theme.stroke) }
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke))
        }
    }

    private func add() {
        let t = term.trimmed, h = heard.trimmed
        guard !t.isEmpty else { return }
        store.dictionary.insert(DictionaryEntry(term: t, heard: h.isEmpty ? nil : h), at: 0)
        term = ""
        heard = ""
    }
}

// MARK: - Style

struct StylePage: View {
    @State private var store = PersonalStore.shared
    @State private var sample = "um so আমি আমি কালকে uh client এর সাথে meeting এ বলছিলাম যে landing page টা আরো clean করা দরকার"
    @State private var preview: Refiner.Result?
    @State private var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            pageHeader("Style", "How Kothon cleans up what you say. It edits — it never writes new content.")
            Card {
                VStack(spacing: 0) {
                    SettingRow(title: "Tone", subtitle: "Casual for chats, professional for email.") {
                        Picker("", selection: $store.style.tone) {
                            ForEach(Tone.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                        }.pickerStyle(.segmented).frame(width: 260)
                    }
                    Divider().overlay(Theme.stroke)
                    SettingRow(title: "Cleanup", subtitle: "Off = raw transcript. Light = fillers & punctuation. Standard = also grammar.") {
                        Picker("", selection: $store.style.cleanup) {
                            ForEach(CleanupLevel.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                        }.pickerStyle(.segmented).frame(width: 260)
                    }
                    Divider().overlay(Theme.stroke)
                    SettingRow(title: "Bangla in Bengali script", subtitle: "Off writes Bangla in Latin letters (Banglish). English always stays English.") {
                        Toggle("", isOn: Binding(get: { !store.style.banglish }, set: { store.style.banglish = !$0 })).toggleStyle(.switch)
                    }
                    Divider().overlay(Theme.stroke)
                    SettingRow(title: "Keep মানে / আসলে / তো", subtitle: "When off, Kothon removes them only when they're obvious fillers.") {
                        Toggle("", isOn: $store.style.keepBanglaFillers).toggleStyle(.switch)
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Notes for Kothon").font(.system(size: 13, weight: .medium))
                    Text("Anything Kothon should know about how you write, e.g. “Write ‘ok’ not ‘okay’.”")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    TextEditor(text: $store.style.notes).font(.system(size: 13)).frame(height: 70)
                        .scrollContentBackground(.hidden).padding(6)
                        .background(Theme.cardHover, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Try it").font(.system(size: 13, weight: .medium))
                    TextField("Type something the way you'd say it", text: $sample, axis: .vertical)
                        .textFieldStyle(.roundedBorder).font(Theme.reading)
                    HStack {
                        Button(running ? "Refining…" : "Preview") { runPreview() }
                            .buttonStyle(PillButtonStyle(prominent: true)).disabled(running)
                        if let p = preview {
                            Text(p.note).font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                        }
                    }
                    if let p = preview {
                        Text(p.final).font(Theme.reading).lineSpacing(4).textSelection(.enabled)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.cardHover, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }

    private func runPreview() {
        running = true
        let refiner = Refiner(style: store.style, dictionary: store.dictionary, corrections: store.corrections, timeout: 60)
        Task {
            preview = await refiner.refine(sample)
            running = false
        }
    }
}

// MARK: - Engines

struct EnginesPage: View {
    @State private var settings = AppSettings.shared
    @State private var c = DictationController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            pageHeader("Engines", "Speech engines are tried in order; if one fails, the next one runs automatically.")
            VStack(spacing: 10) {
                ForEach(Array(settings.providerOrder.enumerated()), id: \.element) { i, id in
                    ProviderCard(id: id, index: i, count: settings.providerOrder.count) { dir in
                        var order = settings.providerOrder
                        let j = i + dir
                        guard order.indices.contains(j) else { return }
                        order.swapAt(i, j)
                        settings.providerOrder = order
                    }
                }
            }
            Text("REFINEMENT MODEL").font(.system(size: 11, weight: .semibold)).kerning(0.8).foregroundStyle(Theme.secondary)
            Card {
                SettingRow(title: LocalLLM.modelLabel,
                           subtitle: "Runs on this Mac (Apple Silicon GPU). Text never leaves your Mac. Fixes spelling, grammar and small wording issues in English; Bangla is left as spoken. ~1.6 GB download, ~2 GB memory while loaded; unloads after 10 minutes idle.") {
                    switch c.modelState {
                    case .ready: Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.success)
                    case .downloading(let f): ProgressView(value: f).frame(width: 120)
                    case .loading: ProgressView().controlSize(.small)
                    case .failed(let e):
                        Button("Retry") { Task { await LocalLLM.shared.prewarm() } }.buttonStyle(PillButtonStyle(prominent: true)).help(e)
                    case .notLoaded:
                        Button(LocalLLM.isDownloaded ? "Load" : "Download") {
                            Task { await LocalLLM.shared.prewarm() }
                        }.buttonStyle(PillButtonStyle(prominent: true))
                    }
                }
            }
        }
    }
}

struct ProviderCard: View {
    let id: ProviderID
    let index: Int
    let count: Int
    var move: (Int) -> Void
    @State private var settings = AppSettings.shared
    @State private var key = ""
    @State private var hasKey = false
    @State private var masked: String?
    @State private var replacing = false
    @State private var justSaved = false
    @State private var saveError: String?
    @State private var testResult: String?
    @State private var testing = false

    /// Shown once a key is in the Keychain: a clear "saved" badge instead of an empty field.
    private var savedKeyRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
                Text(justSaved ? "Key saved" : "API key saved").font(.system(size: 13, weight: .semibold))
                if let masked {
                    Text(masked).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 4)
                Text("in Keychain").font(.system(size: 11)).foregroundStyle(Theme.tertiary)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Theme.success.opacity(justSaved ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.success.opacity(0.45), lineWidth: 1))
            Button("Replace") { saveError = nil; withAnimation(.easeOut(duration: 0.15)) { replacing = true } }
                .buttonStyle(PillButtonStyle())
            Button("Remove") {
                KeyVault.set(id, nil)
                refreshKeyState()
                testResult = nil
            }.buttonStyle(PillButtonStyle())
        }
        .transition(.opacity)
    }

    private var keyEntryRow: some View {
        HStack(spacing: 8) {
            SecureField(replacing ? "Paste the new API key" : "Paste API key", text: $key)
                .textFieldStyle(.roundedBorder)
                .onSubmit { saveKey() }
            Button("Save") { saveKey() }
                .buttonStyle(PillButtonStyle(prominent: true)).disabled(key.trimmed.isEmpty)
            if replacing {
                Button("Cancel") { key = ""; saveError = nil; withAnimation(.easeOut(duration: 0.15)) { replacing = false } }
                    .buttonStyle(PillButtonStyle())
            }
            if let url = id.keyURL { Link("Get a free key ↗", destination: url).font(.system(size: 12)) }
        }
        .transition(.opacity)
    }

    private func saveKey() {
        guard !key.trimmed.isEmpty else { return }
        let ok = KeyVault.set(id, key)
        key = ""
        refreshKeyState()
        guard ok, hasKey else {
            saveError = "Couldn't save the key to the Keychain. Try again."
            return
        }
        saveError = nil
        testResult = nil
        withAnimation(.easeOut(duration: 0.2)) { replacing = false; justSaved = true }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation(.easeOut(duration: 0.4)) { justSaved = false }
        }
    }

    private func refreshKeyState() {
        hasKey = KeyVault.has(id)
        masked = KeyVault.masked(id)
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("\(index + 1)").font(Theme.display(20)).foregroundStyle(Theme.accent).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(id.name).font(.system(size: 14, weight: .semibold))
                            if id.needsKey { StatusDot(ok: hasKey) }
                        }
                        Text(id.summary).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    VStack(spacing: 2) {
                        Button { move(-1) } label: { Image(systemName: "chevron.up") }.disabled(index == 0)
                        Button { move(1) } label: { Image(systemName: "chevron.down") }.disabled(index == count - 1)
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.secondary)
                    Toggle("", isOn: Binding(
                        get: { settings.enabledProviders.contains(id) },
                        set: { on in if on { settings.enabledProviders.insert(id) } else { settings.enabledProviders.remove(id) } }))
                        .toggleStyle(.switch).labelsHidden()
                }
                Text(id.privacyNote).font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                if id.needsKey {
                    if hasKey && !replacing {
                        savedKeyRow
                    } else {
                        keyEntryRow
                    }
                    if let saveError {
                        Text(saveError).font(.system(size: 12)).foregroundStyle(Theme.danger)
                    }
                } else {
                    HStack {
                        Text("Language").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        Picker("", selection: $settings.appleLocale) {
                            Text("Bangla (bn-IN)").tag("bn-IN")
                            Text("Indian multilingual (mul-IN)").tag("mul-IN")
                            Text("English (en-US)").tag("en-US")
                        }.frame(width: 240)
                    }
                }
                HStack {
                    Button(testing ? "Testing…" : "Test") { test() }.buttonStyle(PillButtonStyle()).disabled(testing || (id.needsKey && !hasKey))
                    if let testResult { Text(testResult).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(2) }
                }
            }
        }
        .onAppear { refreshKeyState() }
    }

    /// Records 3 s from the mic and transcribes it with just this provider.
    private func test() {
        testing = true
        testResult = "Speak now (3 s)…"
        Task {
            let rec = AudioRecorder()
            do {
                try rec.start(deviceUID: settings.micUID)
                try await Task.sleep(for: .seconds(3))
                let samples = rec.stop()
                testResult = "Transcribing…"
                let wav = WAV.encode(samples)
                let provider: any SpeechProvider = switch id {
                case .gemini: GeminiTranscriber(apiKey: KeyVault.get(.gemini) ?? "")
                case .elevenlabs: ElevenLabsTranscriber(apiKey: KeyVault.get(.elevenlabs) ?? "")
                case .apple: AppleTranscriber(localeID: settings.appleLocale)
                }
                let t0 = Date()
                let text = try await provider.transcribe(wav: wav, options: SpeechOptions(vocabulary: PersonalStore.shared.dictionary.map(\.term)))
                testResult = String(format: "✓ %.1fs — %@", Date().timeIntervalSince(t0), text.isEmpty ? "(silence)" : text)
            } catch {
                _ = rec.stop()
                testResult = "✗ \(error.localizedDescription)"
            }
            testing = false
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var s = AppSettings.shared
    @State private var launchAtLogin = AppSettings.shared.launchAtLogin
    @State private var mics = AudioDevices.inputs()
    @State private var micTest = MicTest()
    @State private var confirmClear = false
    @State private var updates = UpdateChecker.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Settings").font(Theme.display(26))
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }
            .padding(24)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    group("Recording") {
                        SettingRow(title: "Recording key",
                                   subtitle: "Hold \(s.triggerKey.name) to talk; release to finish. Double-press for hands-free; double-press again to finish. Esc cancels."
                                       + (s.triggerKey.note.map { "\n" + $0 } ?? "")) {
                            Picker("", selection: $s.triggerKey) {
                                ForEach(TriggerKey.allCases) { Text($0.name).tag($0) }
                            }
                            .frame(width: 230)
                            .onChange(of: s.triggerKey) { _, v in DictationController.shared.hotkeys.trigger = v }
                        }
                        SettingRow(title: "Paste last result", subtitle: "Pastes the latest dictation again — useful when it couldn't be pasted.") {
                            Picker("", selection: $s.pasteShortcut) {
                                ForEach(PasteShortcut.allCases) { Text($0.label).tag($0) }
                            }
                            .frame(width: 230)
                            .onChange(of: s.pasteShortcut) { _, v in DictationController.shared.hotkeys.pasteLastShortcut = v }
                        }
                        SettingRow(title: "Microphone") {
                            Picker("", selection: $s.micUID) {
                                Text("System default").tag(String?.none)
                                ForEach(mics) { Text($0.name).tag(String?.some($0.uid)) }
                                if let uid = s.micUID, !mics.contains(where: { $0.uid == uid }) {
                                    Text("Not connected (using default)").tag(String?.some(uid))
                                }
                            }
                            .frame(width: 230)
                            .onChange(of: s.micUID) { _, uid in
                                if micTest.isRunning { micTest.start(deviceUID: uid) }
                            }
                        }
                        MicTestRow(test: micTest, deviceUID: s.micUID)
                        SettingRow(title: "Sounds", subtitle: "Soft start/stop sounds.") { Toggle("", isOn: $s.sounds).toggleStyle(.switch) }
                    }
                    group("Pasting") {
                        SettingRow(title: "Clipboard", subtitle: s.clipboardMode == .historyOnly
                                   ? "Your clipboard is never touched. Results stay in History; \(s.pasteShortcut.short) pastes the latest one."
                                   : "Every result is also copied to the system clipboard (replacing what was there).") {
                            Picker("", selection: $s.clipboardMode) {
                                ForEach(ClipboardMode.allCases, id: \.self) { Text($0.title).tag($0) }
                            }.frame(width: 230)
                        }
                        SettingRow(title: "Refinement time limit", subtitle: "If the model takes longer, the rule-cleaned text is pasted instead.") {
                            Picker("", selection: $s.refineTimeout) {
                                ForEach([3.0, 6, 10, 20], id: \.self) { Text("\(Int($0)) s").tag($0) }
                            }.frame(width: 90)
                        }
                    }
                    group("App") {
                        SettingRow(title: "Launch at login") {
                            Toggle("", isOn: $launchAtLogin).toggleStyle(.switch)
                                .onChange(of: launchAtLogin) { _, v in s.launchAtLogin = v }
                        }
                        SettingRow(title: "Show in Dock") {
                            Toggle("", isOn: $s.showInDock).toggleStyle(.switch)
                                .onChange(of: s.showInDock) { _, v in NSApp.setActivationPolicy(v ? .regular : .accessory) }
                        }
                        SettingRow(title: "Show pill when idle", subtitle: "A small bar at the bottom of the screen.") {
                            Toggle("", isOn: $s.showPillWhenIdle).toggleStyle(.switch)
                        }
                        SettingRow(title: "Check for updates", subtitle: updateStatus) {
                            HStack(spacing: 12) {
                                Button("Check now") { Task { await updates.check() } }
                                    .buttonStyle(PillButtonStyle()).disabled(updates.state == .checking)
                                Toggle("", isOn: $s.checkForUpdates).toggleStyle(.switch)
                            }
                        }
                    }
                    group("Privacy & data") {
                        SettingRow(title: "Keep history", subtitle: "Stored only on this Mac.") {
                            Picker("", selection: $s.historyDays) {
                                Text("Don't keep").tag(-1)
                                Text("7 days").tag(7)
                                Text("30 days").tag(30)
                                Text("Forever").tag(0)
                            }.frame(width: 130)
                        }
                        SettingRow(title: "Delete all history and learned corrections") {
                            Button("Delete…") { confirmClear = true }.buttonStyle(PillButtonStyle())
                        }
                        SettingRow(title: "Data folder") {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([AppPaths.support]) }
                                .buttonStyle(PillButtonStyle())
                        }
                    }
                    group("Permissions") {
                        SettingRow(title: "Accessibility", subtitle: "Needed for the recording key and pasting.") {
                            HStack {
                                StatusDot(ok: Inserter.hasAccessibility)
                                Button("Open") { Inserter.requestAccessibility() }.buttonStyle(PillButtonStyle())
                            }
                        }
                        SettingRow(title: "Microphone") {
                            StatusDot(ok: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
        .frame(width: 620, height: 640)
        .background(Theme.panel)
        .onDisappear { micTest.stop() }
        // Headphones plugged in or out while Settings is open.
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)
            .merge(with: NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification))
            .receive(on: DispatchQueue.main)) { _ in mics = AudioDevices.inputs() }
        .confirmationDialog("Delete all history and learned corrections? This can't be undone.", isPresented: $confirmClear) {
            Button("Delete", role: .destructive) {
                HistoryStore.shared.deleteAll()
                PersonalStore.shared.clearCorrections()
            }
        }
    }

    private var updateStatus: String {
        switch updates.state {
        case .idle: "Asks GitHub once a day. You have \(updates.currentVersion)."
        case .checking: "Checking…"
        case .upToDate: "You have the latest version (\(updates.currentVersion))."
        case .available(let r): "Version \(r.version) is available. Download it from Home."
        case .failed: "Couldn't reach GitHub. Try again later."
        }
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).kerning(0.8).foregroundStyle(Theme.secondary)
            Card(padding: 14) { VStack(spacing: 0) { content() } }
        }
    }
}

/// "Test microphone": a live level meter that runs only after a click, so nothing looks like it's always listening.
struct MicTestRow: View {
    var test: MicTest
    var deviceUID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingRow(title: "Test microphone", subtitle: "Check that Kothon can hear you. Nothing is saved or sent.") {
                Button(test.isRunning ? "Stop" : "Test") {
                    if test.isRunning { test.stop() } else { test.start(deviceUID: deviceUID) }
                }
                .buttonStyle(PillButtonStyle(prominent: test.isRunning))
            }
            if test.isRunning || test.status != .idle {
                VStack(alignment: .leading, spacing: 10) {
                    if test.isRunning {
                        HStack(spacing: 12) {
                            Text("Input level").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            LevelMeter(test: test)
                        }
                        .padding(.vertical, 4)
                        .accessibilityHidden(true)
                    }
                    message.font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.bottom, 12)
            }
        }
        .onChange(of: deviceUID) { if !test.isRunning { test.reset() } }
    }

    @ViewBuilder private var message: some View {
        switch test.status {
        case .idle: EmptyView()
        case .connecting: Text("Connecting to \(test.micName)…").foregroundStyle(Theme.secondary)
        case .waitingForVoice: Text("Say something…").foregroundStyle(Theme.text)
        case .heard:
            Label("Kothon can hear you through \(test.micName).", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.success)
        case .quiet:
            Text("\(test.micName) is on, but too quiet to hear you. Speak up, or raise its input volume in System Settings › Sound.")
                .foregroundStyle(Theme.accent)
        case .noSound:
            Text("No sound from \(test.micName). Check that it isn't muted, or choose another microphone above.")
                .foregroundStyle(Theme.danger)
        case .failed(let why): Text(why).foregroundStyle(Theme.danger)
        }
    }
}

/// Input level as a row of segments that fill from left to right: empty in silence, nearly full in clear speech.
struct LevelMeter: View {
    /// Read inside the timeline, so a new level redraws only the meter and not the whole row.
    var test: MicTest
    private static let segments = 15
    @State private var smoother = Smoother()

    var body: some View {
        // Redrawn on every screen refresh, so it glides between the 25 level updates per second.
        TimelineView(.animation) { timeline in
            let shown = smoother.value(at: timeline.date, target: Self.fraction(test.level))
            Canvas { context, size in
                let filled = shown * Double(Self.segments)
                let gap = 5.0
                let width = (size.width - gap * Double(Self.segments - 1)) / Double(Self.segments)
                for i in 0 ..< Self.segments {
                    let rect = CGRect(x: Double(i) * (width + gap), y: 0, width: width, height: size.height)
                    let pill = Path(roundedRect: rect, cornerRadius: size.height / 2)
                    context.fill(pill, with: .color(Theme.text.opacity(0.13)))
                    // The segment at the edge fades in and out instead of snapping.
                    let on = min(1, max(0, filled - Double(i)))
                    if on > 0 { context.fill(pill, with: .color(Theme.success.opacity(on))) }
                }
            }
        }
        .frame(height: 10)
    }

    /// Loudness on a decibel scale, as we hear it: −50 dB (a quiet room) → 0, −22 dB (clear speech) → 1.
    static func fraction(_ level: Float) -> Double {
        let rms = Double(level / AudioRecorder.levelGain)
        guard rms > 0 else { return 0 }
        return min(1, max(0, (20 * log10(rms) + 50) / 28))
    }

    /// Rises quickly with the voice and falls back gently. Two steps of easing, so it never jerks.
    @MainActor private final class Smoother {
        private var eased = 0.0
        private var shown = 0.0
        private var last: Date?

        func value(at now: Date, target: Double) -> Double {
            let dt = min(0.1, max(0, now.timeIntervalSince(last ?? now)))
            last = now
            eased += (target - eased) * (1 - exp(-dt / (target > eased ? 0.04 : 0.16)))
            shown += (eased - shown) * (1 - exp(-dt / 0.04))
            return shown
        }
    }
}
