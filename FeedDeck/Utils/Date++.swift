//
//  Date++.swift
//  SwiftRSS
//
//  Created by Zabir Raihan on 06/09/2025.
//

import Foundation

extension Date {
    var publishedFormat: String {
        let calendar = Calendar.current
        let now = Date()
        
        if calendar.isDate(self, inSameDayAs: now) {
            return self.formatted(date: .omitted, time: .shortened)
        } else {
            return self.formatted(.dateTime.day().month(.abbreviated))
        }
    }
}

// Called from feed parsing off the main actor. DateFormatter and ISO8601DateFormatter are thread-safe
// for parsing (iOS 7+/macOS 10.9+); ISO8601DateFormatter is just not marked Sendable in the SDK.
nonisolated enum RFCDate {
    nonisolated(unsafe) private static let iso8601: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    
    nonisolated(unsafe) private static let iso8601NoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    
    private static let rfc1123: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return df
    }()
    
    private static let rfc1123NoDay: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "dd MMM yyyy HH:mm:ss Z"
        return df
    }()
    
    private static let rfc1123NoSeconds: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "EEE, dd MMM yyyy HH:mm Z"
        return df
    }()
    
    // Common alternative formats
    private static let iso8601Basic: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return df
    }()

    // Plain date (used by dc:date in RSS 1.0/RDF feeds, e.g. "2026-04-06")
    private static let plainDate: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    static func parse(_ s: String) -> Date? {
        var trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)

        // Well-formed strings in the formats below are decoded straight from their bytes, hundreds of
        // times faster than a formatter. Anything else falls through to the formatters.
        if let d = trimmed.withUTF8({ fastParse($0) }) { return d }

        // Every format below starts with either a digit or a day name, so skip the ones that can't match.
        guard let first = trimmed.utf8.first else { return nil }
        let digitFirst = isDigit(first)
        let letterFirst = (first | 0x20) >= UInt8(ascii: "a") && (first | 0x20) <= UInt8(ascii: "z")

        // 1. RFC1123 - Most common in RSS feeds (pubDate)
        if !digitFirst, let d = rfc1123.date(from: trimmed) { return d }
        
        // 2. ISO8601 with fractional seconds - Common in Atom feeds
        if !letterFirst, let d = iso8601.date(from: trimmed) { return d }
        
        // 3. ISO8601 without fractional seconds - Also common in Atom
        if !letterFirst, let d = iso8601NoFractional.date(from: trimmed) { return d }
        
        // 4. ISO8601 basic format - Less common but still used
        if !letterFirst, let d = iso8601Basic.date(from: trimmed) { return d }
        
        // 5. RFC1123 without seconds - Rare variant
        if !digitFirst, let d = rfc1123NoSeconds.date(from: trimmed) { return d }
        
        // 6. RFC1123 without day name - Very rare
        if !letterFirst, let d = rfc1123NoDay.date(from: trimmed) { return d }

        // 7. Plain date (yyyy-MM-dd) - Used by dc:date in RDF feeds
        if !letterFirst, let d = plainDate.date(from: trimmed) { return d }

        return nil
    }

    // MARK: - Fast path

    /// Decodes the plain shapes of the formats above without a formatter:
    /// `EEE, d MMM yyyy HH:mm[:ss] zone`, `d MMM yyyy HH:mm:ss zone` (zone `±hhmm` or `GMT`),
    /// `yyyy-MM-dd'T'HH:mm:ss[.fraction](Z|±hh:mm|±hhmm)` and `yyyy-MM-dd`.
    /// Returns nil for anything else, including out-of-range fields, so the formatters decide those.
    private static func fastParse(_ b: UnsafeBufferPointer<UInt8>) -> Date? {
        guard b.count >= 10 else { return nil }
        return isDigit(b[0]) && b[4] == UInt8(ascii: "-") ? fastISO(b) : fastRFC(b)
    }

    private static func fastISO(_ b: UnsafeBufferPointer<UInt8>) -> Date? {
        var i = 0
        guard let y = digits(b, &i, 4), skip(b, &i, "-"), let mo = digits(b, &i, 2), skip(b, &i, "-"),
              let d = digits(b, &i, 2) else { return nil }
        if i == b.count { return date(y, mo, d, 0, 0, 0, offset: 0) }

        guard skip(b, &i, "T"), let h = digits(b, &i, 2), skip(b, &i, ":"), let mi = digits(b, &i, 2),
              skip(b, &i, ":"), let sec = digits(b, &i, 2) else { return nil }
        // Fractional seconds keep millisecond precision, truncated, like ISO8601DateFormatter.
        var ms = 0
        if skip(b, &i, ".") {
            var count = 0
            while i < b.count, isDigit(b[i]) {
                if count < 3 { ms = ms * 10 + Int(b[i] - 48) }
                count += 1
                i += 1
            }
            guard (1...9).contains(count) else { return nil }
            while count < 3 { ms *= 10; count += 1 }
        }

        let offset: Int
        if skip(b, &i, "Z") {
            offset = 0
        } else {
            guard i < b.count, b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-") else { return nil }
            let sign = b[i] == UInt8(ascii: "-") ? -1 : 1
            i += 1
            guard let oh = digits(b, &i, 2) else { return nil }
            _ = skip(b, &i, ":")
            guard let om = digits(b, &i, 2), oh < 24, om < 60 else { return nil }
            offset = sign * (oh * 3600 + om * 60)
        }
        guard i == b.count else { return nil }
        return date(y, mo, d, h, mi, sec, ms: ms, offset: offset)
    }

    private static func fastRFC(_ b: UnsafeBufferPointer<UInt8>) -> Date? {
        var i = 0
        // The formatters ignore the day name, even when it is the wrong day.
        let hasDayName = !isDigit(b[0])
        if hasDayName {
            guard name(b, &i, in: "SunMonTueWedThuFriSat") != nil, skip(b, &i, ","), skip(b, &i, " ") else { return nil }
        }
        guard let d = digits(b, &i, 2) ?? digits(b, &i, 1), skip(b, &i, " "),
              let mo = name(b, &i, in: "JanFebMarAprMayJunJulAugSepOctNovDec"), skip(b, &i, " "),
              let y = digits(b, &i, 4), skip(b, &i, " "),
              let h = digits(b, &i, 2), skip(b, &i, ":"), let mi = digits(b, &i, 2) else { return nil }
        var sec = 0
        if skip(b, &i, ":") {
            guard let s = digits(b, &i, 2) else { return nil }
            sec = s
        } else if !hasDayName {
            return nil // no formatter accepts a time without seconds when the day name is missing
        }
        guard skip(b, &i, " ") else { return nil }

        let offset: Int
        if b.count - i == 3, name(b, &i, in: "GMT") != nil {
            offset = 0
        } else {
            guard b.count - i == 5, b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-") else { return nil }
            let sign = b[i] == UInt8(ascii: "-") ? -1 : 1
            i += 1
            guard let oh = digits(b, &i, 2), let om = digits(b, &i, 2), oh < 24, om < 60 else { return nil }
            offset = sign * (oh * 3600 + om * 60)
        }
        return date(y, mo + 1, d, h, mi, sec, offset: offset)
    }

    /// Builds the date after checking every field is in range.
    private static func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int, ms: Int = 0, offset: Int) -> Date? {
        let leap = y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)
        let monthDays = mo == 2 ? (leap ? 29 : 28) : (mo == 4 || mo == 6 || mo == 9 || mo == 11 ? 30 : 31)
        guard (1601...9999).contains(y), (1...12).contains(mo), (1...monthDays).contains(d),
              h < 24, mi < 60, s < 60 else { return nil }

        // Days since 1970-01-01 in the proleptic Gregorian calendar (Howard Hinnant's days_from_civil).
        let yy = mo <= 2 ? y - 1 : y
        let era = yy / 400, yoe = yy % 400
        let doy = (153 * (mo > 2 ? mo - 3 : mo + 9) + 2) / 5 + d - 1
        let days = era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468

        let seconds = days * 86_400 + h * 3600 + mi * 60 + s - offset
        // Same arithmetic as the formatters (milliseconds since 1970, then seconds since 2001), so results match exactly.
        return Date(timeIntervalSinceReferenceDate: Double(seconds * 1000 + ms) / 1000 - Date.timeIntervalBetween1970AndReferenceDate)
    }

    private static func isDigit(_ c: UInt8) -> Bool { c >= UInt8(ascii: "0") && c <= UInt8(ascii: "9") }

    private static func skip(_ b: UnsafeBufferPointer<UInt8>, _ i: inout Int, _ c: Unicode.Scalar) -> Bool {
        guard i < b.count, b[i] == UInt8(ascii: c) else { return false }
        i += 1
        return true
    }

    /// The number in the next `count` bytes, if they are all ASCII digits.
    private static func digits(_ b: UnsafeBufferPointer<UInt8>, _ i: inout Int, _ count: Int) -> Int? {
        guard b.count - i >= count else { return nil }
        var value = 0
        for j in i..<i + count {
            guard isDigit(b[j]) else { return nil }
            value = value * 10 + Int(b[j] - 48)
        }
        i += count
        return value
    }

    /// Index of the 3-letter name at `i` within `names`, a concatenation of 3-letter names.
    private static func name(_ b: UnsafeBufferPointer<UInt8>, _ i: inout Int, in names: StaticString) -> Int? {
        guard b.count - i >= 3 else { return nil }
        let p = names.utf8Start
        for n in 0..<names.utf8CodeUnitCount / 3 where p[3 * n] == b[i] && p[3 * n + 1] == b[i + 1] && p[3 * n + 2] == b[i + 2] {
            i += 3
            return n
        }
        return nil
    }
}
