//
//  Letter.swift
//  YN Scribe
//
//  The FITREP/EVAL Summary Letter (NAVPERS 1610/1, REV 09-2024), one per summary
//  group, ported from packages/core/src/letter.ts. Reports with an NOB promotion
//  recommendation are in no summary group; they go on a letter of their own for
//  each reporting senior and end date, with "NOB" for their trait average and
//  the breakout left blank.
//

import Foundation

struct SummaryLetterMember: Hashable {
    var evaluationId: String
    var lastName: String
    /// Last four digits of the member's SSN, or "" when there aren't four.
    var ssnLast4: String
    /// Member trait average to two places, or "NOB" on an NOB letter.
    var traitAverage: String
}

struct SummaryLetter: Hashable, Identifiable {
    enum Kind { case group, nob }

    /// The summary group's key, or "nob:…" for an NOB letter.
    var key: String
    var id: String { key }
    var kind: Kind
    var reportingSenior: ReportingSenior?
    /// Blocks 5–12. A value the reports don't all share is left blank.
    var paygrade: String
    var promotionStatus: String
    var designator: String
    var dutyStatus: String
    var billetSubcategory: String
    var reportType: String
    var memberUic: String
    var periodEnd: ISODate?
    /// Block 13. Nil on an NOB letter (left blank).
    var breakout: SummaryCounts?
    var members: [SummaryLetterMember]
    var average: Double?
    var reports: [Evaluation]

    var label: String {
        let rs = seniorName(reportingSenior)
        return "\(rs.isEmpty ? "(no reporting senior)" : rs) \(paygrade) \(formatNavyDate(periodEnd))".trimmed
    }
}

/// What the reporting senior fills in once for a batch of letters.
struct SummaryLetterDetails: Hashable {
    /// Submitted on time: true = YES, false = NO, nil = neither box.
    var onTime: Bool?
    var isicAddress = ""
    var isicUic = ""
    var email = ""
    var phone = ""

    init(onTime: Bool? = nil, isicAddress: String = "", isicUic: String = "", email: String = "", phone: String = "") {
        self.onTime = onTime
        self.isicAddress = isicAddress
        self.isicUic = isicUic
        self.email = email
        self.phone = phone
    }

    init(profile: SummaryProfile) {
        onTime = profile.onTimeYes ? true : profile.onTimeNo ? false : nil
        isicAddress = profile.isicAddress ?? ""
        isicUic = profile.isicUic ?? ""
        email = profile.email ?? ""
        phone = profile.phone ?? ""
    }
}

private func common(_ values: [String]) -> String {
    let set = Set(values.map(\.trimmed))
    return set.count == 1 ? set.first! : ""
}

private func ssnLast4(_ raw: String?) -> String {
    let digits = raw.trimmed.filter(\.isNumber)
    return digits.count >= 4 ? String(digits.suffix(4)) : ""
}

private func byName(_ a: Evaluation, _ b: Evaluation) -> Bool {
    let la = a.member.lastName.trimmed, lb = b.member.lastName.trimmed
    if la != lb { return la.localizedCompare(lb) == .orderedAscending }
    let fa = a.member.firstName.trimmed, fb = b.member.firstName.trimmed
    if fa != fb { return fa.localizedCompare(fb) == .orderedAscending }
    return ssnLast4(a.member.social) < ssnLast4(b.member.social)
}

private func dutyStatusText(_ reports: [Evaluation]) -> String {
    let present = Set(reports.map { $0.member.atType ?? .act })
    return AtType.allCases.filter(present.contains).map(\.rawValue).joined(separator: "/")
}

