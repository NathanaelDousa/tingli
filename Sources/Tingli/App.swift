import SwiftUI
import AppKit
import UniformTypeIdentifiers


struct TingliApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var session = StudySession()

    var body: some Scene {
        Window("Tingli", id: "main") {
            ContentView()
                .environmentObject(session)
                .preferredColorScheme(.dark)
                .onAppear(perform: applyLaunchArguments)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandMenu("Study") {
                Button("Review Flashcards…") { NotificationCenter.default.post(name: .showReview, object: nil) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Export Saved Words for Anki…") { AnkiExport.run(session.savedWords) }
                    .disabled(session.savedWords.isEmpty)
                Divider()
                Button("Ask the AI Teacher") { session.sidebarTab = .teacher }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Install Teacher Style…") { TeacherStyleStore.shared.presentInstallPanel() }
            }
            CommandGroup(after: .newItem) {
                Button("Open Video File…") { VideoFilePicker.present(for: session) }
                    .keyboardShortcut("o")
                Button("Open Subtitles…") { SubtitlePicker.present(for: session) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(session.media == nil)
            }
        }

        Settings {
            SettingsView(teacher: session.teacher)
                .preferredColorScheme(.dark)
        }
    }

    /// For development: `open Tingli.app --args --video <link> --subtitles <file>`
    private func applyLaunchArguments() {
        let args = CommandLine.arguments
        func value(after flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        if let video = value(after: "--video") { session.openVideo(video) }
        if let path = value(after: "--subtitles") { session.loadSubtitles(from: URL(fileURLWithPath: path)) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        ChineseDictionary.shared.loadInBackground()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.pathExtension.lowercased() == TeacherStyle.fileExtension {
            Task { @MainActor in TeacherStyleStore.shared.open(url) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

extension Notification.Name {
    static let showReview = Notification.Name("showReview")
}

@MainActor
enum VideoFilePicker {
    static func present(for session: StudySession) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Media.videoFileExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.message = "Choose a video or audio file with Mandarin speech"
        if panel.runModal() == .OK, let url = panel.url {
            session.open(.file(url))
        }
    }
}

@MainActor
enum SubtitlePicker {
    static func present(for session: StudySession) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "srt")!, .init(filenameExtension: "vtt")!]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a Chinese subtitle file (.srt or .vtt) for this video"
        if panel.runModal() == .OK, let url = panel.url {
            session.loadSubtitles(from: url)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var session: StudySession
    @ObservedObject var styles = TeacherStyleStore.shared

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if session.media != nil {
                StudyView(player: session.player)
                    .transition(.opacity)
            } else if session.showDiscover {
                DiscoverView(discovery: session.discovery, browser: session.discovery.browser)
                    .transition(.opacity)
            } else {
                WelcomeView(history: session.history)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: session.media)
        .animation(.easeInOut(duration: 0.25), value: session.showDiscover)
        .frame(minWidth: 980, minHeight: 640)
        .sheet(item: $styles.pendingInstall) { style in
            InstallStyleSheet(style: style).preferredColorScheme(.dark)
        }
        .alert("Couldn't install that teacher style",
               isPresented: Binding(get: { styles.installError != nil }, set: { if !$0 { styles.installError = nil } })) {
            Button("OK") { styles.installError = nil }
        } message: { Text(styles.installError ?? "") }
    }
}
