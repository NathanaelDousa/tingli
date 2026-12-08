import SwiftUI
import AppKit
import AVFoundation

// MARK: - Teacher panel (sidebar)

struct TeacherPanel: View {
    @EnvironmentObject var session: StudySession
    @ObservedObject var teacher: Teacher
    @ObservedObject var styles = TeacherStyleStore.shared
    @StateObject private var draft = LocalState<String>("")
    @FocusState private var composerFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.4)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if teacher.entries.isEmpty { welcome }
                        ForEach(teacher.entries) { entry in
                            EntryView(entry: entry) {
                                if let line = entry.line { teacher.explain(line: line, context: session.teachingContext(), fresh: true) }
                            }
                            .id(entry.id)
                        }
                        if teacher.isThinking {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("\(styles.selected.emoji) thinking…").foregroundStyle(Theme.textFaint)
                                Button("Stop") { teacher.stop() }.buttonStyle(.plain).foregroundStyle(Theme.accent)
                            }
                            .font(.system(size: 12))
                            .id("thinking")
                        }
                    }
                    .padding(14)
                }
                .onChange(of: teacher.entries.count) { _, _ in
                    withAnimation { proxy.scrollTo(teacher.entries.last?.id, anchor: .bottom) }
                }
                .onChange(of: teacher.isThinking) { _, thinking in
                    if thinking { withAnimation { proxy.scrollTo("thinking", anchor: .bottom) } }
                }
            }
            quickActions
            composer
        }
        .background(Theme.panel)
        .onChange(of: composerFocused) { _, focused in session.isTyping = focused }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(styles.all) { style in
                    Button {
                        styles.selectedID = style.id
                    } label: {
                        if style.id == styles.selectedID {
                            Label("\(style.emoji) \(style.name)", systemImage: "checkmark")
                        } else {
                            Text("\(style.emoji) \(style.name)")
                        }
                    }
                }
                Divider()
                Button("Install a style…") { styles.presentInstallPanel() }
                SettingsLink { Text("Manage styles…") }
            } label: {
                Text("\(styles.selected.emoji) \(styles.selected.name)")
                    .font(.system(size: 13, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(styles.selected.summary)

            Spacer()

            Menu {
                ForEach(AIProviderKind.allCases) { kind in
                    Button {
                        teacher.provider = kind
                    } label: {
                        let label = kind.name + (kind.needsKey && !AIKeyStore.hasKey(kind) ? " (no key)" : "")
                        if kind == teacher.provider { Label(label, systemImage: "checkmark") } else { Text(label) }
                    }
                }
                Divider()
                SettingsLink { Text("API keys and models…") }
            } label: {
                Text(teacher.provider.name).font(.system(size: 11))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .foregroundStyle(Theme.textSecondary)
            .help("Which AI answers")

            PastChatsMenu(teacher: teacher, history: session.history)

            Button { teacher.clear() } label: { Image(systemName: "square.and.pencil") }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textSecondary)
                .help("New conversation")
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
    }

    @ViewBuilder
    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(styles.selected.emoji) \(styles.selected.name)")
                .font(.system(size: 15, weight: .semibold))
            Text(styles.selected.summary)
                .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            Text("Ask anything about the video, or press Why? under a subtitle. I can see the line you're on.")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            if let problem = teacher.setupProblem {
                VStack(alignment: .leading, spacing: 8) {
                    Text(problem).font(.system(size: 12)).foregroundStyle(Theme.accent)
                    SettingsLink { Text("Open Settings") }.buttonStyle(PillButtonStyle(prominent: true))
                }
                .padding(.top, 4)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.panelRaised))
    }

    private var quickActions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Chip("Explain this line", "sparkles") {
                    if let i = session.currentLineIndex { session.explain(session.lines[i]) }
                }
                .disabled(session.currentLineIndex == nil)
                Chip("Quiz me", "questionmark.circle") { teacher.quiz(on: session.savedWords) }
                Chip("Check my Chinese", "checkmark.bubble") {
                    draft.value = "Is this correct and natural? "
                    composerFocused = true
                }
                Chip("Simpler, please", "tortoise") {
                    teacher.ask("Explain that again more simply, with an easier example.", context: TeachingContext())
                }
                .disabled(teacher.entries.isEmpty)
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 8)
        .disabled(teacher.isThinking)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask your teacher…", text: $draft.value, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...5)
                .focused($composerFocused)
                .onSubmit(send)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panelRaised))
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(draft.value.isEmpty ? Theme.panelRaised : Theme.accent))
            }
            .buttonStyle(.plain)
            .disabled(draft.value.trimmingCharacters(in: .whitespaces).isEmpty || teacher.isThinking)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private func send() {
        let text = draft.value
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, !teacher.isThinking else { return }
        draft.value = ""
        teacher.ask(text, context: session.teachingContext())
    }
}