private func letter(_ kind: SummaryLetter.Kind, key: String, reports: [Evaluation], options: SummaryGroupOptions, group: SummaryGroup?) -> SummaryLetter {
    let lookups = options.lookups
    let sorted = reports.sorted(by: byName)
    let officers = reports.allSatisfy { $0.reportType == .fitRep }
    let enlisted = reports.allSatisfy { $0.reportType != .fitRep }
    let across = enlisted && reports.contains { groupsAcrossUICs($0, options.reportingSeniors) }
    let rs = reports.first?.reportingSenior
    let billets = reports.map { $0.billetSubcategory.trimmed.uppercased().isEmpty ? "NA" : $0.billetSubcategory.trimmed.uppercased() }
    let memberUic = enlisted ? (common(reports.map { $0.member.uic.trimmed.uppercased() }).nilIfEmpty ?? (across ? rs?.uic.trimmed.uppercased() ?? "" : "")) : ""
    return SummaryLetter(
        key: key,
        kind: kind,
        reportingSenior: rs,
        paygrade: group?.paygrade ?? common(reports.map { paygradeOrRate($0, lookups: lookups) }),
        promotionStatus: group?.promotionStatus ?? common(reports.map { $0.promotionStatus.trimmed.uppercased() }),
        designator: officers && !reports.contains(where: categorySpansDesignators) ? common(reports.map { $0.member.designator.trimmed }) : "",
        dutyStatus: kind == .group || Set(reports.map { $0.member.atType ?? .act }).count == 1 ? dutyStatusText(reports) : "",
        billetSubcategory: group?.billetSubcategory ?? common(billets),
        reportType: common(reports.map { $0.evalType.displayName.uppercased() }),
        memberUic: memberUic,
        periodEnd: reports.first?.periodEnd,
        breakout: group?.counts,
        members: sorted.map { e in
            SummaryLetterMember(evaluationId: e.id, lastName: e.member.lastName.trimmed.uppercased(), ssnLast4: ssnLast4(e.member.social),
                                traitAverage: kind == .nob ? "NOB" : formatAverage(memberTraitAverage(e)))
        },
        average: group?.stats.average,
        reports: sorted)
}

/// Every summary letter: one per summary group, then one per reporting senior and end date for NOB recommendations.
func summaryLetters(_ all: [Evaluation], options: SummaryGroupOptions = .init()) -> [SummaryLetter] {
    summaryGroups(all, options: options).map { letter(.group, key: $0.key, reports: $0.reports, options: options, group: $0) }
        + nobLetters(all, options: options)
}

/// Letters for reports with an NOB recommendation: one per reporting senior and end date, latest first.
func nobLetters(_ all: [Evaluation], options: SummaryGroupOptions = .init()) -> [SummaryLetter] {
    var buckets: [[Evaluation]] = []
    for e in all where !inSummaryGroup(e) {
        if let i = buckets.firstIndex(where: { b in
            let first = b[0]
            guard first.periodEnd == e.periodEnd else { return false }
            guard let a = first.reportingSenior, let c = e.reportingSenior else { return first.reportingSenior == nil && e.reportingSenior == nil }
            return a.isSame(as: c)
        }) {
            buckets[i].append(e)
        } else {
            buckets.append([e])
        }
    }
    buckets.sort { ($0[0].periodEnd ?? "") > ($1[0].periodEnd ?? "") }
    return buckets.map { letter(.nob, key: "nob:" + $0.map(\.id).sorted().joined(separator: ","), reports: $0, options: options, group: nil) }
}

// MARK: - Printing

enum LetterPDF {
    /// Members on the first page (23 rows a side) and on each continuation sheet (49 a side).
    static let firstRows = 23
    static let continuationRows = 49

    static func pageCount(members: Int) -> Int {
        let rest = max(0, members - 2 * firstRows)
        return 1 + (rest + 2 * continuationRows - 1) / (2 * continuationRows)
    }

    private static let measured: [Double] = [
        599.8, 589, 578.2, 567.4, 556.6, 545.8, 535, 524.2, 513.4, 502.6, 491.8, 480.2, 468.7, 457.2, 445.7, 434.9, 424.1, 413.3, 402.5, 391.7,
        380.9, 370.1, 359.3, 348.5, 337.7, 326.9, 316.1, 304.6, 293.8, 282.2, 271.4, 260.6, 249.1, 238.3, 227.5, 216.7, 205.2, 194.4, 183.6,
        172.8, 162, 151.2, 139.7, 128.9, 117.4, 106.6, 95.8, 85, 73.4, 61.9,
    ]

