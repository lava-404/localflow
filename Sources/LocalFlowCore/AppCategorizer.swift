import Foundation

public enum AppCategorizer {
    static let exact: [String: AppCategory] = [
        // AI
        "com.anthropic.claudefordesktop": .ai, "com.openai.chat": .ai, "com.todesktop.230313mzl4w4u92": .ai /* Cursor */,
        "com.exafunction.windsurf": .ai, "com.perplexity.mac": .ai, "com.github.GitHubClient": .other,
        // Email
        "com.apple.mail": .email, "com.microsoft.Outlook": .email, "com.readdle.smartemail-Mac": .email,
        "com.superhuman.electron": .email, "it.bloop.airmail2": .email, "com.freron.MailMate": .email,
        // Work messaging
        "com.tinyspeck.slackmacgap": .workMessaging, "com.microsoft.teams2": .workMessaging, "com.microsoft.teams": .workMessaging,
        "us.zoom.xos": .workMessaging, "com.linear": .workMessaging,
        // Personal messaging
        "com.apple.MobileSMS": .personalMessaging, "net.whatsapp.WhatsApp": .personalMessaging,
        "ru.keepcoder.Telegram": .personalMessaging, "org.whispersystems.signal-desktop": .personalMessaging,
        "com.hnc.Discord": .personalMessaging, "com.facebook.archon": .personalMessaging,
        // Documents
        "com.apple.iWork.Pages": .document, "com.microsoft.Word": .document, "notion.id": .document,
        "md.obsidian": .document, "com.apple.Notes": .document, "com.apple.TextEdit": .document,
        "com.culturedcode.ThingsMac": .document, "abnerworks.Typora": .document, "com.bear-writer.BearForMac": .document,
    ]

    /// Browsers are classified by the page title (Gmail -> email, Slack -> work messaging ...).
    public static let browsers: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "org.mozilla.firefox",
        "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
    ]

    public static func isTerminal(bundleID: String) -> Bool {
        ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
         "org.alacritty", "com.github.wez.wezterm"].contains(bundleID)
    }

    public static func category(bundleID: String, windowTitle: String = "") -> AppCategory {
        if let c = exact[bundleID] { return c }
        if browsers.contains(bundleID) {
            let t = windowTitle.lowercased()
            if t.contains("gmail") || t.contains("outlook") || t.contains("proton mail") || t.contains("fastmail") || t.contains("yahoo mail") { return .email }
            if t.contains("slack") || t.contains("microsoft teams") || t.contains("linear") { return .workMessaging }
            if t.contains("whatsapp") || t.contains("messenger") || t.contains("discord") || t.contains("telegram") { return .personalMessaging }
            if t.contains("chatgpt") || t.contains("claude") || t.contains("gemini") || t.contains("perplexity") || t.contains("copilot") { return .ai }
            if t.contains("google docs") || t.contains("notion") || t.contains("word") { return .document }
        }
        return .other
    }
}