private struct Chip: View {
    let title: String
    let symbol: String
    let action: () -> Void
    init(_ title: String, _ symbol: String, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.action = action
    }
    var body: some View {
        Button(action: action) { Label(title, systemImage: symbol) }
            .buttonStyle(PillButtonStyle())
    }
}

private struct PastChatsMenu: View {
    @ObservedObject var teacher: Teacher
    @ObservedObject var chats = ChatStore.shared
    @ObservedObject var history: VideoHistory

    var body: some View {
        Menu {
            let here = chats.conversations.filter { $0.videoKey == teacher.conversation.videoKey && $0.videoKey != nil }
            let elsewhere = chats.conversations.filter { !here.contains($0) }
            if chats.conversations.isEmpty {
                Text("No saved chats yet")
            }
            if !here.isEmpty {
                Section("This video") { ForEach(here.prefix(15)) { item($0) } }
            }
            if !elsewhere.isEmpty {
                Section("Other videos") { ForEach(elsewhere.prefix(25)) { item($0) } }
            }
            if !teacher.entries.isEmpty {
                Divider()
                Button("Delete this chat", role: .destructive) { teacher.delete(teacher.conversation) }
            }
        } label: { Image(systemName: "clock.arrow.circlepath") }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(Theme.textSecondary)
        .help("Past chats, saved on this Mac")
    }

    private func item(_ chat: Conversation) -> some View {
        let video = history.videos.first { $0.key == chat.videoKey }?.title ?? chat.videoTitle
        let when = chat.updated.formatted(.relative(presentation: .named))
        return Button {
            teacher.open(chat)
        } label: {
            if chat.id == teacher.conversation.id {
                Label(chat.title, systemImage: "checkmark")
            } else {
                Text(chat.title)
            }
            Text([video, when].compactMap { $0 }.joined(separator: " · "))
        }
    }
}

private struct EntryView: View {
    let entry: Teacher.Entry
    var askAgain: () -> Void = {}

    var body: some View {
        switch entry.kind {
        case .explanation(let explanation):
            VStack(alignment: .leading, spacing: 4) {
                ExplanationCard(explanation: explanation)
                if entry.fromSaved {
                    HStack(spacing: 4) {
                        Text("Saved answer, no new cost.")
                        Button("Ask again", action: askAgain).buttonStyle(.plain).foregroundStyle(Theme.accent)
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textFaint)
                } else {
                    byline
                }
            }
        case .error:
            Label(entry.text, systemImage: "exclamationmark.triangle")
                .font(.system(size: 12))
                .foregroundStyle(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
        case .text:
            if entry.role == .user {
                HStack {
                    Spacer(minLength: 40)
                    Text(entry.text)
                        .font(.system(size: 13))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.accent.opacity(0.85)))
                        .textSelection(.enabled)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(markdown(entry.text))
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    byline
                }
            }
        }
    }

    @ViewBuilder
    private var byline: some View {
        if let by = entry.by {
            Text("\(by) · can make mistakes")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textFaint)
        }
    }

    private func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

