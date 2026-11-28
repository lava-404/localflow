import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let settings = SettingsStore.shared
    private let controller = DictationController.shared
    private let hotkeys = HotkeyManager()
    private var statusItem: NSStatusItem!
    private var flowBar: FlowBarController!
    private var hubWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var retryTimer: Timer?
    private var phaseItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        buildStatusItem()
        flowBar = FlowBarController(controller: controller)

        hotkeys.cancelActive = { [weak self] in self?.controller.isRecording ?? false }
        hotkeys.onEvent = { [weak self] event in self?.controller.handle(event) }
        applyShortcuts()
        settings.$data
            .map { [$0.pushToTalk, $0.handsFree, $0.pasteLast] }
            .removeDuplicates()
            .sink { [weak self] _ in self?.applyShortcuts() }
            .store(in: &cancellables)
        controller.$phase.receive(on: DispatchQueue.main).sink { [weak self] in self?.phaseChanged($0) }.store(in: &cancellables)

        startHotkeysWhenPossible()
        HistoryStore.shared.prune()
        if !settings.data.onboardingDone || !ModelManager.shared.isReady(settings.data.whisperModel) { showHub() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showHub(); return true
    }

    func applicationWillTerminate(_ notification: Notification) { hotkeys.stop() }

    // MARK: Hotkeys

    private func applyShortcuts() {
        let d = settings.data
        hotkeys.update(ptt: d.pushToTalk, handsFree: d.handsFree, pasteLast: d.pasteLast)
    }

    /// The event tap can only be created once permissions are granted, so keep trying (cheaply) until it works.
    private func startHotkeysWhenPossible() {
        if hotkeys.start() { return }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                Permissions.shared.refresh()
                if self.hotkeys.start() { timer.invalidate(); self.retryTimer = nil }
            }
        }
    }

    // MARK: Status item

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "LocalFlow")
        statusItem.button?.toolTip = "LocalFlow"
        let menu = NSMenu()
        phaseItem = NSMenuItem(title: "Ready", action: nil, keyEquivalent: "")
        phaseItem.isEnabled = false
        menu.addItem(phaseItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open LocalFlow", action: #selector(openHub), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Paste Last Transcript", action: #selector(pasteLast), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit LocalFlow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    private func phaseChanged(_ phase: DictationController.Phase) {
        let symbol: String
        switch phase {
        case .idle: symbol = "waveform"; phaseItem.title = "Ready"
        case .recording: symbol = "waveform.circle.fill"; phaseItem.title = "Listening…"
        case .processing: symbol = "ellipsis.circle"; phaseItem.title = "Writing…"
        case .message(let m, _): symbol = "waveform"; phaseItem.title = m
        }
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "LocalFlow")
    }

    @objc private func openHub() { showHub() }
    @objc private func pasteLast() { Task { await controller.pasteLastTranscript() } }

    // MARK: Hub window

    func showHub() {
        if hubWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 660),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "LocalFlow"
            w.contentView = NSHostingView(rootView: HubView(hotkeys: hotkeys))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            w.setFrameAutosaveName("LocalFlowHub")
            hubWindow = w
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        hubWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Back to a menu-bar-only app (no Dock icon) when the window closes.
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: Menu (needed so Cmd+C / Cmd+V / Cmd+A work in text fields)

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Hide LocalFlow", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit LocalFlow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit"); editItem.submenu = edit
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let windowItem = NSMenuItem(); main.addItem(windowItem)
        let window = NSMenu(title: "Window"); windowItem.submenu = window
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
    }
}
