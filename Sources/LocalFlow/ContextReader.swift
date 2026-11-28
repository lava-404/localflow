import AppKit
import ApplicationServices
import Carbon.HIToolbox
import LocalFlowCore

struct FieldContext: Sendable {
    var appName: String = ""
    var bundleID: String = ""
    var category: AppCategory = .other
    var isTerminal = false
    var before = ""
    var selected = ""
    var after = ""
}

/// Reads the app category and the text around the cursor through the Accessibility API.
/// Everything stays in memory and is discarded after the dictation. Secure fields and password managers are skipped.
enum ContextReader {
    static let excludedBundles: Set<String> = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.apple.keychainaccess",
        "com.dashlane.dashlanephonefinal", "org.keepassxc.keepassxc", "com.apple.Passwords",
    ]

    static func capture(readText: Bool) -> FieldContext {
        var ctx = FieldContext()
        guard let app = NSWorkspace.shared.frontmostApplication else { return ctx }
        ctx.appName = app.localizedName ?? ""
        ctx.bundleID = app.bundleIdentifier ?? ""
        ctx.isTerminal = AppCategorizer.isTerminal(bundleID: ctx.bundleID)
        guard AXIsProcessTrusted() else { return ctx }

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.25)
        var title = ""
        if AppCategorizer.browsers.contains(ctx.bundleID), let w = element(appElement, kAXFocusedWindowAttribute) {
            title = string(w, kAXTitleAttribute) ?? ""
        }
        ctx.category = AppCategorizer.category(bundleID: ctx.bundleID, windowTitle: title)

        guard readText, !excludedBundles.contains(ctx.bundleID), !IsSecureEventInputEnabled(),
              ctx.bundleID != Bundle.main.bundleIdentifier else { return ctx }

        guard let focused = element(appElement, kAXFocusedUIElementAttribute) else { return ctx }
        AXUIElementSetMessagingTimeout(focused, 0.25)
        if string(focused, kAXSubroleAttribute) == "AXSecureTextField" { return ctx }
        let role = string(focused, kAXRoleAttribute) ?? ""
        guard ["AXTextField", "AXTextArea", "AXComboBox", "AXWebArea", "AXSearchField"].contains(role) || hasValue(focused) else { return ctx }

        var selection = CFRange(location: 0, length: 0)
        var haveRange = false
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(focused, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
           let rangeRef, CFGetTypeID(rangeRef) == AXValueGetTypeID() {
            haveRange = AXValueGetValue(rangeRef as! AXValue, .cfRange, &selection)
        }
        guard haveRange else { return ctx }

        let beforeStart = max(0, selection.location - 1000)
        ctx.before = substring(focused, CFRange(location: beforeStart, length: selection.location - beforeStart)) ?? ""
        if selection.length > 0 { ctx.selected = substring(focused, CFRange(location: selection.location, length: min(selection.length, 4000))) ?? "" }
        ctx.after = substring(focused, CFRange(location: selection.location + selection.length, length: 300)) ?? ""
        if ctx.before.count > 1000 { ctx.before = String(ctx.before.suffix(1000)) }
        return ctx
    }

    // MARK: AX helpers

    private static func element(_ parent: AXUIElement, _ attr: String) -> AXUIElement? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, attr as CFString, &ref) == .success, let ref,
              CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }

    private static func string(_ el: AXUIElement, _ attr: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    private static func hasValue(_ el: AXUIElement) -> Bool {
        var ref: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &ref) == .success && ref is String
    }

    /// Reads only the requested range (cheap even in huge documents). Falls back to the full value.
    private static func substring(_ el: AXUIElement, _ range: CFRange) -> String? {
        guard range.length > 0 else { return "" }
        var r = range
        if let axRange = AXValueCreate(.cfRange, &r) {
            var out: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString, axRange, &out) == .success,
               let s = out as? String { return s }
        }
        var countRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXNumberOfCharactersAttribute as CFString, &countRef) == .success,
           let n = countRef as? Int, n > 200_000 { return nil }
        guard let value = string(el, kAXValueAttribute) else { return nil }
        let ns = value as NSString
        let loc = min(range.location, ns.length)
        let len = min(range.length, ns.length - loc)
        return len > 0 ? ns.substring(with: NSRange(location: loc, length: len)) : ""
    }
}
