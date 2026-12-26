import AVFoundation
import SwiftUI

enum HubPage: String, CaseIterable, Identifiable {
    case home, dictionary, style, engines
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var icon: String {
        switch self {
        case .home: "house"
        case .dictionary: "character.book.closed"
        case .style: "textformat"
        case .engines: "waveform"
        }
    }
}

struct HubView: View {
    // `-hubPage engines` / `-hubSettings YES` launch arguments open a page directly (for testing).
    @State private var page: HubPage = HubPage(rawValue: UserDefaults.standard.string(forKey: "hubPage") ?? "") ?? .home
    @State private var showSettings = UserDefaults.standard.bool(forKey: "hubSettings")

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            ZStack {
                Theme.panel
                ScrollView {
                    Group {
                        switch page {
                        case .home: HomePage()
                        case .dictionary: DictionaryPage()
                        case .style: StylePage()
                        case .engines: EnginesPage()
                        }
                    }
                    .frame(maxWidth: 760)
                    .padding(.horizontal, 40).padding(.vertical, 36)
                    .frame(maxWidth: .infinity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.stroke))
            .padding([.top, .trailing, .bottom], 10)
        }
        .background(Theme.window)
        .foregroundStyle(Theme.text)
        .sheet(isPresented: $showSettings) { SettingsView() }
        .onReceive(NotificationCenter.default.publisher(for: .kothonOpenSettings)) { _ in showSettings = true }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                KothonMark().frame(width: 30, height: 30)
                Text("Kothon").font(Theme.display(22))
            }
            .padding(.leading, 10).padding(.top, 34).padding(.bottom, 22)

            ForEach(HubPage.allCases) { p in
                SidebarItem(title: p.title, icon: p.icon, selected: page == p) { page = p }
            }
            Spacer()
            SidebarItem(title: "Settings", icon: "gearshape", selected: false) { showSettings = true }
            Text("v\(UpdateChecker.shared.currentVersion) · Qwen3.5 2B").font(.system(size: 10)).foregroundStyle(Theme.tertiary)
                .padding(.leading, 12).padding(.top, 6).padding(.bottom, 14)
        }
        .padding(.horizontal, 10)
        .frame(width: 210)
    }
}

struct SidebarItem: View {
    var title: String
    var icon: String
    var selected: Bool
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18)
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                Spacer()
            }
            .padding(.horizontal, 10).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? Theme.card : (hover ? Theme.card.opacity(0.5) : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Kothon's mark: the app icon artwork (holographic speech bubble with ক).
struct KothonMark: View {
    var body: some View {
        Image(nsImage: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage).resizable().interpolation(.high).scaledToFit().scaleEffect(1.25)
    }
}

extension Notification.Name {
    static let kothonOpenSettings = Notification.Name("kothonOpenSettings")
}

// MARK: - Home

struct HomePage: View {
    @State private var history = HistoryStore.shared
    @State private var c = DictationController.shared
    @State private var search = ""
    @State private var player: AVAudioPlayer?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(greeting).font(Theme.display(34))
            UpdateCard()
            SetupChecklist()
            HStack(alignment: .top, spacing: 14) {
                lastRecordingCard
                statsCard.frame(width: 220)
            }
            HStack {
                Text("HISTORY").font(.system(size: 11, weight: .semibold)).kerning(0.8).foregroundStyle(Theme.secondary)
                Spacer()
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).frame(width: 200)
            }
            if filtered.isEmpty {
                Card {
                    Text(history.entries.isEmpty
                         ? "Hold \(AppSettings.shared.triggerKey.name) and speak. Your dictations will appear here."
                         : "No matches.")
                        .foregroundStyle(Theme.secondary)
                }
            }
            ForEach(groupedDays, id: \.0) { day, items in
                Text(day.uppercased()).font(.system(size: 11, weight: .semibold)).kerning(0.8)
                    .foregroundStyle(Theme.tertiary).padding(.top, 4)
                VStack(spacing: 0) {
                    ForEach(items) { e in
                        HistoryRow(entry: e)
                        if e.id != items.last?.id { Divider().overlay(Theme.stroke) }
                    }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke))
            }
        }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"
    }

    private var filtered: [HistoryEntry] {
        search.isEmpty ? history.entries
            : history.entries.filter { $0.final.localizedCaseInsensitiveContains(search) || $0.raw.localizedCaseInsensitiveContains(search) }
    }

    private var groupedDays: [(String, [HistoryEntry])] {
        let f = DateFormatter()
        f.dateStyle = .medium
        var out: [(String, [HistoryEntry])] = []
        for e in filtered {
            let key = Calendar.current.isDateInToday(e.date) ? "Today"
                : Calendar.current.isDateInYesterday(e.date) ? "Yesterday" : f.string(from: e.date)
            if out.last?.0 == key { out[out.count - 1].1.append(e) } else { out.append((key, [e])) }
        }
        return out
    }

    private var lastRecordingCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("Last recording").font(.system(size: 13, weight: .semibold))
                Text(c.hasLastRecording
                     ? "Kept on this Mac so you can re-run it if a provider failed."
                     : "Nothing recorded yet.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                HStack {
                    Button { play() } label: { Label("Play", systemImage: "play.fill") }
                    Button { c.retryLastRecording() } label: { Label("Try again", systemImage: "arrow.clockwise") }
                    Button { c.copyLast() } label: { Label("Copy last", systemImage: "doc.on.doc") }
                        .disabled(c.latestResult == nil)
                }
                .buttonStyle(PillButtonStyle())
                .disabled(!c.hasLastRecording)
            }
        }
    }

    private var statsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                stat(history.wordsToday, "words today")
                stat(history.wordsTotal, "total words")
                stat(history.wordsPerMinute, "words / minute")
            }
        }
    }

    private func stat(_ n: Int, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(n.formatted()).font(Theme.display(24))
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
    }

    private func play() {
        player = try? AVAudioPlayer(contentsOf: AppPaths.lastRecording)
        player?.play()
    }
}

