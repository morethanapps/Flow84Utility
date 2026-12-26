import Foundation

struct SleepTimeout: RawRepresentable, Hashable, Identifiable, Sendable {
    static let range = 10...240
    let rawValue: Int
    var id: Int { rawValue }

    init?(rawValue: Int) {
        guard Self.range.contains(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    init?(input: String) {
        guard input.utf8.count <= 3, input.utf8.allSatisfy({ (48...57).contains($0) }),
            let minutes = Int(input)
        else { return nil }
        self.init(rawValue: minutes)
    }

    static let stock = Self(rawValue: 10)!
    static let halfHour = Self(rawValue: 30)!
    static let hour = Self(rawValue: 60)!
    static let twoHours = Self(rawValue: 120)!
    static let fourHours = Self(rawValue: 240)!
    static let presets = [stock, halfHour, hour, twoHours, fourHours]

    var title: String {
        if self == .stock { return "10분 (순정)" }
        let (hours, minutes) = rawValue.quotientAndRemainder(dividingBy: 60)
        if hours == 0 { return "\(minutes)분" }
        return minutes == 0 ? "\(hours)시간" : "\(hours)시간 \(minutes)분"
    }

    var expectedHash: String { Self.hashes[rawValue - Self.range.lowerBound] }

    static func ticks(minutes: Int) throws -> UInt32 {
        guard let value = UInt32(exactly: minutes) else { throw FirmwareError.timer }
        let (ticks, overflow) = value.multipliedReportingOverflow(by: 192_000)
        // The stock wrap can add one tick. Stay below the ambiguous half-period.
        guard !overflow, ticks > 0, ticks < (1 << 27) else { throw FirmwareError.timer }
        return ticks
    }
}
