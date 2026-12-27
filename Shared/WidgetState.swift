import SwiftUI

/// What the app tells the widget. Kept in the app group both can read.
struct WidgetState: Codable, Equatable {
    var sessions: [Date] = []
    var runningUntil: Date?
    var battery: CapBattery?

    static let startURL = URL(string: "capten://start")!
    static let openURL = URL(string: "capten://open")!
    private static let store = (Bundle.main.object(forInfoDictionaryKey: "CapTenGroup") as? String).flatMap(UserDefaults.init(suiteName:))

    static func load() -> WidgetState {
        store?.data(forKey: "state").flatMap { try? JSONDecoder().decode(WidgetState.self, from: $0) } ?? WidgetState()
    }
    func save() { Self.store?.set(try? JSONEncoder().encode(self), forKey: "state") }
}

/// The cap only reports its battery while connected, so this is the last level this phone heard.
struct CapBattery: Codable, Equatable {
    var level: Int
    var at: Date

    var low: Bool { level <= 25 }
    var symbol: String {
        switch level {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
    /// "6:49 PM" today, otherwise "Fri" or "Dec 12".
    func age(from now: Date) -> String {
        if Calendar.current.isDate(at, inSameDayAs: now) { return at.formatted(date: .omitted, time: .shortened) }
        if now.timeIntervalSince(at) < 6 * 86_400 { return at.formatted(.dateTime.weekday(.abbreviated)) }
        return at.formatted(.dateTime.month(.abbreviated).day())
    }
}
