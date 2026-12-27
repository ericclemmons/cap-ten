#if os(iOS)
import AppIntents

/// Lets Siri, Shortcuts and the Action button start a session.
struct StartSessionIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Cap Session"
    static let description = IntentDescription("Opens Cap Ten and starts 10 minutes.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        CapModel.shared.startFromOutside()
        return .result()
    }
}

struct CapTenShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartSessionIntent(), phrases: ["Start \(.applicationName)"], shortTitle: "Start", systemImageName: "play.fill")
    }
}
#endif