struct ExplanationCard: View {
    let explanation: LineExplanation

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(md(explanation.natural_translation)).font(.system(size: 14, weight: .medium))
                Text("Literally: " + explanation.literal_translation)
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
            if !explanation.chunks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(explanation.chunks, id: \.self) { chunk in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(chunk.chinese).font(.system(size: 15, weight: .medium))
                            Text(chunk.pinyin).font(.system(size: 11)).foregroundStyle(Theme.accent)
                            Text(md(chunk.meaning)).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.background.opacity(0.6)))
            }
            ForEach(explanation.grammar, id: \.self) { point in
                VStack(alignment: .leading, spacing: 3) {
                    Text(point.pattern).font(.system(size: 13, weight: .semibold))
                    Text(md(point.explanation)).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(md(point.example)).font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !explanation.tip.isEmpty {
                Label { Text(md(explanation.tip)) } icon: { Image(systemName: "lightbulb") }
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .textSelection(.enabled)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.panelRaised))
    }

    private func md(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

// MARK: - Installing a style

struct InstallStyleSheet: View {
    let style: TeacherStyle
    @ObservedObject var styles = TeacherStyleStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Install teacher style?").font(.system(size: 17, weight: .semibold))
            HStack(spacing: 10) {
                Text(style.emoji).font(.system(size: 34))
                VStack(alignment: .leading, spacing: 2) {
                    Text(style.name).font(.system(size: 15, weight: .semibold))
                    if let author = style.author, !author.isEmpty {
                        Text("by \(author)").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                    }
                }
            }
            if !style.summary.isEmpty { Text(style.summary).font(.system(size: 13)) }
            Text("Its instructions to the AI teacher:").font(.system(size: 12, weight: .medium))
            ScrollView {
                Text(style.instructions)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(10)
            }
            .frame(maxHeight: 200)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.panelRaised))
            Text("A style only changes how the teacher talks to you. Install styles from people you trust.")
                .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            HStack {
                Spacer()
                Button("Cancel") { styles.pendingInstall = nil }.keyboardShortcut(.cancelAction)
                Button("Install and use") { styles.confirmInstall() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 480)
    }
}

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var teacher: Teacher

    var body: some View {
        TabView {
            TeacherSettings(teacher: teacher)
                .tabItem { Label("Teacher", systemImage: "graduationcap") }
            StyleSettings()
                .tabItem { Label("Styles", systemImage: "theatermasks") }
            SubtitleSettings()
                .tabItem { Label("Subtitles", systemImage: "captions.bubble") }
            PermissionsSettings()
                .tabItem { Label("Permissions", systemImage: "lock.shield") }
        }
        .frame(width: 560, height: 560)
    }
}

private struct TeacherSettings: View {
    @ObservedObject var teacher: Teacher
    @AppStorage("learnerLevel") private var level = "HSK 3"
    @StateObject private var keyDraft = LocalState<String>("")
    @StateObject private var models = LocalState<[String]>([])
    @StateObject private var status = LocalState<String?>(nil)
    @StateObject private var busy = LocalState<Bool>(false)
    @StateObject private var refresh = LocalState<Int>(0)

