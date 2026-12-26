import AppKit
import AVFoundation
import SwiftUI

@main
struct KothonMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var hubWindow: NSWindow?
    private var pill: PillWindowController?
    private let controller = DictationController.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        let settings = AppSettings.shared
        NSApp.setActivationPolicy(settings.showInDock ? .regular : .accessory)
        NSApp.mainMenu = makeMainMenu()
        // Use the bundled artwork directly, so a stale macOS icon cache can't show an old icon.
        if let icon = NSImage(named: "AppIcon") { NSApp.applicationIconImage = icon }
        applyAppearance()
        PersonalStore.shared.relearnSavedCorrectionsOnce()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Kothon's logo shape as a template image, so macOS tints it for light/dark menu bars.
        let icon = NSImage(named: "MenuBarIcon")
        icon?.isTemplate = true
        icon?.size = NSSize(width: 18, height: 18)
        icon?.accessibilityDescription = "Kothon"
        statusItem.button?.image = icon
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        pill = PillWindowController()
        controller.start()
        UpdateChecker.shared.start { AppSettings.shared.checkForUpdates }

        if !settings.onboarded || AVCaptureDevice.authorizationStatus(for: .audio) != .authorized || !Inserter.hasAccessibility {
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            }
            openHub()
            settings.onboarded = true
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openHub()
        return true
    }

    // Rebuilt every time it opens, so the status line is current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status: String = switch controller.modelState {
        case .ready: "Ready — hold \(AppSettings.shared.triggerKey.symbol) to talk"
        case .downloading(let f): String(format: "Downloading model… %.0f%%", f * 100)
        case .loading: "Loading model…"
        default: Inserter.hasAccessibility ? "Ready — hold \(AppSettings.shared.triggerKey.symbol) to talk" : "Needs Accessibility permission"
        }
        let header = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        if let update = UpdateChecker.shared.available {
            menu.addItem(item("Update available: v\(update.version)…", #selector(openUpdatePage), ""))
        }
        menu.addItem(item("Open Kothon", #selector(openHubAction), "k"))
        let paste = item("Paste last result  (\(AppSettings.shared.pasteShortcut.short))", #selector(pasteLast), "")
        paste.isEnabled = controller.latestResult != nil
        menu.addItem(paste)
        let copy = item("Copy last result", #selector(copyLast), "")
        copy.isEnabled = controller.latestResult != nil
        menu.addItem(copy)
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(openSettings), ","))
        menu.addItem(item("Quit Kothon", #selector(quit), "q"))
    }

    /// App menu + Edit menu, so ⌘Q, ⌘, and ⌘C/⌘V/⌘X/⌘A/⌘Z work (e.g. pasting an API key).
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let app = NSMenu()
        app.addItem(item("Open Kothon", #selector(openHubAction), "k"))
        app.addItem(item("Settings…", #selector(openSettings), ","))
        app.addItem(.separator())
        app.addItem(NSMenuItem(title: "Hide Kothon", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        app.addItem(item("Quit Kothon", #selector(quit), "q"))
        appItem.submenu = app
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        edit.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: "Window")
        window.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        window.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowItem.submenu = window
        main.addItem(windowItem)
        NSApp.windowsMenu = window
        return main
    }

    private func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func openHubAction() { openHub() }
    @objc private func pasteLast() { controller.pasteLast() }
    @objc private func copyLast() { controller.copyLast() }
    @objc private func openUpdatePage() {
        NSWorkspace.shared.open(UpdateChecker.shared.available?.page ?? UpdateChecker.releasesPage)
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func openSettings() {
        openHub()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            NotificationCenter.default.post(name: .kothonOpenSettings, object: nil)
        }
    }

    func openHub() {
        if hubWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 720),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 820, height: 560)
            w.contentView = NSHostingView(rootView: HubView())
            w.center()
            w.setFrameAutosaveName("KothonHub")
            hubWindow = w
        }
        NSApp.activate()
        hubWindow?.makeKeyAndOrderFront(nil)
    }

    private func applyAppearance() {
        switch AppSettings.shared.appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}
