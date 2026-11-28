import AppKit
import LocalFlowCore
import SwiftUI

enum HubSection: String, CaseIterable, Identifiable {
    case home, setup, style, dictionary, snippets, models, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return "History"
        case .setup: return "Setup"
        case .style: return "Writing"
        case .dictionary: return "Dictionary"
        case .snippets: return "Snippets"
        case .models: return "Models"
        case .settings: return "Settings"
        }
    }
    var icon: String {
        switch self {
        case .home: return "text.bubble"
        case .setup: return "checklist"
        case .style: return "wand.and.stars"
        case .dictionary: return "character.book.closed"
        case .snippets: return "text.insert"
        case .models: return "cpu"
        case .settings: return "gearshape"
        }
    }
}

struct HubView: View {
    @StateObject private var settings = SettingsStore.shared
    @StateObject private var permissions = Permissions.shared
    @StateObject private var models = ModelManager.shared
    @State private var selection: HubSection? = .home
    var hotkeys: HotkeyManager

    var body: some View {
        NavigationSplitView {
            List(HubSection.allCases, selection: $selection) { section in
                Label(section.title, systemImage: section.icon)
                    .badge(section == .setup && !setupComplete ? Text("!") : nil)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 180, max: 220)
            .safeAreaInset(edge: .bottom) {
                Text("All processing happens on this Mac.")
                    .font(.caption2).foregroundStyle(.secondary).padding(10)
            }
        } detail: {
            Group {
                switch selection ?? .home {
                case .home: HomeView(goToSetup: { selection = .setup })
                case .setup: SetupView()
                case .style: StyleView()
                case .dictionary: DictionaryView()
                case .snippets: SnippetsView()
                case .models: ModelsView()
                case .settings: SettingsView(hotkeys: hotkeys)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 860, minHeight: 560)
        .onAppear {
            permissions.refresh()
            if !setupComplete { selection = .setup }
        }
    }

    var setupComplete: Bool {
        permissions.allGranted && models.isReady(settings.data.whisperModel)
    }
}

// MARK: - Home / history

struct HomeView: View {
    @StateObject private var history = HistoryStore.shared
    @StateObject private var settings = SettingsStore.shared
    @StateObject private var models = ModelManager.shared
    @ObservedObject private var controller = DictationController.shared
    @State private var query = ""
    @State private var retrying: UUID?
    var goToSetup: () -> Void

    private var filtered: [HistoryEntry] {
        query.isEmpty ? history.entries : history.entries.filter { $0.text.localizedCaseInsensitiveContains(query) || $0.raw.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("History").font(.largeTitle.bold())
                    Text("\(history.totalWords.formatted()) words dictated · \(history.entries.count) dictations")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !history.entries.isEmpty {
                    Button("Clear all", role: .destructive) { history.clear() }
                }
            }
            .padding([.top, .horizontal], 24)

            if !models.isReady(settings.data.whisperModel) {
                Banner(text: "Finish setup to start dictating.", action: "Open Setup", perform: goToSetup).padding(.horizontal, 24).padding(.top, 12)
            }

            TextField("Search", text: $query).textFieldStyle(.roundedBorder).padding(.horizontal, 24).padding(.vertical, 12)

            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "mic").font(.system(size: 36)).foregroundStyle(.tertiary)
                    Text(history.entries.isEmpty ? "Hold \(settings.data.pushToTalk.display) and speak in any app." : "No matches.")
                        .foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(filtered) { entry in
                        HistoryRow(entry: entry, retrying: retrying == entry.id) {
                            retrying = entry.id
                            Task { _ = await controller.retry(entry); retrying = nil }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }
}

struct HistoryRow: View {
    let entry: HistoryEntry
    let retrying: Bool
    let retry: () -> Void
    @StateObject private var history = HistoryStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if entry.text.isEmpty {
                Text("Transcription did not finish.").foregroundStyle(.secondary).italic()
            } else {
                Text(entry.text).textSelection(.enabled).lineLimit(6)
            }
            HStack(spacing: 10) {
                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                if !entry.appName.isEmpty { Text(entry.appName) }
                Text(String(format: "%.1fs", entry.duration))
                Spacer()
                if !entry.text.isEmpty {
                    Button("Copy") { copy(entry.text) }
                }
                if !entry.raw.isEmpty, entry.raw != entry.text {
                    Button("Copy original") { copy(entry.raw) }.help("Copy the recognised text before any editing")
                }
                if entry.audioFile != nil {
                    Button(retrying ? "Retrying…" : "Retry", action: retry).disabled(retrying)
                }
                Button(role: .destructive) { history.delete(entry) } label: { Image(systemName: "trash") }
            }
            .font(.caption).buttonStyle(.link).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

struct Banner: View {
    let text: String
    let action: String
    let perform: () -> Void
    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
            Text(text)
            Spacer()
            Button(action, action: perform)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
    }
}

// MARK: - Setup

struct SetupView: View {
    @StateObject private var permissions = Permissions.shared
    @StateObject private var settings = SettingsStore.shared
    @StateObject private var models = ModelManager.shared
    @State private var testText = ""
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Set up LocalFlow").font(.largeTitle.bold())
                Text("Four quick steps. Nothing you say ever leaves this Mac.").foregroundStyle(.secondary)

                StepCard(number: 1, title: "Microphone", done: permissions.microphone == .authorized,
                         detail: "Needed to hear you while the shortcut is held. Audio is only captured during a dictation.") {
                    if permissions.microphone == .notDetermined {
                        Button("Allow microphone") { permissions.requestMicrophone() }.buttonStyle(.borderedProminent)
                    } else if permissions.microphone != .authorized {
                        Button("Open System Settings") { permissions.openSettings(.microphone) }
                    }
                }
                StepCard(number: 2, title: "Accessibility", done: permissions.accessibility,
                         detail: "Lets LocalFlow paste text into the app you are using and read the text around the cursor to match capitalisation and spacing.") {
                    Button("Grant access") { permissions.requestAccessibility(); permissions.openSettings(.accessibility) }.buttonStyle(.borderedProminent)
                }
                StepCard(number: 3, title: "Input Monitoring", done: permissions.inputMonitoring,
                         detail: "Lets the global shortcut work in every app. LocalFlow only looks for your dictation shortcuts and never records keystrokes.") {
                    Button("Grant access") { permissions.requestInputMonitoring(); permissions.openSettings(.inputMonitoring) }.buttonStyle(.borderedProminent)
                }
                StepCard(number: 4, title: "Speech model", done: models.isReady(settings.data.whisperModel),
                         detail: "A one-time download from Hugging Face. After that LocalFlow works fully offline.") {
                    ModelPickerCompact()
                }

                if permissions.allGranted && models.isReady(settings.data.whisperModel) {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("You're ready", systemImage: "checkmark.seal.fill").font(.headline).foregroundStyle(.green)
                            Text("Click the box below, hold \(settings.data.pushToTalk.display), speak, then release.")
                            TextEditor(text: $testText).frame(height: 90).font(.body)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                            Text("Tip: double-tap the shortcut or press \(settings.data.handsFree.display) for hands-free mode. Esc cancels.")
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(6)
                    }
                    .onAppear { settings.data.onboardingDone = true }
                }
            }
            .padding(24)
        }
        .onReceive(timer) { _ in permissions.refresh() }
    }
}