    var body: some View {
        let provider = teacher.provider
        Form {
            Section {
                Picker("Teacher", selection: $teacher.provider) {
                    ForEach(AIProviderKind.allCases) { Text("\($0.name) · \($0.company)").tag($0) }
                }
                Picker("My level", selection: $level) {
                    ForEach(["Beginner (HSK 1)", "HSK 2", "HSK 3", "HSK 4", "HSK 5", "HSK 6", "Advanced"], id: \.self) { Text($0) }
                }
            }

            if provider == .apple {
                Section("On this Mac") {
                    Text("Uses Apple's on-device model: free, private, and works offline. Cloud teachers give deeper explanations.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let problem = AIClient.appleStatus {
                        Text(problem).font(.caption).foregroundStyle(Theme.accent)
                    } else {
                        Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                }
            } else {
                Section("\(provider.name) API key") {
                    let saved = AIKeyStore.hasKey(provider) && refresh.value >= 0
                    SecureField("API key", text: $keyDraft.value,
                                prompt: Text(saved ? "Saved in your Keychain" : provider.keyPlaceholder))
                    HStack {
                        Button("Save key") {
                            AIKeyStore.save(keyDraft.value, for: provider)
                            keyDraft.value = ""
                            refresh.value += 1
                            loadModels()
                        }
                        .disabled(keyDraft.value.isEmpty)
                        if saved {
                            Button("Remove key") {
                                AIKeyStore.save("", for: provider)
                                models.value = []
                                refresh.value += 1
                            }
                        }
                        Spacer()
                        if let page = provider.keyPage { Link("Get a key", destination: page) }
                    }
                    Text("Your key stays in the macOS Keychain and is only sent to \(provider.company). Usage is billed to your \(provider.company) account.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Model") {
                    let current = teacher.model(for: provider)
                    Picker("Model", selection: Binding(get: { current }, set: { teacher.setModel($0, for: provider) })) {
                        ForEach(Array(Set(models.value + [current])).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    HStack {
                        Button("Refresh list") { loadModels() }.disabled(!AIKeyStore.hasKey(provider) || busy.value)
                        Button("Test") { test() }.disabled(!AIKeyStore.hasKey(provider) || busy.value)
                        if busy.value { ProgressView().controlSize(.small) }
                    }
                }
            }

            if let status = status.value {
                Section { Text(status).font(.caption).textSelection(.enabled) }
            }
        }
        .formStyle(.grouped)
        // The model list is fetched on request (Refresh, or saving a key), not when
        // Settings opens: fetching reads the API key, which can make macOS ask.
        .onChange(of: teacher.provider) { _, _ in
            keyDraft.value = ""
            models.value = []
            status.value = nil
        }
    }

    private func loadModels() {
        let provider = teacher.provider
        guard provider != .apple, AIKeyStore.hasKey(provider) else { return }
        busy.value = true
        Task {
            do {
                let list = try await AIClient.models(for: provider)
                models.value = list
                // First time (or the saved model is gone): pick a good default.
                let saved = UserDefaults.standard.string(forKey: "aiModel.\(provider.rawValue)")
                if saved == nil || !list.contains(saved!), let preferred = provider.preferredModel(from: list) {
                    teacher.setModel(preferred, for: provider)
                }
                status.value = nil
            } catch {
                status.value = error.localizedDescription
            }
            busy.value = false
        }
    }

    private func test() {
        let provider = teacher.provider
        busy.value = true
        status.value = nil
        Task {
            do {
                let reply = try await AIClient.send(
                    AIRequest(system: "You are a Mandarin teacher.",
                              messages: [AIMessage(role: .user, text: "Say hello in Chinese with pinyin, in one short line.")],
                              schema: nil),
                    provider: provider, model: teacher.model(for: provider))
                status.value = "✓ \(provider.name) answered: \(reply.prefix(200))"
            } catch {
                status.value = error.localizedDescription
            }
            busy.value = false
        }
    }
}

private struct StyleSettings: View {
    @ObservedObject var styles = TeacherStyleStore.shared
    @StateObject private var editing = LocalState<TeacherStyle?>(nil)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            List(selection: Binding(get: { styles.selectedID }, set: { if let id = $0 { styles.selectedID = id } })) {
                ForEach(styles.all) { style in
                    HStack(spacing: 10) {
                        Text(style.emoji).font(.system(size: 22))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(style.name).font(.system(size: 13, weight: .medium))
                                if style.isBuiltIn {
                                    Text("built in").font(.system(size: 10)).foregroundStyle(.secondary)
                                } else if let author = style.author, !author.isEmpty {
                                    Text("by \(author)").font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                            }
                            Text(style.summary).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer()
                        Menu {
                            if style.isBuiltIn {
                                Button("Duplicate and edit…") {
                                    var copy = style
                                    copy.id = TeacherStyleStore.newStyle().id
                                    copy.name += " (mine)"
                                    copy.author = nil
                                    editing.value = copy
                                }
                            } else {
                                Button("Edit…") { editing.value = style }
                            }
                            Button("Share…") { styles.export(style) }
                            if !style.isBuiltIn {
                                Divider()
                                Button("Delete", role: .destructive) { styles.delete(style) }
                            }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                    .padding(.vertical, 3)
                    .tag(style.id)
                }
            }
            .listStyle(.inset)

            HStack {
                Button("New style…") { editing.value = TeacherStyleStore.newStyle() }
                Button("Install from file…") { styles.presentInstallPanel() }
                Spacer()
                Text("Styles are .teacher files: share them, or double-click one to install it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .sheet(item: $editing.value) { style in
            StyleEditor(style: style) { saved in
                styles.save(saved)
                styles.selectedID = saved.id
                editing.value = nil
            } cancel: { editing.value = nil }
        }
    }
}

private struct StyleEditor: View {
    @StateObject private var draft: LocalState<TeacherStyle>
    let save: (TeacherStyle) -> Void
    let cancel: () -> Void

    init(style: TeacherStyle, save: @escaping (TeacherStyle) -> Void, cancel: @escaping () -> Void) {
        _draft = StateObject(wrappedValue: LocalState(style))
        self.save = save
        self.cancel = cancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Teacher style").font(.system(size: 16, weight: .semibold))
            HStack {
                TextField("Emoji", text: $draft.value.emoji).frame(width: 60)
                TextField("Name", text: $draft.value.name)
            }
            TextField("One-line description", text: $draft.value.summary)
            TextField("Author (optional)", text: Binding(get: { draft.value.author ?? "" },
                                                         set: { draft.value.author = $0.isEmpty ? nil : $0 }))
            Text("How should this teacher teach? Describe the personality, the language to answer in, what to focus on.")
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $draft.value.instructions)
                .font(.system(size: 12))
                .frame(minHeight: 160)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panelRaised))
            Text("\(draft.value.instructions.count)/\(TeacherStyle.maxInstructionLength)")
                .font(.caption2).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Save") {
                    var style = draft.value
                    style.instructions = String(style.instructions.prefix(TeacherStyle.maxInstructionLength))
                    save(style)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.value.name.trimmingCharacters(in: .whitespaces).isEmpty
                          || draft.value.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}

private struct SubtitleSettings: View {
    @AppStorage("traditional") private var traditional = false
    @AppStorage("highlightUnknown") private var highlightUnknown = true

    var body: some View {
        Form {
            Toggle("Show Traditional characters", isOn: $traditional)
            Toggle("Underline words I don't know yet", isOn: $highlightUnknown)
        }
        .formStyle(.grouped)
    }
}

// MARK: - Permissions

/// Everything the app asks macOS for, why, and where to change it.
private struct PermissionsSettings: View {
    @StateObject private var microphone = LocalState<AVAuthorizationStatus>(.notDetermined)
    @StateObject private var keyStatus = LocalState<String?>(nil)
    @StateObject private var refresh = LocalState<Int>(0)

    var body: some View {
        Form {
            Section {
                row(symbol: "key.fill", title: "API keys in your Keychain",
                    detail: "Your teacher's API keys are kept in the macOS Keychain. The first time the app uses a key, macOS may ask for permission: choose Always Allow and it won't ask again (a new version of the app may need it once more).",
                    status: keysSummary, ok: savedKeys.isEmpty ? nil : true) {
                    Button("Allow access now") {
                        let unlocked = AIKeyStore.unlockAll()
                        let missing = savedKeys.filter { !unlocked.contains($0) }
                        keyStatus.value = savedKeys.isEmpty ? "No API keys saved yet."
                            : missing.isEmpty ? "✓ The app can read your \(names(unlocked)) key\(unlocked.count == 1 ? "" : "s")."
                            : "Couldn't read the \(names(missing)) key. If you chose Deny, try again and choose Always Allow. If you just updated Tingli while it was open, quit and reopen it first."
                    }
                    .disabled(savedKeys.isEmpty)
                    Button("Open Keychain Access") { openApp("com.apple.keychainaccess") }
                }
                if let message = keyStatus.value {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                row(symbol: "mic.fill", title: "Microphone",
                    detail: "Used only when you shadow a line, to record your voice and draw your pitch. Recordings stay on this Mac.",
                    status: micText, ok: microphone.value == .authorized) {
                    if microphone.value == .notDetermined {
                        Button("Allow…") {
                            Task {
                                _ = await AVCaptureDevice.requestAccess(for: .audio)
                                microphone.value = AVCaptureDevice.authorizationStatus(for: .audio)
                            }
                        }
                    } else {
                        Button("Open System Settings") { openPrivacy("Privacy_Microphone") }
                    }
                }
            }

            Section {
                row(symbol: "waveform", title: "System audio recording",
                    detail: "Automatic subtitles listen to the video this app is playing (never other apps). macOS asks the first time; you can change it under Screen & System Audio Recording.",
                    status: "Asked when first needed", ok: nil) {
                    Button("Open System Settings") { openPrivacy("Privacy_ScreenCapture") }
                }
            }

            Section {
                row(symbol: "sparkles", title: "Apple Intelligence",
                    detail: "Needed only for the free on-this-Mac teacher. Cloud teachers work without it.",
                    status: AIClient.appleStatus == nil ? "Ready" : "Not available", ok: AIClient.appleStatus == nil) {
                    Button("Open System Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!)
                    }
                }
                if let problem = AIClient.appleStatus {
                    Text(problem).font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                Text("Videos are streamed from YouTube and Bilibili and never downloaded. Subtitles, saved words, chats and history are stored only on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: update)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in update() }
    }

    private var savedKeys: [AIProviderKind] {
        _ = refresh.value
        return AIProviderKind.allCases.filter { $0.needsKey && AIKeyStore.hasKey($0) }
    }

    private var keysSummary: String {
        savedKeys.isEmpty ? "No keys saved" : "Saved: " + names(savedKeys)
    }

    private var micText: String {
        switch microphone.value {
        case .authorized: return "Allowed"
        case .denied: return "Not allowed"
        case .restricted: return "Restricted"
        default: return "Not asked yet"
        }
    }

    private func names(_ kinds: [AIProviderKind]) -> String {
        ListFormatter.localizedString(byJoining: kinds.map(\.name))
    }

    private func update() {
        microphone.value = AVCaptureDevice.authorizationStatus(for: .audio)
        refresh.value += 1
    }

    private func openPrivacy(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    private func openApp(_ bundleID: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    private func row<Actions: View>(symbol: String, title: String, detail: String, status: String, ok: Bool?,
                                    @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: symbol).font(.system(size: 13, weight: .semibold))
                Spacer()
                HStack(spacing: 4) {
                    if let ok {
                        Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(ok ? .green : .orange)
                    }
                    Text(status)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { actions() }
        }
        .padding(.vertical, 4)
    }
}
