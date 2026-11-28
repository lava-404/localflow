import AppKit
import SwiftUI

/// Click, then press the shortcut you want. Modifier-only shortcuts (e.g. Control+Option, Fn) are committed on release.
struct ShortcutRecorderView: View {
    @Binding var shortcut: Shortcut
    var others: [Shortcut] = []
    var onRecordingChange: (Bool) -> Void = { _ in }

    @State private var recording = false
    @State private var monitor: Any?
    @State private var peak: UInt64 = 0
    @State private var warning: String?

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                Text(recording ? "Press keys…" : shortcut.display)
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .frame(minWidth: 120)
                    .padding(.vertical, 3)
            }
            .buttonStyle(.bordered)
            .tint(recording ? .accentColor : nil)
            if let warning { Text(warning).font(.caption).foregroundStyle(.orange) }
        }
        .onDisappear { stop() }
    }

    private func toggle() { recording ? stop() : start() }

    private func start() {
        warning = nil; peak = 0; recording = true
        onRecordingChange(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            let mods = Shortcut.modifiers(from: event.modifierFlags)
            if event.type == .flagsChanged {
                peak |= mods
                if mods == 0, peak != 0 { commit(Shortcut(keyCode: nil, modifiers: peak)) }
                return nil
            }
            if event.keyCode == 53, mods == 0 { stop(); return nil }
            let stripped = mods & ~Shortcut.function
            let isFunctionKey = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111].contains(Int(event.keyCode))   // F1...F12
            if stripped == 0 && !isFunctionKey { warning = "Add a modifier key"; return nil }
            commit(Shortcut(keyCode: event.keyCode, modifiers: stripped))
            return nil
        }
    }

    private func commit(_ s: Shortcut) {
        if others.contains(s) { warning = "Already used"; stop(); return }
        shortcut = s
        stop()
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        if recording { recording = false; onRecordingChange(false) }
    }
}