    private static func rowEdges(_ rows: Int) -> [Double] {
        var edges = Array(measured.prefix(rows + 1))
        if rows == 23 { edges[23] = 347.8 } // the first page's table ends above the lower section
        return edges
    }

    private static let halves: [(name: (Double, Double), ssn: (Double, Double), avg: (Double, Double))] = [
        ((16.6, 137.5), (137.5, 213.8), (213.8, 289.4)),
        ((296.6, 419.8), (419.8, 491), (491, 571)),
    ]

    /// Prints letters on the NAVPERS 1610/1, each with its continuation sheets, in the order given.
    static func render(_ letters: [SummaryLetter], details: SummaryLetterDetails, maskSSN: Bool = false, created: ISODate = todayISO()) throws -> PdfResult {
        guard !letters.isEmpty else { throw FormPDFError.nothingToPrint }
        guard let canvas = PDFCanvas(title: letters.count == 1 ? "Summary letter" : "Summary letters") else { throw FormPDFError.renderFailed }
        let template = try canvas.template("summary-letter")
        var overflow: [String] = []
        for l in letters {
            let pages = pageCount(members: l.members.count)
            var start = 0
            for n in 1...pages {
                let p = canvas.beginPage(from: template, page: n == 1 ? 1 : 2)
                var ink = Ink(fonts: canvas.fonts, minSize: 5)
                let edges = rowEdges(n == 1 ? firstRows : continuationRows)
                let room = 2 * (edges.count - 1)
                fillHeader(&ink, p, l, maskSSN: maskSSN)
                fillMembers(&ink, p, Array(l.members.dropFirst(start).prefix(room)), edges: edges)
                start += room
                if n == 1 { fillLowerSection(&ink, p, l, details: details, created: created, continued: pages > 1) }
                let num = "Page \(n) of \(pages)"
                p.draw(num, x: 571 - p.width(num, font: canvas.fonts.mono, size: 8), y: 45.1, size: 8, font: canvas.fonts.mono)
                canvas.endPage()
                for o in ink.overflow where !overflow.contains("\(l.label): \(o)") { overflow.append("\(l.label): \(o)") }
            }
        }
        return PdfResult(data: canvas.finish(), overflow: overflow)
    }

    private static func text(_ ink: inout Ink, _ p: PDFPage, _ value: String?, x: Double, y: Double, right: Double, block: String, size: Double = 9) {
        ink.line(p, value, x: x, y: y, right: right, block: block, size: size)
    }

    /// Text centred between left and right with its capitals centred between bottom and top.
    private static func cell(_ ink: Ink, _ p: PDFPage, _ value: String?, left: Double, right: Double, bottom: Double, top: Double, size: Double = 9) {
        ink.inBox(p, value, Box(x: left, y: bottom, w: right - left, h: top - bottom), size: size)
    }

    private static func lines(_ ink: inout Ink, _ p: PDFPage, _ values: [String], x: Double, top: Double, bottom: Double, right: Double, block: String) {
        let step = 9.0
        let room = Int(((top - bottom) / step).rounded(.down)) + 1
        if values.count > room, !ink.overflow.contains(block) { ink.overflow.append(block) }
        for (i, v) in values.prefix(room).enumerated() { text(&ink, p, v, x: x, y: top - Double(i) * step, right: right, block: block, size: 8) }
    }

