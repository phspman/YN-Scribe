//
//  JSValues.swift
//  YN Scribe
//
//  Small JavaScript behaviours the `.accdb` import and export rely on, so
//  this app turns the same database into the same values as the web version:
//  String.prototype.trim, Number(string), String(number), toFixed, and the
//  calendar arithmetic of Date.UTC.
//

import Foundation

enum JS {
    /// JavaScript's whitespace and line terminators, which `trim()` removes.
    private static func isTrimmable(_ u: UInt16) -> Bool {
        switch u {
        case 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0xA0, 0x1680, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
        case 0x2000...0x200A: true
        default: false
        }
    }

    /// `String.prototype.trim()`.
    static func trim(_ s: String) -> String {
        let units = Array(s.utf16)
        var start = 0, end = units.count
        while start < end, isTrimmable(units[start]) { start += 1 }
        while end > start, isTrimmable(units[end - 1]) { end -= 1 }
        if start == 0 && end == units.count { return s }
        return String(decoding: units[start..<end], as: UTF16.self)
    }

    /// Length in UTF-16 code units, as JavaScript counts it.
    static func length(_ s: String) -> Int { s.utf16.count }

    /// The first `n` UTF-16 code units, like `s.slice(0, n)`.
    static func prefix(_ s: String, _ n: Int) -> String {
        let units = s.utf16
        guard units.count > n else { return s }
        return String(decoding: units.prefix(n), as: UTF16.self)
    }

    /// `Number(string)`: NaN when it isn't a number; blank is 0.
    static func number(_ s: String) -> Double {
        let t = trim(s)
        if t.isEmpty { return 0 }
        switch t {
        case "Infinity", "+Infinity": return .infinity
        case "-Infinity": return -.infinity
        default: break
        }
        let lower = t.lowercased()
        for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where lower.hasPrefix(prefix) {
            let digits = lower.dropFirst(2)
            guard !digits.isEmpty else { return .nan }
            var value = 0.0
            for ch in digits {
                guard let d = ch.hexDigitValue, d < radix else { return .nan }
                value = value * Double(radix) + Double(d)
            }
            return value
        }
        // Decimal: [+-] digits [. digits] [e [+-] digits], with digits on at least one side of the point.
        var sawDigit = false, i = t.startIndex
        let chars = t
        func digits() { while i < chars.endIndex, chars[i].isASCII, chars[i].isNumber { sawDigit = true; i = chars.index(after: i) } }
        if i < chars.endIndex, chars[i] == "+" || chars[i] == "-" { i = chars.index(after: i) }
        digits()
        if i < chars.endIndex, chars[i] == "." { i = chars.index(after: i); digits() }
        guard sawDigit else { return .nan }
        if i < chars.endIndex, chars[i] == "e" || chars[i] == "E" {
            i = chars.index(after: i)
            if i < chars.endIndex, chars[i] == "+" || chars[i] == "-" { i = chars.index(after: i) }
            var expDigit = false
            while i < chars.endIndex, chars[i].isASCII, chars[i].isNumber { expDigit = true; i = chars.index(after: i) }
            guard expDigit else { return .nan }
        }
        guard i == chars.endIndex else { return .nan }
        return Double(t) ?? .nan
    }

    /// `String(number)` (Number::toString).
    static func string(_ d: Double) -> String {
        if d.isNaN { return "NaN" }
        if d.isInfinite { return d < 0 ? "-Infinity" : "Infinity" }
        if d == 0 { return "0" }
        let sign = d < 0 ? "-" : ""
        // Swift prints the shortest round-trip digits too; take them and lay them out the JavaScript way.
        var text = "\(abs(d))"
        var exponent = 0
        if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            exponent = Int(text[text.index(after: e)...]) ?? 0
            text = String(text[..<e])
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let intPart = String(parts[0]), fracPart = parts.count > 1 ? String(parts[1]) : ""
        var digits = intPart + fracPart
        // value = 0.digits × 10^n
        var n = intPart.count + exponent
        while digits.hasPrefix("0") { digits.removeFirst(); n -= 1 }
        while digits.hasSuffix("0") { digits.removeLast() }
        let k = digits.count
        let out: String
        if k <= n && n <= 21 {
            out = digits + String(repeating: "0", count: n - k)
        } else if 0 < n && n <= 21 {
            let idx = digits.index(digits.startIndex, offsetBy: n)
            out = digits[..<idx] + "." + digits[idx...]
        } else if -6 < n && n <= 0 {
            out = "0." + String(repeating: "0", count: -n) + digits
        } else {
            let e = n - 1
            let mantissa = k == 1 ? digits : String(digits.prefix(1)) + "." + digits.dropFirst()
            out = mantissa + "e" + (e >= 0 ? "+" : "-") + String(abs(e))
        }
        return sign + out
    }

