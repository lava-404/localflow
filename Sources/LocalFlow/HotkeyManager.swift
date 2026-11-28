import AppKit
import Carbon.HIToolbox

/// System-wide shortcuts through a CGEventTap. Supports modifier-only push-to-talk (e.g. Control+Option or Fn)
/// as well as key combinations. Needs Accessibility and Input Monitoring permission.
@MainActor
final class HotkeyManager {
    enum Event { case pttDown, pttUp, handsFree, pasteLast, cancel }

    var onEvent: ((Event) -> Void)?
    /// Whether Esc should be consumed and treated as "cancel" (true while recording).
    var cancelActive: () -> Bool = { false }
    var isPaused = false      // used while the user is recording a new shortcut

    private var ptt = Shortcut.controlOption
    private var handsFree = Shortcut.controlOptionSpace
    private var pasteLast = Shortcut.controlCommandV

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var pttActive = false
    private var pttPoisoned = false          // another key was pressed during a modifier-only hold
    private var swallowedKeyUps = Set<Int64>()

    var isRunning: Bool { tap != nil }

    func update(ptt: Shortcut, handsFree: Shortcut, pasteLast: Shortcut) {
        self.ptt = ptt; self.handsFree = handsFree; self.pasteLast = pasteLast
    }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(refcon).takeUnretainedValue()
            let swallow = MainActor.assumeIsolated { manager.handle(type: type, event: event) }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: callback,
                                        userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = t
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    func stop() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil; pttActive = false
    }

    private func emit(_ e: Event) { onEvent?(e) }

    /// Returns true if the event must be swallowed.
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return false
        }
        if event.getIntegerValueField(.eventSourceUserData) == TextInserter.syntheticMarker { return false }
        guard !isPaused else { return false }

        let flags = event.flags.rawValue & Shortcut.relevantMask
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

        switch type {
        case .flagsChanged:
            if ptt.isModifierOnly {
                let active = flags == ptt.modifiers
                if active && !pttActive && !pttPoisoned { pttActive = true; emit(.pttDown) }
                else if !active && pttActive { pttActive = false; emit(.pttUp) }
                if flags == 0 { pttPoisoned = false }
            } else if pttActive, (flags & ptt.modifiers) != ptt.modifiers {
                pttActive = false; emit(.pttUp)
            }
            return false

        case .keyDown:
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if keyCode == Int64(kVK_Escape), flags == 0, cancelActive() {
                if !isRepeat { emit(.cancel) }
                swallowedKeyUps.insert(keyCode)
                return true
            }
            if matches(handsFree, keyCode, flags) {
                if !isRepeat { emit(.handsFree) }
                swallowedKeyUps.insert(keyCode)
                return true
            }
            if matches(pasteLast, keyCode, flags) {
                if !isRepeat { emit(.pasteLast) }
                swallowedKeyUps.insert(keyCode)
                return true
            }
            if !ptt.isModifierOnly, matches(ptt, keyCode, flags) {
                if !isRepeat, !pttActive { pttActive = true; emit(.pttDown) }
                swallowedKeyUps.insert(keyCode)
                return true
            }
            if ptt.isModifierOnly, pttActive, !isRepeat {
                // The modifier combo is being used for something else (e.g. Ctrl+Option+Arrow): not a dictation.
                pttActive = false; pttPoisoned = true
                emit(.cancel)
            }
            return false

        case .keyUp:
            if swallowedKeyUps.remove(keyCode) != nil {
                if !ptt.isModifierOnly, pttActive, ptt.keyCode.map({ Int64($0) }) == keyCode { pttActive = false; emit(.pttUp) }
                return true
            }
            return false

        default:
            return false
        }
    }

    private func matches(_ s: Shortcut, _ keyCode: Int64, _ flags: UInt64) -> Bool {
        guard let k = s.keyCode else { return false }
        // Arrow/function keys carry the Fn flag implicitly; ignore it for key-based shortcuts.
        let f = flags & ~Shortcut.function
        return Int64(k) == keyCode && f == (s.modifiers & ~Shortcut.function)
    }
}
