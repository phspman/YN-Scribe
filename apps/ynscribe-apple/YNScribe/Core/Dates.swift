//
//  Dates.swift
//  YN Scribe
//
//  Calendar-date helpers (packages/core/src/dates.ts). Report dates are plain
//  `YYYY-MM-DD` strings so they never drift across time zones.
//

import Foundation

struct DateParts: Hashable, Comparable {
    var year: Int
    var month: Int // 1–12
    var day: Int

    static func < (a: DateParts, b: DateParts) -> Bool { compareDates(a, b) < 0 }
}

private let monthNames = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]

private var utcCalendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

func parseISODate(_ value: ISODate?) -> DateParts? {
    guard let value, value.count == 10 else { return nil }
    let parts = value.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
          let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
          parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) else { return nil }
    guard (1...12).contains(m), d >= 1, d <= daysInMonth(year: y, month: m) else { return nil }
    return DateParts(year: y, month: m, day: d)
}

func formatISODate(_ p: DateParts) -> ISODate {
    String(format: "%04d-%02d-%02d", p.year, p.month, p.day)
}

func daysInMonth(year: Int, month: Int) -> Int {
    let date = utcCalendar.date(from: DateComponents(year: year, month: month, day: 1))!
    return utcCalendar.range(of: .day, in: .month, for: date)!.count
}

private func dayNumber(_ p: DateParts) -> Int {
    let date = utcCalendar.date(from: DateComponents(year: p.year, month: p.month, day: p.day))!
    return Int((date.timeIntervalSince1970 / 86_400).rounded())
}

/// Whole days from `a` to `b` (negative if `b` is earlier).
func daysBetween(_ a: DateParts, _ b: DateParts) -> Int { dayNumber(b) - dayNumber(a) }

func compareDates(_ a: DateParts, _ b: DateParts) -> Int { dayNumber(a) - dayNumber(b) }

/// Adds months, clamping the day to the end of the target month (Jan 31 + 1 month = Feb 28/29).
func addMonths(_ p: DateParts, _ months: Int) -> DateParts {
    let index = p.year * 12 + (p.month - 1) + months
    let year = Int((Double(index) / 12).rounded(.down))
    let month = index - year * 12 + 1
    return DateParts(year: year, month: month, day: min(p.day, daysInMonth(year: year, month: month)))
}

/// Whole months plus leftover days from `start` to `end`.
func monthDaySpan(_ start: DateParts, _ end: DateParts) -> (months: Int, days: Int) {
    var months = (end.year - start.year) * 12 + (end.month - start.month)
    if end.day < start.day { months -= 1 }
    let anchor = addMonths(start, months)
    return (months, daysBetween(anchor, end))
}

/// `30SEP` style.
func formatDayMonth(_ p: DateParts) -> String { String(format: "%02d", p.day) + monthNames[p.month - 1] }

/// `SEP30` style, as used by DTE PerDates.
func formatMonthDay(_ p: DateParts) -> String { monthNames[p.month - 1] + String(format: "%02d", p.day) }

/// NAVFIT98A print style, `24OCT01` (YYMMMDD).
func formatNavyDate(_ value: ISODate?) -> String {
    guard let p = parseISODate(value) else { return "" }
    return String(format: "%02d", p.year % 100) + monthNames[p.month - 1] + String(format: "%02d", p.day)
}

/// Today in the user's time zone, as `YYYY-MM-DD`.
func todayISO() -> ISODate { isoDate(from: Date()) }

/// A local calendar date as `YYYY-MM-DD`.
func isoDate(from date: Date) -> ISODate {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
    return formatISODate(DateParts(year: c.year!, month: c.month!, day: c.day!))
}

/// Noon local time on the ISO date, for date pickers (noon keeps it on the same day in any zone).
func localDate(from value: ISODate?) -> Date? {
    guard let p = parseISODate(value) else { return nil }
    return Calendar.current.date(from: DateComponents(year: p.year, month: p.month, day: p.day, hour: 12))
}