    /// `number.toFixed(places)`: rounds the exact binary value half up, as JavaScript does.
    static func toFixed(_ d: Double, _ places: Int) -> String {
        if d.isNaN { return "NaN" }
        if abs(d) >= 1e21 { return string(d) }
        let negative = d < 0
        // The exact decimal expansion of the double (every double has a finite one).
        let exact = String(format: "%.1100f", abs(d))
        let parts = exact.split(separator: ".")
        var digits = Array(parts[0]) + Array(parts.count > 1 ? parts[1].prefix(places) : "")
        let intCount = parts[0].count
        let next = parts.count > 1 ? parts[1].dropFirst(places).first : nil
        if let next, next >= "5" {
            var i = digits.count - 1
            while i >= 0 {
                if digits[i] == "9" { digits[i] = "0"; i -= 1 } else { digits[i] = Character(String(digits[i].wholeNumberValue! + 1)); break }
            }
            if i < 0 { digits.insert("1", at: 0) }
        }
        let carry = digits.count - (intCount + places)
        let whole = String(digits[0..<(intCount + carry)])
        let frac = String(digits[(intCount + carry)...])
        let body = places > 0 ? whole + "." + frac : whole
        return (negative ? "-" : "") + body
    }

    /// `Math.round`: halves go up.
    static func round(_ d: Double) -> Double { (d + 0.5).rounded(.down) }

    /// Two's-complement wrap of a finite number to `bits`, like DataView's setInt32/ToInt32.
    static func wrap(_ d: Double, bits: Int) -> UInt64 {
        guard d.isFinite else { return 0 }
        let t = d.rounded(.towardZero)
        let modulus = pow(2.0, Double(bits))
        var m = fmod(t, modulus)
        if m < 0 { m += modulus }
        return bits == 64 ? UInt64(m) : UInt64(m) & ((1 << UInt64(bits)) - 1)
    }

    // MARK: Calendar (proleptic Gregorian, UTC)

    /// Days since 1970-01-01 for a civil date (month 1–12).
    static func daysFromCivil(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    /// The civil date of a day count since 1970-01-01.
    static func civilFromDays(_ z0: Int) -> (year: Int, month: Int, day: Int) {
        let z = z0 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let day = doy - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }

    /// `Date.UTC(year, monthIndex, day, h, m, s)` in milliseconds, with its overflow rules (years 0–99 mean 1900–1999).
    static func dateUTC(_ year: Int, _ monthIndex: Int, _ day: Int, _ h: Int = 0, _ m: Int = 0, _ s: Int = 0) -> Double {
        let yr = (0...99).contains(year) ? 1900 + year : year
        let y = yr + Int((Double(monthIndex) / 12).rounded(.down))
        let mi = ((monthIndex % 12) + 12) % 12
        let days = daysFromCivil(y, mi + 1, 1) + (day - 1)
        return Double(days) * 86_400_000 + Double(h * 3_600_000 + m * 60_000 + s * 1000)
    }

    /// The UTC calendar date of a JavaScript time value, or nil for an invalid Date.
    static func utcDate(milliseconds ms: Double) -> (year: Int, month: Int, day: Int)? {
        guard ms.isFinite, abs(ms) <= 8.64e15 else { return nil }
        return civilFromDays(Int((ms / 86_400_000).rounded(.down)))
    }
}