    private static func fillHeader(_ ink: inout Ink, _ p: PDFPage, _ l: SummaryLetter, maskSSN: Bool) {
        let rs = l.reportingSenior
        let cols = [16.6, 182.2, 361.4, 457.2, 571]
        let rows: [(Double, [String?])] = [
            (727, [seniorName(rs), rs?.rank, formatSSN(rs?.ssn, mask: maskSSN), rs?.uic.trimmed.uppercased()]),
            (703, [l.paygrade, l.promotionStatus, l.designator, l.dutyStatus]),
            (677.5, [l.billetSubcategory, l.reportType, l.memberUic, formatNavyDate(l.periodEnd)]),
        ]
        let names = [
            ["Block 1 (reporting senior)", "Block 2 (grade)", "Block 3 (SSN)", "Block 4 (UIC)"],
            ["Block 5 (paygrade)", "Block 6 (promotion status)", "Block 7 (designator)", "Block 8 (duty status)"],
            ["Block 9 (billet subcategory)", "Block 10 (report type)", "Block 11 (member UIC)", "Block 12 (end date)"],
        ]
        for (r, (y, values)) in rows.enumerated() {
            for (c, v) in values.enumerated() {
                text(&ink, p, v, x: cols[c] + 6, y: y, right: cols[c + 1] - 3, block: names[r][c], size: 10)
            }
        }
        if let b = l.breakout {
            let xs = [162, 241.9, 324, 406.8, 489.6, 571]
            for (i, f) in SummaryCountField.allCases.enumerated() {
                cell(ink, p, String(b[f]), left: xs[i], right: xs[i + 1], bottom: 626.4, top: 658.1, size: 11)
            }
            cell(ink, p, String(b.total), left: 16.6, right: 162, bottom: 626.4, top: 658.1, size: 11)
        }
    }

    private static func fillMembers(_ ink: inout Ink, _ p: PDFPage, _ members: [SummaryLetterMember], edges: [Double]) {
        let rows = edges.count - 1
        for (i, m) in members.enumerated() {
            let half = halves[i / rows]
            let r = i % rows
            let top = edges[r], bottom = edges[r + 1]
            let y = bottom + (top - bottom - 8 * 0.57) / 2
            text(&ink, p, m.lastName, x: half.name.0 + 3, y: y, right: half.name.1 - 2, block: "\(m.lastName.isEmpty ? "(no name)" : m.lastName): last name", size: 8)
            cell(ink, p, m.ssnLast4, left: half.ssn.0, right: half.ssn.1, bottom: bottom, top: top, size: 8)
            cell(ink, p, m.traitAverage, left: half.avg.0, right: half.avg.1, bottom: bottom, top: top, size: 8)
        }
    }

    private static func fillLowerSection(_ ink: inout Ink, _ p: PDFPage, _ l: SummaryLetter, details: SummaryLetterDetails, created: ISODate, continued: Bool) {
        if details.onTime == true { cell(ink, p, "X", left: 180.3, right: 201.4, bottom: 324.7, top: 339.2, size: 11) }
        if details.onTime == false { cell(ink, p, "X", left: 227.1, right: 248.5, bottom: 324.7, top: 339.2, size: 11) }
        cell(ink, p, String(l.members.count), left: 491, right: 571, bottom: 295.2, top: 319.3, size: 11)
        if l.kind == .group { cell(ink, p, formatAverage(l.average), left: 491, right: 571, bottom: 270.3, top: 295.2, size: 11) }
        if continued { cell(ink, p, "X", left: 547.1, right: 570.7, bottom: 250.7, top: 264.9, size: 11) }

        let isic = details.isicAddress.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map(\.trimmed).filter { !$0.isEmpty }
        lines(&ink, p, isic, x: 22, top: 195, bottom: 158, right: 230, block: "ISIC address")
        text(&ink, p, details.isicUic.trimmed.uppercased(), x: 204, y: 208.6, right: 236, block: "ISIC UIC", size: 8)
        lines(&ink, p, addressLines(l.reportingSenior, withPhone: false), x: 22, top: 123, bottom: 84, right: 230, block: "Reporting senior address")
        text(&ink, p, details.email, x: 50, y: 62.4, right: 336, block: "E-mail", size: 8)
        text(&ink, p, details.phone, x: 50, y: 53.8, right: 336, block: "Phone", size: 8)
        text(&ink, p, formatNavyDate(created), x: 50, y: 45.1, right: 160, block: "Created", size: 8)
    }
}
