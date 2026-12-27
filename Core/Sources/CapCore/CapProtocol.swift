import Foundation

/// The cap's wire protocol. Everything runs over one GATT characteristic: the app writes short
/// ASCII commands, the cap notifies with one ASCII letter followed by BCD digits.
///
/// Deliberately absent: the firmware/bootloader commands (they start with "I" 0x0E). Nothing in
/// this app may ever send those, because a half-finished flash could brick the cap.
public enum CapProtocol {
    public static let serviceUUID = "E302EA71-E690-4BAA-8CC4-82A9C2CD4694"
    public static let characteristicUUID = "573B2CBF-7ECE-4B3D-AA64-D63266688C3B"
    public static let fullSession = 600

    public static let hello = Data("W".utf8)
    public static let identify = Data("KPHOTONMD".utf8)
    public static let setDuration = Data("T600".utf8)
    public static let start = Data("SS".utf8)
    public static let pause = Data("PP".utf8)
    /// Tells the cap its stored session record was received, so it can delete it.
    public static let ackRecord = Data("J01".utf8)

    /// Sets the time left, never more than one full session.
    public static func correctRemaining(_ seconds: Int) -> Data {
        Data(String(format: "T%03d", min(max(seconds, 1), fullSession)).utf8)
    }

    /// Session start time, which the cap stores and later returns in its record.
    public static func stamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyMMddHHmm"
        return f.string(from: date)
    }

    /// Reply to the 4-byte challenge in the cap's "C" message.
    public static func authReply(challenge c: [UInt8]) -> Data {
        let r0 = c[0] &+ 66 &+ 6
        let r1 = (120 ^ c[3]) &+ 13
        let r2 = 41 &+ r0 &+ c[1] &+ 95
        let r3 = (36 ^ r1) &+ 71
        return Data([0x4B, r3, r2, r1, r0])
    }
}

public enum CapMessage: Equatable {
    case challenge([UInt8], remaining: Int, status: Int)
    case ack(Int)              // A
    case status(Int)           // O
    case remaining(Int)        // R
    case battery(Int)          // B
    case firmware(Int)         // F
    case recordHeader(String)  // M: session start, yyMMddHHmm
    case recordRow(completed: Int?, remaining: Int?)
    case recordEnd
    case other(String)

    public init?(_ data: Data) {
        guard let first = data.first else { return nil }
        let bytes = [UInt8](data.dropFirst())
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        // The cap sends decimal digits packed as hex, so 0x13 means 13.
        func digits(_ from: Int, _ to: Int) -> Int? {
            guard hex.count >= to else { return nil }
            let a = hex.index(hex.startIndex, offsetBy: from), b = hex.index(hex.startIndex, offsetBy: to)
            return Int(hex[a..<b])
        }
        func number(_ make: (Int) -> CapMessage) -> CapMessage { Int(hex).map(make) ?? .other(hex) }

        switch Character(UnicodeScalar(first)).uppercased() {
        case "C":
            let challenge = bytes.count >= 4 ? Array(bytes[0..<4]) : [0, 0, 0, 0]
            self = .challenge(challenge, remaining: digits(8, 11) ?? 0, status: digits(11, 14) ?? 4)
        case "A": self = number(CapMessage.ack)
        case "O": self = number(CapMessage.status)
        case "R": self = number(CapMessage.remaining)
        case "B": self = number(CapMessage.battery)
        case "F": self = number(CapMessage.firmware)
        case "M": self = .recordHeader(String(hex.prefix(10)))
        case "N":
            if bytes.count >= 8, bytes.allSatisfy({ $0 == 0xFF }) { self = .recordEnd }
            else { self = .recordRow(completed: digits(8, 12), remaining: digits(12, 16)) }
        default: self = .other(hex)
        }
    }
}