struct HistoryRow: View {
    /// One line telling the user what the edit taught Kothon.
    static func describe(_ l: PersonalStore.Lesson) -> String {
        var parts: [String] = []
        if !l.learned.isEmpty { parts.append("✨ Learned: " + l.learned.joined(separator: ", ")) }
        if !l.waiting.isEmpty { parts.append("Noted: " + l.waiting.joined(separator: ", ") + " — applied after the same fix twice") }
        return parts.isEmpty ? "Saved as an example for the clean-up model." : parts.joined(separator: " · ")
    }


    let entry: HistoryEntry
    @State private var hover = false
    @State private var editing = false
    @State private var showRaw = false
    @State private var draft = ""
    @State private var lesson: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 14) {
                Text(entry.date.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11)).foregroundStyle(Theme.tertiary).frame(width: 58, alignment: .leading)
                    .padding(.top, 2)
                if editing {
                    TextEditor(text: $draft).font(Theme.reading).frame(minHeight: 60)
                        .scrollContentBackground(.hidden).padding(4)
                        .background(Theme.cardHover, in: RoundedRectangle(cornerRadius: 8))
                } else {
                    Text(entry.final).font(Theme.reading).lineSpacing(4).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if hover && !editing {
                    HStack(spacing: 4) {
                        RowIconButton(icon: "doc.on.doc", help: "Copy", doneIcon: "checkmark", doneLabel: "Copied") {
                            Inserter.copyToClipboard(entry.final)
                        }
                        RowIconButton(icon: "pencil", help: "Edit — teaches Kothon your correction") { draft = entry.final; editing = true }
                        RowIconButton(icon: "text.magnifyingglass", help: showRaw ? "Hide details" : "Show raw vs refined", active: showRaw) {
                            withAnimation(.easeOut(duration: 0.15)) { showRaw.toggle() }
                        }
                        RowIconButton(icon: "trash", help: "Delete", tint: Theme.danger) {
                            withAnimation(.easeOut(duration: 0.2)) { HistoryStore.shared.delete(entry.id) }
                        }
                    }
                    .transition(.opacity)
                }
            }
            if editing {
                HStack {
                    Spacer()
                    Button("Cancel") { editing = false }.buttonStyle(PillButtonStyle())
                    Button("Save & teach Kothon") {
                        let l = PersonalStore.shared.learn(from: entry.final, to: draft)
                        lesson = Self.describe(l)
                        var e = entry
                        e.final = draft.trimmed
                        e.edited = true
                        HistoryStore.shared.update(e)
                        editing = false
                    }
                    .buttonStyle(PillButtonStyle(prominent: true))
                }
            }
            if let lesson {
                Text(lesson).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    .padding(.leading, 72)
                    .task { try? await Task.sleep(for: .seconds(8)); self.lesson = nil }
            }
            if showRaw {
                VStack(alignment: .leading, spacing: 4) {
                    detail("Raw", entry.raw)
                    detail("Rules", entry.prePass)
                    Text([entry.provider?.name, entry.appName, entry.pasted ? "pasted" : "not pasted",
                          String(format: "speech %.1fs · refine %.1fs", entry.sttSeconds, entry.refineSeconds), entry.note]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                }
                .padding(.leading, 72)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(hover ? Theme.cardHover.opacity(0.5) : .clear)
        .onHover { hover = $0 }
    }

    private func detail(_ label: String, _ text: String) -> some View {
        HStack(alignment: .top) {
            Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary).frame(width: 40, alignment: .leading)
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.secondary).textSelection(.enabled)
        }
    }

}