struct StepCard<Actions: View>: View {
    let number: Int
    let title: String
    let done: Bool
    let detail: String
    @ViewBuilder var actions: () -> Actions
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(done ? Color.green : Color.accentColor.opacity(0.15)).frame(width: 30, height: 30)
                if done { Image(systemName: "checkmark").foregroundStyle(.white).font(.system(size: 13, weight: .bold)) }
                else { Text("\(number)").font(.system(size: 14, weight: .semibold)) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !done { actions().padding(.top, 2) }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }
}

struct ModelPickerCompact: View {
    @StateObject private var settings = SettingsStore.shared
    @StateObject private var models = ModelManager.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Model", selection: $settings.data.whisperModel) {
                ForEach(ModelCatalog.whisper) { Text("\($0.title) · ≈\($0.approxMB) MB").tag($0.id) }
            }.labelsHidden().frame(maxWidth: 380)
            if let info = ModelCatalog.whisperInfo(settings.data.whisperModel) { Text(info.note).font(.caption).foregroundStyle(.secondary) }
            ModelActionRow(id: settings.data.whisperModel, install: { models.installWhisper($0) })
        }
    }
}

struct ModelActionRow: View {
    let id: String
    let install: (String) -> Void
    @StateObject private var models = ModelManager.shared
    var body: some View {
        switch models.status[id] ?? .notInstalled {
        case .notInstalled:
            Button("Download") { install(id) }.buttonStyle(.borderedProminent)
        case .downloading(let f):
            HStack { ProgressView(value: f).frame(width: 200); Text("\(Int(f * 100))%").monospacedDigit().foregroundStyle(.secondary) }
        case .installing:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Optimising for your Mac… (first time only)").foregroundStyle(.secondary) }
        case .ready:
            Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 4) {
                Text(message).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                Button("Try again") { install(id) }
            }
        }
    }
}

// MARK: - Writing style

