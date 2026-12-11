import Foundation

extension KeyedDecodingContainer where Key == AnyCodingKey {
    func firstString(_ names: [String]) -> String? {
        for name in names {
            if let value = try? decodeIfPresent(String.self, forKey: AnyCodingKey(stringValue: name)) {
                return value
            }
        }
        return nil
    }

    func firstInt(_ names: [String]) -> Int? {
        for name in names {
            if let value = try? decodeIfPresent(Int.self, forKey: AnyCodingKey(stringValue: name)) {
                return value
            }
            if let string = try? decodeIfPresent(String.self, forKey: AnyCodingKey(stringValue: name)),
               let value = Int(string) {
                return value
            }
        }
        return nil
    }

    func firstInt64(_ names: [String]) -> Int64? {
        for name in names {
            if let value = try? decodeIfPresent(Int64.self, forKey: AnyCodingKey(stringValue: name)) {
                return value
            }
            if let string = try? decodeIfPresent(String.self, forKey: AnyCodingKey(stringValue: name)),
               let value = Int64(string) {
                return value
            }
        }
        return nil
    }

    func firstBool(_ names: [String]) -> Bool? {
        for name in names {
            if let value = try? decodeIfPresent(Bool.self, forKey: AnyCodingKey(stringValue: name)) {
                return value
            }
        }
        return nil
    }
}

extension Date {
    static func fromUnixMilliseconds(_ value: Int64?) -> Date? {
        guard let value else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(value) / 1000.0)
    }

    var unixMilliseconds: Int64 {
        Int64((timeIntervalSince1970 * 1000.0).rounded())
    }
}