/// Small icon button for History rows: hover highlight, press feedback, optional
/// "done" state (e.g. Copy → ✓ Copied) and an "active" state for toggles.
struct RowIconButton: View {
    let icon: String
    let help: String
    var tint: Color = Theme.text
    var active = false
    var doneIcon: String? = nil
    var doneLabel: String? = nil
    let action: () -> Void

    @State private var hover = false
    @State private var done = false

    var body: some View {
        Button {
            action()
            guard doneIcon != nil else { return }
            withAnimation(.spring(duration: 0.25)) { done = true }
            Task { try? await Task.sleep(for: .seconds(1.5)); withAnimation(.easeOut(duration: 0.2)) { done = false } }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: done ? (doneIcon ?? icon) : icon)
                    .font(.system(size: 12, weight: done ? .bold : .regular))
                    .contentTransition(.symbolEffect(.replace))
                if done, let doneLabel {
                    Text(doneLabel).font(.system(size: 11, weight: .medium)).transition(.opacity)
                }
            }
            .foregroundStyle(done ? Theme.success : (hover || active ? tint : Theme.secondary))
            .padding(.horizontal, done && doneLabel != nil ? 8 : 0)
            .frame(minWidth: 26, minHeight: 26)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(done ? Theme.success.opacity(0.15)
                          : hover ? tint.opacity(tint == Theme.text ? 0.1 : 0.15)
                          : active ? Theme.text.opacity(0.08) : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(PressScaleStyle())
        .help(help)
        .pointerStyle(.link)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

/// Shrinks slightly while pressed so a click feels registered.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Shown on Home only while a newer release is available.
struct UpdateCard: View {
    @State private var updates = UpdateChecker.shared
    var body: some View {
        if let release = updates.available {
            Card {
                HStack(spacing: 14) {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Kothon \(release.version) is available").font(.system(size: 13, weight: .semibold))
                        Text("You have \(updates.currentVersion). Download the new version and replace Kothon in Applications.")
                            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Button("Download") { NSWorkspace.shared.open(release.page) }.buttonStyle(PillButtonStyle(prominent: true))
                }
            }
        }
    }
}

/// First-run setup (PRD §4.4), shown until everything is ready.
struct SetupChecklist: View {
    @State private var c = DictationController.shared
    @State private var tick = 0
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let ax = Inserter.hasAccessibility
        let key = KeyVault.has(.gemini) || KeyVault.has(.elevenlabs) || AppSettings.shared.enabledProviders == [.apple]
        let model = LocalLLM.isDownloaded || c.modelState == .ready
        let _ = tick
        if !(mic && ax && key && model) {
            Card {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Set up Kothon").font(Theme.display(20)).padding(.bottom, 6)
                    step(mic, "Microphone", "So Kothon can hear you.", "Allow") {
                        AVCaptureDevice.requestAccess(for: .audio) { _ in }
                    }
                    step(ax, "Accessibility", "So Kothon can see your recording key and paste for you.", "Open Settings") {
                        Inserter.requestAccessibility()
                    }
                    step(key, "Speech engine", "Add a free Gemini key (recommended) or ElevenLabs key in Engines.", "Add key") {
                        NotificationCenter.default.post(name: .kothonOpenSettings, object: nil)
                    }
                    step(model, "Refinement model", modelText, "Download") {
                        Task { await LocalLLM.shared.prewarm() }
                    }
                }
            }
            .onReceive(timer) { _ in tick += 1 }
        }
    }

    private var modelText: String {
        switch c.modelState {
        case .downloading(let f): String(format: "Downloading Qwen3.5 2B… %.0f%%", f * 100)
        case .loading: "Loading…"
        case .failed(let e): "Failed: \(e)"
        default: "Qwen3.5 2B (~1.6 GB, one-time download)."
        }
    }

    private func step(_ done: Bool, _ title: String, _ sub: String, _ action: String, _ run: @escaping () -> Void) -> some View {
        SettingRow(title: title, subtitle: sub) {
            if done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
            } else {
                Button(action, action: run).buttonStyle(PillButtonStyle(prominent: true))
            }
        }
    }
}
