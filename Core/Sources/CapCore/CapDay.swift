import Foundation

/// Which day a session belongs to. The day turns over at 4 AM, not midnight, so a session on the
/// way to bed at 12:30 AM belongs to the evening before and doesn't use up the new day.
/// The cap is cleared for one 10-minute session per person per day (FDA K173729, "daily limit for
/// treatments"), with no set number of hours between them. A second one needs a deliberate yes.
public enum CapDay {
    static let turnover = 4
    /// So 3:30 AM and 5 AM don't pass as two days. Our own margin, not a published number.
    static let minimumGap: TimeInterval = 8 * 3600

    /// Midnight of the calendar day this moment belongs to.
    public static func of(_ date: Date, _ calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: date)
        guard calendar.component(.hour, from: date) < turnover else { return day }
        return calendar.date(byAdding: .day, value: -1, to: day)!
    }
    public static func ago(_ days: Int, from now: Date, _ calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: -days, to: of(now, calendar))!
    }
    /// - Parameter day: a value from `of` or `ago`.
    public static func did(_ sessions: [Date], on day: Date, _ calendar: Calendar = .current) -> Bool {
        sessions.contains { of($0, calendar) == day }
    }
    /// Whether starting now would be more than one session a day.
    public static func isRepeat(_ sessions: [Date], at now: Date, _ calendar: Calendar = .current) -> Bool {
        did(sessions, on: of(now, calendar), calendar) || sessions.contains { abs(now.timeIntervalSince($0)) < minimumGap }
    }
    public static func nextTurnover(after now: Date, _ calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: turnover, minute: 0, second: 0, of: ago(-1, from: now, calendar))!
    }
}