struct StyleView: View {
    @StateObject private var settings = SettingsStore.shared
    var body: some View {
        Form {
            Section("Auto cleanup") {
                Picker("Level", selection: $settings.data.cleanup) {
                    ForEach(CleanupLevel.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                Text(settings.data.cleanup.detail).font(.caption).foregroundStyle(.secondary)
                Toggle("Use the local language model for grammar and clarity", isOn: $settings.data.useLanguageModel)
                    .disabled(settings.data.cleanup == .none)
                Text("Filler words, self-corrections (\"actually 3\", \"scratch that\"), spoken punctuation and lists are always handled by fast built-in rules. The language model only runs on longer dictations and its output is discarded if it changes numbers, names or meaning.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Tone by app type") {
                ForEach(AppCategory.allCases.filter { $0 != .ai && $0 != .document }) { category in
                    Picker(category.title, selection: Binding(
                        get: { settings.data.style(for: category) },
                        set: { settings.data.styles[category.rawValue] = $0 })) {
                        ForEach(category.allowedStyles) { Text($0.title).tag($0) }
                    }
                }
                Text("AI apps and terminals receive plain, unformatted text. Casual drops the final period, Very casual also lowercases, Excited ends with an exclamation mark.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Personalisation") {
                TextField("Your name (kept capitalised)", text: $settings.data.userName)
                Toggle("Read text around the cursor", isOn: $settings.data.contextAwareness)
                Text("Used only on this Mac to match capitalisation, spacing and punctuation. Password fields and password managers are skipped.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Say “press enter” at the end to send", isOn: $settings.data.pressEnterCommand)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Dictionary & snippets

struct DictionaryView: View {
    @StateObject private var store = PersonalStore.shared
    @State private var word = ""
    @State private var misheard = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dictionary").font(.largeTitle.bold())
            Text("Names, jargon and acronyms. Words help the recogniser; “sounds like” entries are replaced whenever they appear.")
                .foregroundStyle(.secondary)
            HStack {
                TextField("Word or phrase (e.g. Kubernetes)", text: $word)
                TextField("Sounds like, comma separated (optional)", text: $misheard)
                Button("Add") {
                    error = store.addWord(word, misheard: misheard.split(separator: ",").map(String.init))
                    if error == nil { word = ""; misheard = "" }
                }.keyboardShortcut(.defaultAction)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            List {
                ForEach(store.data.dictionary) { e in
                    VStack(alignment: .leading) {
                        Text(e.word).font(.headline)
                        if !e.misheard.isEmpty { Text("Replaces: " + e.misheard.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .onDelete { store.data.dictionary.remove(atOffsets: $0) }
            }
            .overlay { if store.data.dictionary.isEmpty { Text("No words yet").foregroundStyle(.tertiary) } }
        }
        .padding(24)
    }
}

struct SnippetsView: View {
    @StateObject private var store = PersonalStore.shared
    @State private var trigger = ""
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Snippets").font(.largeTitle.bold())
            Text("Say a short phrase and LocalFlow types the full text. Great for emails, links and signatures.").foregroundStyle(.secondary)
            TextField("Spoken trigger (e.g. my calendar link)", text: $trigger)
            TextEditor(text: $text).frame(height: 80).overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            HStack {
                Button("Add snippet") {
                    error = store.addSnippet(trigger: trigger, text: text)
                    if error == nil { trigger = ""; text = "" }
                }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }
            List {
                ForEach(store.data.snippets) { s in
                    VStack(alignment: .leading) {
                        Text(s.trigger).font(.headline)
                        Text(s.text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .onDelete { store.data.snippets.remove(atOffsets: $0) }
            }
            .overlay { if store.data.snippets.isEmpty { Text("No snippets yet").foregroundStyle(.tertiary) } }
        }
        .padding(24)
    }
}

// MARK: - Models

struct ModelsView: View {
    @StateObject private var settings = SettingsStore.shared
    @StateObject private var models = ModelManager.shared

    var body: some View {
        Form {
            Section("Speech recognition (Whisper on the Neural Engine)") {
                ForEach(ModelCatalog.whisper) { m in
                    HStack(alignment: .top) {
                        Image(systemName: settings.data.whisperModel == m.id ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(settings.data.whisperModel == m.id ? Color.accentColor : .secondary)
                            .onTapGesture { settings.data.whisperModel = m.id }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(m.title) · ≈\(m.approxMB) MB").font(.headline)
                            Text(m.note).font(.caption).foregroundStyle(.secondary)
                            ModelActionRow(id: m.id, install: { models.installWhisper($0) })
                            if models.isReady(m.id) {
                                Button("Remove", role: .destructive) { models.remove(m.id) }.buttonStyle(.link).font(.caption)
                            }
                        }
                    }
                }
                if ModelCatalog.whisperInfo(settings.data.whisperModel)?.multilingual == true {
                    Picker("Language", selection: $settings.data.language) {
                        ForEach(ModelCatalog.languages, id: \.code) { Text($0.name).tag($0.code) }
                    }
                }
            }
            Section("Language model for grammar and clarity (MLX, 4-bit)") {
                ForEach(ModelCatalog.llm) { m in
                    HStack(alignment: .top) {
                        Image(systemName: settings.data.llmModel == m.id ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(settings.data.llmModel == m.id ? Color.accentColor : .secondary)
                            .onTapGesture { settings.data.llmModel = m.id }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(m.title) · ≈\(m.approxMB) MB").font(.headline)
                            Text(m.note).font(.caption).foregroundStyle(.secondary)
                            ModelActionRow(id: m.id, install: { models.installLLM($0) })
                            if models.isReady(m.id) {
                                Button("Remove", role: .destructive) { models.remove(m.id) }.buttonStyle(.link).font(.caption)
                            }
                        }
                    }
                }
                Text("Optional. Without it, LocalFlow still removes fillers, resolves corrections and formats text using built-in rules.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Memory") {
                Stepper("Unload speech model after \(settings.data.whisperIdleMinutes) min idle", value: $settings.data.whisperIdleMinutes, in: 1...120)
                Stepper("Unload language model after \(settings.data.llmIdleMinutes) min idle", value: $settings.data.llmIdleMinutes, in: 1...60)
                Text("Models load when you press the shortcut (while you speak) and are released after the idle time, so LocalFlow uses almost no memory when you are not dictating.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Settings

struct SettingsView: View {
    @StateObject private var settings = SettingsStore.shared
    @StateObject private var permissions = Permissions.shared
    @StateObject private var history = HistoryStore.shared
    @State private var devices: [InputDevice] = []
    var hotkeys: HotkeyManager

    var body: some View {
        Form {
            Section("Shortcuts") {
                LabeledContent("Push to talk (hold)") {
                    ShortcutRecorderView(shortcut: $settings.data.pushToTalk,
                                         others: [settings.data.handsFree, settings.data.pasteLast],
                                         onRecordingChange: { hotkeys.isPaused = $0 })
                }
                LabeledContent("Hands-free (toggle)") {
                    ShortcutRecorderView(shortcut: $settings.data.handsFree,
                                         others: [settings.data.pushToTalk, settings.data.pasteLast],
                                         onRecordingChange: { hotkeys.isPaused = $0 })
                }
                LabeledContent("Paste last transcript") {
                    ShortcutRecorderView(shortcut: $settings.data.pasteLast,
                                         others: [settings.data.pushToTalk, settings.data.handsFree],
                                         onRecordingChange: { hotkeys.isPaused = $0 })
                }
                Text("Double-tap the push-to-talk shortcut to lock hands-free mode. Esc cancels a recording. If you choose Fn, set System Settings > Keyboard > “Press 🌐 key to” to “Do Nothing”.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Image(systemName: hotkeys.isRunning ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(hotkeys.isRunning ? .green : .orange)
                    Text(hotkeys.isRunning ? "Global shortcuts are active" : "Shortcuts inactive: grant Accessibility and Input Monitoring in Setup")
                        .font(.caption)
                }
            }
            Section("Audio") {
                Picker("Microphone", selection: $settings.data.microphoneUID) {
                    Text("System default").tag(String?.none)
                    ForEach(devices) { Text($0.name).tag(String?.some($0.id)) }
                }
                Toggle("Play start and stop sounds", isOn: $settings.data.playSounds)
            }
            Section("Behaviour") {
                Toggle("Show a small bar when idle", isOn: $settings.data.showBarWhenIdle)
                Toggle("Leave dictated text on the clipboard", isOn: $settings.data.alsoCopyToClipboard)
                Toggle("Launch at login", isOn: Binding(get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
            }
            Section("Privacy") {
                Picker("History", selection: $settings.data.historyRetention) {
                    ForEach(HistoryRetention.allCases) { Text($0.title).tag($0) }
                }
                Picker("Recordings", selection: $settings.data.audioRetention) {
                    ForEach(AudioRetention.allCases) { Text($0.title).tag($0) }
                }
                Text("Audio, text and context never leave this Mac. The only network use is downloading models when you ask for them.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Permissions") {
                PermissionRow(title: "Microphone", granted: permissions.microphone == .authorized) { permissions.openSettings(.microphone) }
                PermissionRow(title: "Accessibility", granted: permissions.accessibility) { permissions.openSettings(.accessibility) }
                PermissionRow(title: "Input Monitoring", granted: permissions.inputMonitoring) { permissions.openSettings(.inputMonitoring) }
            }
        }
        .formStyle(.grouped)
        .onAppear { devices = AudioDevices.inputDevices(); permissions.refresh() }
        .onChange(of: settings.data.historyRetention) { _ in history.prune() }
        .onChange(of: settings.data.audioRetention) { _ in history.prune() }
    }
}

struct PermissionRow: View {
    let title: String
    let granted: Bool
    let open: () -> Void
    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(granted ? .green : .red)
            Text(title)
            Spacer()
            if !granted { Button("Open System Settings", action: open) }
        }
    }
}
