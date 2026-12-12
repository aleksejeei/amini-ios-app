import Foundation

extension Date {
    static func fromUnixMilliseconds(_ value: Int64?) -> Date? {
        guard let value else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(value) / 1000.0)
    }

    var unixMilliseconds: Int64 {
        Int64((timeIntervalSince1970 * 1000.0).rounded())
    }
}
