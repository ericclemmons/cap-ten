import Foundation

/// A stand-in for the real cap, used by the tests and the app's demo mode. It behaves the
/// way firmware 71 did on a real cap; NOTES.md lists what has been seen and what hasn't.
public final class SimulatedCap {
    public private(set) var running = false
    public private(set) var remaining = 0
    public private(set) var written: [Data] = []
    /// Total seconds the lights have been on.
    public private(set) var litSeconds = 0
    public private(set) var finishes = 0
    /// A finished session the cap still holds because no phone acknowledged it.
    public private(set) var storedRecord: String?
    public var onHead = true
    /// Models the hand-over failure: the cap finishes but its record never reaches the phone.
    public var dropsRecordTransfer = false
    public var silent = false
    /// Models firmware that refuses a new start time while a session is part-finished.
    public var rejectsStartOverLeftover = false

    /// How many times it answers "SS" with "send the start time again". The real cap did it once.
    public var refusals = 1
    /// For checking the tests: claims to pause but keeps the lights on.
    var ignoresPause = false
    /// For checking the tests: its clock runs at half speed, so the lights stay on for 20 minutes.
    var slowClock = false
    private var skipTick = false
    /// Older firmware confirms the login with "A07" and waits to be identified.
    public var announcesPairing = false

    private var authed = false
    private var stamp = ""
    private var challenge: [UInt8] = [0x12, 0x9A, 0xF0, 0x37]

    public init(storedRecord: String? = nil, remaining: Int = 0) {
        self.storedRecord = storedRecord
        self.remaining = remaining
    }

    static func bcd(_ digits: String) -> [UInt8] {
        let d = Array(digits)
        return stride(from: 0, to: d.count - 1, by: 2).map { UInt8(String(d[$0...$0 + 1]), radix: 16)! }
    }
    static func msg(_ letter: String, _ digits: String) -> Data { Data(letter.utf8) + bcd(digits) }

    /// The real cap sends its challenge as soon as the phone subscribes.
    public func connect() -> [Data] {
        if silent { return [] }
        resumeIfWorn()
        strangerFor = 0
        if skipsChallenge { authed = true; return [remainingMessage] }
        return [challengeMessage]
    }
    /// The real cap hangs up on a phone that hasn't logged in after 5 seconds.
    public var hangsUp: Bool { strangerFor >= 5 }
    private var strangerFor = 0
    /// Seen once while the cap was already running.
    public var skipsChallenge = false
    /// The real cap carries on with leftover time as soon as it is on a head.
    private func resumeIfWorn() { if onHead, remaining > 0, !userPaused { running = true } }
    private var userPaused = false
    private var challengeMessage: Data {
        let status = storedRecord != nil ? "005" : (running ? "009" : remaining > 0 ? "017" : "004")
        return Data("C".utf8) + challenge + Self.bcd(String(format: "%03d", remaining) + status)
            + [0xFC, 0x0F, 0xE7, 0x57, 0x59, 0x88]   // trailing bytes seen on the real cap
    }

    public func disconnect() { authed = false; userPaused = false }

    public func write(_ data: Data) -> [Data] {
        written.append(data)
        if silent { return [] }
        if data == CapProtocol.hello {
            if authed { return [remainingMessage, Self.msg("B", "0100"), Self.msg("O", onHead ? "01" : "04")] }
            return [challengeMessage]
        }
        if data.count == 5, data.first == 0x4B {
            authed = data == CapProtocol.authReply(challenge: challenge)
            guard authed else { return [] }
            return announcesPairing ? [Self.msg("A", "07")] : readings
        }
        guard authed else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        switch text {
        case "KPHOTONMD":
            return announcesPairing ? readings : []
        case "SS":
            guard onHead else { return [Self.msg("A", "04")] }
            guard remaining > 0 else { return [Self.msg("A", "09")] }
            if running { return [remainingMessage] }   // no "A01" when already running
            if refusals > 0 { refusals -= 1; return [Self.msg("A", "09")] }
            running = true
            userPaused = false
            return [Self.msg("A", "01"), remainingMessage]
        case "PP":
            if ignoresPause { return [Self.msg("A", "02")] }
            running = false
            userPaused = true
            return [Self.msg("A", "02")]
        case "J01":
            if storedRecord != nil, sentRecordEnd { storedRecord = nil; sentRecordEnd = false }
            return [Self.msg("J", "01")]
        default:
            if text.hasPrefix("T"), let seconds = Int(text.dropFirst()) {
                remaining = seconds
                return [Self.msg("A", "05")]
            }
            guard text.hasPrefix("D"), text.count == 11 else { return [] }
            if running || (rejectsStartOverLeftover && remaining > 0) { return [] }
            stamp = String(text.dropFirst())
            return [Self.msg("A", "03")]
        }
    }

    /// Order and format seen on the real cap (firmware 71).
    private var readings: [Data] {
        [remainingMessage, Self.msg("B", "0080"), Self.msg("F", "0071"), Self.msg("O", onHead ? "01" : "04")] + recordTransfer()
    }
    private var sentRecordEnd = false
    private var remainingMessage: Data { Self.msg("R", String(format: "%04d", remaining)) }

    private func recordTransfer() -> [Data] {
        guard let s = storedRecord, !dropsRecordTransfer else { return [] }
        sentRecordEnd = true
        return [Self.msg("M", s), Self.msg("N", "0401310006000000" + "100000"),
                Data("N".utf8) + [UInt8](repeating: 0xFF, count: 8)]
    }

    public func putOn() -> [Data] {
        onHead = true
        resumeIfWorn()
        return authed ? [Self.msg("O", "01")] : []
    }
    public func takeOff() -> [Data] {
        onHead = false
        defer { running = false }
        return authed ? [Self.msg("O", running ? "05" : "04")] : []
    }

    /// Advance the cap's own clock. It keeps going whether or not a phone is connected.
    public func advance(_ seconds: Int) -> [Data] {
        strangerFor = authed ? 0 : strangerFor + seconds
        guard running else { return [] }
        litSeconds += min(seconds, remaining)
        if slowClock { skipTick.toggle(); if skipTick { return [] } }
        remaining = max(0, remaining - seconds)
        guard remaining == 0 else { return authed && remaining % 60 == 0 ? [remainingMessage] : [] }
        running = false
        storedRecord = stamp
        finishes += 1
        return authed ? [Self.msg("O", "13")] + recordTransfer() : []
    }
}
