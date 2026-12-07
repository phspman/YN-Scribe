//
//  FormPDF.swift
//  YN Scribe
//
//  Fills the official NAVPERS forms (FITREP 1610/2, EVAL 1616/26, CHIEFEVAL
//  1616/27, REV 05-2025), ported from packages/core/src/pdf.ts. The blank forms
//  are packages/core/forms/*.pdf, bundled from there; values are drawn over them
//  in Courier New as NAVFIT98A prints them. Coordinates are PDF points from the
//  bottom-left of a US Letter page.
//

import CoreGraphics
import CoreText
import Foundation

struct PdfResult {
    var data: Data
    /// Blocks whose text did not fit and was cut off, e.g. "Block 41 (comments)".
    var overflow: [String]
}

enum FormPDFError: LocalizedError {
    case noFormType, missingTemplate(String), nothingToPrint, renderFailed

    var errorDescription: String? {
        switch self {
        case .noFormType: "This report has no form type (FITREP, EVAL or CHIEFEVAL), so it can't be printed."
        case .missingTemplate(let name): "The \(name) form template is missing from the app."
        case .nothingToPrint: "There are no reports to print."
        case .renderFailed: "The PDF couldn't be made."
        }
    }
}

struct PdfOptions {
    /// Print SSNs as ***-**-1234 (working copies). The form needs the full SSN.
    var maskSSN = false
    /// Summary group size and average. Left blank when absent.
    var summaryGroup: SummaryGroupStats?
    var lookups: LookupCatalog = .dte
}

enum FormKind: String {
    case fitrep, eval, chiefeval

    init?(_ reportType: ReportType) {
        switch reportType {
        case .fitRep: self = .fitrep
        case .eval: self = .eval
        case .chiefEval: self = .chiefeval
        case .unknown: return nil
        }
    }
}

// MARK: - Fonts and the drawing surface

struct PDFFonts {
    let mono = CTFontCreateWithName("CourierNewPSMT" as CFString, 12, nil)
    let serif = CTFontCreateWithName("TimesNewRomanPSMT" as CFString, 12, nil)
    let serifBold = CTFontCreateWithName("TimesNewRomanPS-BoldMT" as CFString, 12, nil)
}

/// A PDF being written page by page, with the blank-form templates it copies.
final class PDFCanvas {
    let data = NSMutableData()
    let context: CGContext
    let fonts = PDFFonts()
    private var templates: [String: CGPDFDocument] = [:]

    init?(title: String) {
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let info: [CFString: Any] = [kCGPDFContextTitle: title, kCGPDFContextCreator: "YN Scribe"]
        guard let ctx = CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary) else { return nil }
        context = ctx
    }

    func template(_ name: String) throws -> CGPDFDocument {
        if let t = templates[name] { return t }
        guard let url = Bundle.main.url(forResource: name, withExtension: "pdf"),
              let doc = CGPDFDocument(url as CFURL) else { throw FormPDFError.missingTemplate(name) }
        templates[name] = doc
        return doc
    }

    /// Starts a page that is a copy of `page` (1-based) of a template.
    func beginPage(from template: CGPDFDocument, page number: Int) -> PDFPage {
        let page = template.page(at: number)
        var box = page?.getBoxRect(.mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        let info = [kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary
        context.beginPDFPage(info)
        if let page { context.drawPDFPage(page) }
        return PDFPage(canvas: self)
    }

    func endPage() { context.endPDFPage() }

    func finish() -> Data {
        context.closePDF()
        return data as Data
    }
}

/// Drawing on the current page.
struct PDFPage {
    let canvas: PDFCanvas
    var ctx: CGContext { canvas.context }

    func width(_ text: String, font: CTFont, size: Double) -> Double {
        text.count == 0 ? 0 : Double(CTLineGetTypographicBounds(line(text, font: font, size: size), nil, nil, nil))
    }

    private func line(_ text: String, font: CTFont, size: Double) -> CTLine {
        let sized = CTFontCreateCopyWithAttributes(font, size, nil, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): sized,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
            // No kerning or ligatures, as the web version's pdf-lib sets type, so lines measure and wrap the same.
            NSAttributedString.Key(kCTKernAttributeName as String): 0,
            NSAttributedString.Key(kCTLigatureAttributeName as String): 0,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    }

    func draw(_ text: String, x: Double, y: Double, size: Double, font: CTFont) {
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line(text, font: font, size: size), ctx)
        ctx.restoreGState()
    }
}

// MARK: - Rendering reports

enum FormPDF {
    /// Renders reports onto their forms, in the order given. Overflow entries are prefixed with the member's name when there are several.
    static func render(_ evaluations: [Evaluation], options: (Evaluation) -> PdfOptions = { _ in PdfOptions() }) throws -> PdfResult {
        guard !evaluations.isEmpty else { throw FormPDFError.nothingToPrint }
        let title = evaluations.count == 1
            ? "\(evaluations[0].reportType.displayName) \(memberName(evaluations[0]))".trimmed
            : "YN Scribe reports"
        guard let canvas = PDFCanvas(title: title) else { throw FormPDFError.renderFailed }
        var overflow: [String] = []
        for e in evaluations {
            let o = try append(e, to: canvas, options: options(e))
            overflow += evaluations.count == 1 ? o : o.map { "\(memberName(e).isEmpty ? "(no name)" : memberName(e)): \($0)" }
        }
        return PdfResult(data: canvas.finish(), overflow: overflow)
    }

    private static func append(_ e: Evaluation, to canvas: PDFCanvas, options: PdfOptions) throws -> [String] {
        guard let kind = FormKind(e.reportType) else { throw FormPDFError.noFormType }
        let template = try canvas.template(kind.rawValue)
        var f = FormFiller(e: e, options: options, kind: kind, fonts: canvas.fonts)

        let p1 = canvas.beginPage(from: template, page: 1)
        f.fillHeader(p1)
        f.fillPage1(p1)
        if kind == .chiefeval { f.fillChiefTraits(p1, page: 1) } else { f.fillTraitBoxes(p1, page: 1) }
        canvas.endPage()

        let p2 = canvas.beginPage(from: template, page: 2)
        f.fillHeader(p2)
        if kind == .chiefeval { f.fillChiefTraits(p2, page: 2) } else { f.fillTraitBoxes(p2, page: 2) }
        switch kind {
        case .fitrep: f.fillFitrepPage2(p2)
        case .eval: f.fillEvalPage2(p2)
        case .chiefeval: f.fillChiefPage2(p2)
        }
        canvas.endPage()
        return f.overflow
    }
}

// MARK: - Values

func memberName(_ e: Evaluation) -> String {
    let m = e.member
    let given = [m.firstName, m.middleInitial ?? "", m.suffix ?? ""].map(\.trimmed).filter { !$0.isEmpty }.joined(separator: " ")
    return [m.lastName.trimmed, given].filter { !$0.isEmpty }.joined(separator: ", ")
}

/// 123-45-6789, or ***-**-6789 when masking. Anything that isn't nine digits prints as entered.
func formatSSN(_ raw: String?, mask: Bool = false) -> String {
    let value = raw.trimmed
    guard !value.isEmpty else { return "" }
    let digits = Array(value.filter(\.isNumber))
    guard digits.count == 9 else { return mask ? (digits.count >= 4 ? "***-**-\(String(digits.suffix(4)))" : "***") : value }
    return mask ? "***-**-\(String(digits[5...]))" : "\(String(digits[0..<3]))-\(String(digits[3..<5]))-\(String(digits[5...]))"
}

/// Block 22: LAST, F M.
func seniorName(_ rs: ReportingSenior?) -> String {
    guard let rs else { return "" }
    let initials = [rs.first, rs.middleInitial].map(\.trimmed).filter { !$0.isEmpty }.joined(separator: " ")
    return [rs.last.trimmed, initials].filter { !$0.isEmpty }.joined(separator: ", ")
}

/// Block 44/48/51 address lines. The legacy one-field address wins, as in NAVFIT98A.
func addressLines(_ rs: ReportingSenior?, withPhone: Bool = true) -> [String] {
    guard let rs else { return [] }
    var lines: [String] = []
    if !rs.address.isBlank && rs.address1.isBlank {
        lines += rs.address!.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n").map(\.trimmed).filter { !$0.isEmpty }
    } else {
        for l in [rs.address1, rs.address2] where !l.isBlank { lines.append(l.trimmed) }
        let cityState = [rs.city.trimmed, rs.state.trimmed].filter { !$0.isEmpty }.joined(separator: ", ")
        let last = [cityState, rs.zipCode.trimmed].filter { !$0.isEmpty }.joined(separator: " ")
        if !last.isEmpty { lines.append(last) }
    }
    if withPhone {
        if !rs.phone.isBlank { lines.append("Phone: \(rs.phone.trimmed)") }
        if !rs.dsn.isBlank { lines.append("DSN: \(rs.dsn.trimmed)") }
    }
    return lines
}

private func regularSeniorLine(_ e: Evaluation) -> String {
    let initials = [e.rrsFirstInitial, e.rrsMiddleInitial].map(\.trimmed).filter { !$0.isEmpty }.joined(separator: " ")
    let name = [e.rrsLastName.trimmed, initials].filter { !$0.isEmpty }.joined(separator: ", ")
    return [name, e.rrsGrade.trimmed, e.rrsCommand.trimmed, e.rrsUIC.trimmed].filter { !$0.isEmpty }.joined(separator: ", ")
}

private func markText(_ score: Int?) -> String {
    guard let score else { return "" }
    return score == 0 ? "NOB" : String(format: "%.1f", Double(score))
}

// MARK: - Shared drawing helpers

struct Box { var x: Double; var y: Double; var w: Double; var h: Double }

struct Area {
    var x: Double
    /// Baseline of the first line.
    var top: Double
    var right: Double
    /// Lowest baseline allowed.
    var bottom: Double
    /// x of the first line, when it starts beside something (block 29's duty box).
    var firstX: Double?
}

struct Ink {
    let fonts: PDFFonts
    var overflow: [String] = []
    let valueSize: Double = 12
    let minSize: Double

    init(fonts: PDFFonts, minSize: Double = 6) {
        self.fonts = fonts
        self.minSize = minSize
    }

    /// One line of text starting at x, shrunk to fit before `right`, then cut off with the block recorded as overflowing.
    mutating func line(_ p: PDFPage, _ value: String?, x: Double, y: Double, right: Double, block: String, size: Double = 12, font: CTFont? = nil) {
        let font = font ?? fonts.mono
        var text = printable((value ?? "").replacingOccurrences(of: #"\s*\n\s*"#, with: " ", options: .regularExpression).trimmed)
        guard !text.isEmpty else { return }
        let width = right - x
        var s = size
        while s > minSize && p.width(text, font: font, size: s) > width { s -= 0.5 }
        if p.width(text, font: font, size: s) > width {
            while !text.isEmpty && p.width(text, font: font, size: s) > width { text.removeLast() }
            if !overflow.contains(block) { overflow.append(block) }
        }
        p.draw(text, x: x, y: y, size: s, font: font)
    }

    /// Text centred on cx.
    func centered(_ p: PDFPage, _ value: String?, cx: Double, y: Double, size: Double = 12, font: CTFont? = nil) {
        let font = font ?? fonts.mono
        let text = printable(value.trimmed)
        guard !text.isEmpty else { return }
        p.draw(text, x: cx - p.width(text, font: font, size: size) / 2, y: y, size: size, font: font)
    }

    /// Text centred in a box, shrunk to fit its width.
    func inBox(_ p: PDFPage, _ value: String?, _ b: Box, size: Double = 12) {
        let text = printable(value.trimmed)
        guard !text.isEmpty else { return }
        var s = size
        while s > minSize && p.width(text, font: fonts.mono, size: s) > b.w - 2 { s -= 0.5 }
        let capHeight = s * 0.57
        centered(p, text, cx: b.x + b.w / 2, y: b.y + (b.h - capHeight) / 2, size: s)
    }

    func check(_ p: PDFPage, _ on: Bool, _ b: Box) {
        if on { inBox(p, "X", b, size: 12) }
    }

    /// Word-wraps text into lines that fit `width`; explicit line breaks are kept.
    func wrapText(_ p: PDFPage, _ text: String, font: CTFont, size: Double, width: Double, firstWidth: Double) -> [String] {
        var out: [String] = []
        func fits(_ s: String) -> Bool { p.width(s, font: font, size: size) <= (out.isEmpty ? firstWidth : width) }
        let normalized = printable(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        for para in normalized.components(separatedBy: "\n") {
            var current = ""
            for word in para.components(separatedBy: " ").filter({ !$0.isEmpty }) {
                let candidate = current.isEmpty ? word : "\(current) \(word)"
                if fits(candidate) { current = candidate; continue }
                if !current.isEmpty { out.append(current) }
                current = word
                // A single word longer than the line is broken by characters.
                while !current.isEmpty && !fits(current) {
                    var n = current.count - 1
                    while n > 1 && !fits(String(current.prefix(n))) { n -= 1 }
                    out.append(String(current.prefix(n)))
                    current = String(current.dropFirst(n))
                }
            }
            out.append(current)
        }
        while out.last == "" { out.removeLast() }
        return out
    }

    /// A wrapped text block. The first size whose lines all fit is used; text still left over is cut and reported.
    mutating func paragraph(_ p: PDFPage, _ value: String?, _ area: Area, block: String, sizes: [Double], leading: ((Double) -> Double)? = nil, font: CTFont? = nil) {
        let font = font ?? fonts.mono
        let text = String((value ?? "").reversed().drop(while: \.isWhitespace).reversed())
        guard !text.isBlank else { return }
        let width = area.right - area.x
        let firstWidth = area.right - (area.firstX ?? area.x)
        var chosen: (size: Double, lines: [String], step: Double)?
        for size in sizes {
            let step = leading?(size) ?? size
            let lines = wrapText(p, text, font: font, size: size, width: width, firstWidth: firstWidth)
            chosen = (size, lines, step)
            if lines.count <= Int(((area.top - area.bottom) / step).rounded(.down)) + 1 { break }
        }
        guard let chosen else { return }
        let capacity = Int(((area.top - area.bottom) / chosen.step).rounded(.down)) + 1
        if chosen.lines.count > capacity, !overflow.contains(block) { overflow.append(block) }
        for (i, l) in chosen.lines.prefix(capacity).enumerated() {
            p.draw(l, x: i == 0 ? (area.firstX ?? area.x) : area.x, y: area.top - Double(i) * chosen.step, size: chosen.size, font: font)
        }
    }
}

// MARK: - The forms

private let traitBox = (w: 14.4, h: 12.2)

private struct FormFiller {
    let e: Evaluation
    let options: PdfOptions
    let kind: FormKind
    var ink: Ink

    init(e: Evaluation, options: PdfOptions, kind: FormKind, fonts: PDFFonts) {
        self.e = e
        self.options = options
        self.kind = kind
        ink = Ink(fonts: fonts)
    }

    var overflow: [String] { ink.overflow }

    func box(_ x: Double, _ y: Double) -> Box { Box(x: x, y: y, w: traitBox.w, h: traitBox.h) }

    /// Row 1 (blocks 1–4), on both pages of every form.
    mutating func fillHeader(_ p: PDFPage) {
        let y = 748.9
        ink.line(p, memberName(e), x: 22.5, y: y, right: 287, block: "Block 1 (name)")
        ink.line(p, e.member.rate, x: 292.5, y: y, right: 353, block: "Block 2 (rate)")
        ink.line(p, e.member.designator, x: 358, y: y, right: 454, block: "Block 3 (designator)")
        ink.line(p, formatSSN(e.member.social, mask: options.maskSSN), x: 459, y: y, right: 563, block: "Block 4 (SSN)")
    }

    /// Page 1 above the traits: blocks 5–32.
    mutating func fillPage1(_ p: PDFPage) {
        for (i, x) in [30.2, 59.8, 88.6, 116.6].enumerated() {
            ink.check(p, e.member.atType.map { AtType.allCases.firstIndex(of: $0) == i } ?? false, box(x, 725))
        }
        let row2 = 726.5
        ink.line(p, e.member.uic, x: 169.5, y: row2, right: 216, block: "Block 6 (UIC)")
        ink.line(p, e.command, x: 220.5, y: row2, right: 412, block: "Block 7 (ship/station)")
        ink.line(p, e.promotionStatus, x: 416.5, y: row2, right: 491, block: "Block 8 (promotion status)")
        ink.line(p, formatNavyDate(e.dateReported), x: 495.5, y: row2, right: 564, block: "Block 9 (date reported)")

        let occasion = kind == .chiefeval ? [111.6, 187.2, 277.2, 334.8] : [73.4, 153.4, 247.7, 326.2]
        for (i, on) in [e.periodic, e.detInd, e.frocking, e.special].enumerated() { ink.check(p, on, box(occasion[i], 701.3)) }
        let type: [Double] = kind == .chiefeval ? [79.2, 153.4, 222.5, 290.2] : kind == .eval ? [73.4, 153.4, 247.7] : [73.4, 153.4, 247.7, 326.2]
        for (i, on) in [e.nobFlag, e.regularFlag, e.concurrentFlag, e.opsCdrFlag].enumerated() where i < type.count {
            ink.check(p, on, box(type[i], 676.8))
        }

        ink.line(p, formatNavyDate(e.periodStart), x: 395, y: 702, right: 466, block: "Block 14 (from)")
        ink.line(p, formatNavyDate(e.periodEnd), x: 494, y: 702, right: 564, block: "Block 15 (to)")

        let row4 = 677.5
        let pfa = [e.physicalReadiness, e.physicalReadiness2].map(\.trimmed).filter { !$0.isEmpty }.joined(separator: " ")
        ink.line(p, pfa, x: kind == .chiefeval ? 320 : 359.5, y: row4, right: 454, block: "Block 20 (physical readiness)")
        ink.line(p, e.billetSubcategory, x: 459, y: row4, right: 564, block: "Block 21 (billet subcategory)")

        let rs = e.reportingSenior
        let row5 = 653.5
        ink.line(p, seniorName(rs), x: 22.5, y: row5, right: 166.5, block: "Block 22 (reporting senior)")
        ink.line(p, rs?.rank, x: 171, y: row5, right: 217, block: "Block 23 (grade)")
        ink.line(p, rs?.desig, x: 221.5, y: row5, right: 268, block: "Block 24 (designator)")
        ink.line(p, rs?.title, x: 272.5, y: row5, right: 400, block: "Block 25 (title)")
        ink.line(p, rs?.uic, x: 404, y: row5, right: 454.5, block: "Block 26 (UIC)")
        ink.line(p, formatSSN(rs?.ssn, mask: options.maskSSN), x: 459, y: row5, right: 563, block: "Block 27 (SSN)")

        ink.paragraph(p, e.commandEmploymentAchievements, Area(x: 22, top: 628.5, right: 562, bottom: 605),
                      block: "Block 28 (command employment)", sizes: [10, 9, 8, 7])

        let dutyX = kind == .chiefeval ? 18.7 : 25.2
        ink.line(p, e.primaryDutyAbbrev, x: dutyX + 3, y: 581, right: dutyX + 115.9 - 2, block: "Block 29 (primary duty)", size: 10)
        ink.paragraph(p, e.primaryCollateralDuties, Area(x: 22, top: 581, right: 562, bottom: 542, firstX: dutyX + 115.9 + 5),
                      block: "Block 29 (duties)", sizes: [10, 9, 8, 7])

        ink.line(p, e.dateCounseled, x: 200, y: 520.5, right: 273.5, block: "Block 30 (date counseled)", size: 10)
        ink.line(p, e.counselor, x: 278.5, y: 520.5, right: 411, block: "Block 31 (counselor)", size: 10)
    }

    // MARK: Traits (FITREP and EVAL check boxes)

    mutating func fillTraitBoxes(_ p: PDFPage, page: Int) {
        let columns = [73.4, 202.3, 238.3, 374.4, 411.1, 548.6]
        let page1Rows = [386.6, 303.1, 218.2, 133.9, 50.4]
        let page2Rows = kind == .fitrep ? [603.4, 507.6] : [665.3, 543.6]
        let page2Meets = kind == .fitrep ? 375.1 : 375.8
        for (i, trait) in e.activeTraits.enumerated() {
            guard let score = e.traitScores[trait], (0...5).contains(score) else { continue }
            let onPage1 = i < page1Rows.count
            guard (page == 1) == onPage1 else { continue }
            let y = onPage1 ? page1Rows[i] : (i - page1Rows.count < page2Rows.count ? page2Rows[i - page1Rows.count] : nil)
            guard let y else { continue }
            var x = columns[score]
            if !onPage1 && score == 3 { x = page2Meets }
            ink.check(p, true, box(x, y))
        }
    }

    // MARK: CHIEFEVAL traits (grade, standards text and mark per block)

    mutating func fillChiefTraits(_ p: PDFPage, page: Int) {
        let rows: [(page: Int, top: Double, bottom: Double)] = [
            (1, 491.8, 380.9), (1, 380.9, 270), (1, 270, 159.1), (1, 159.1, 46.8),
            (2, 722.2, 611.3), (2, 611.3, 500.4), (2, 500.4, 389.5),
        ]
        for (i, trait) in Trait.chiefEvalTraits.enumerated() where i < rows.count && rows[i].page == page {
            let row = rows[i]
            guard let score = e.traitScores[trait], (0...5).contains(score) else { continue }
            let grade = options.lookups.traitPerformance.first { $0.score == score }?.perFormGd ?? markText(score)
            let block = "Block \(33 + i) (standards)"
            ink.line(p, grade, x: 128, y: row.top - 13.1, right: 243, block: block, size: 8, font: ink.fonts.serifBold)
            if score > 0 {
                let text = options.lookups.standardsText(trait, score: score, reportType: .chiefEval)
                ink.paragraph(p, text, Area(x: 127.7, top: row.top - 22, right: 243, bottom: row.bottom + 21), block: block,
                              sizes: [6, 5.5, 5], leading: { $0 * 1.15 }, font: ink.fonts.serif)
            }
            ink.inBox(p, markText(score), Box(x: 219.6, y: row.bottom, w: 25.2, h: 18), size: 9.9)
        }
    }

    // MARK: Page 2

    func fillPromotionTable(_ p: PDFPage, individualY: Double, summaryY: Double) {
        let columns = [80.6, 131.8, 182.2, 233.3, 284.4, 334.8, 385.2]
        func centre(_ i: Int) -> Double { (columns[i] + columns[i + 1]) / 2 }
        if let rec = e.individualRecommendation { ink.centered(p, "X", cx: centre(rec.accdbValue), y: individualY) }
        for (i, v) in [e.summarySP, e.summaryProg, e.summaryProm, e.summaryMP, e.summaryEP].enumerated() {
            ink.centered(p, v, cx: centre(i + 1), y: summaryY)
        }
    }

    /// Performance comments on NAVFIT98A's grid, wrapped by wrapComments() so the editor's line count is what prints.
    mutating func comments(_ p: PDFPage) {
        guard let fit = commentsFit(e.reportType, pitch: e.commentsPitch, text: e.comments), !fit.lines.isEmpty else { return }
        let layout = fit.layout
        let x = 20.0
        let advance = p.width("M", font: ink.fonts.mono, size: 1)
        let size = min(Double(layout.size), (563.5 - x) / (Double(layout.columns) * advance))
        if fit.overflow > 0 { ink.overflow.append("\(layout.block) (comments)") }
        for (i, l) in fit.lines.prefix(layout.lines).enumerated() where !l.isBlank {
            p.draw(l, x: x, y: layout.top - Double(i) * commentsLeading, size: size, font: ink.fonts.mono)
        }
    }

    mutating func fillFitrepPage2(_ p: PDFPage) {
        ink.line(p, e.primaryRecommendation, x: 460, y: 492, right: 563, block: "Block 40 (career recommendation)", size: 10)
        ink.line(p, e.secondaryRecommendation, x: 460, y: 478, right: 563, block: "Block 40 (career recommendation)", size: 10)
        comments(p)
        fillPromotionTable(p, individualY: 186.6, summaryY: 160)
        ink.paragraph(p, addressLines(e.reportingSenior).joined(separator: "\n"), Area(x: 389, top: 205, right: 563, bottom: 157),
                      block: "Block 44 (reporting senior address)", sizes: [10, 9, 8, 7])
        ink.check(p, e.statementYes, Box(x: 387.4, y: 124.6, w: 24.4, h: 10.8))
        ink.check(p, e.statementNo, Box(x: 538.6, y: 124.6, w: 24.4, h: 10.8))
        ink.line(p, formatAverage(memberTraitAverage(e)), x: 105, y: 97.3, right: 141, block: "Member trait average")
        if let g = options.summaryGroup {
            ink.line(p, formatAverage(g.average), x: 239, y: 97.3, right: 283, block: "Summary group average")
        }
        ink.line(p, regularSeniorLine(e), x: 21, y: 68, right: 460, block: "Block 47 (regular reporting senior)", size: 10)
    }

    mutating func fillEvalPage2(_ p: PDFPage) {
        ink.inBox(p, formatAverage(memberTraitAverage(e)), Box(x: 43.2, y: 485.3, w: 36, h: 12.9))
        ink.line(p, e.primaryRecommendation, x: 113, y: 487, right: 214.5, block: "Block 41 (career recommendation)", size: 10)
        ink.line(p, e.secondaryRecommendation, x: 219, y: 487, right: 318, block: "Block 41 (career recommendation)", size: 10)
        ink.line(p, e.rater, x: 323, y: 505, right: 563, block: "Block 42 (rater)", size: 10)
        ink.line(p, formatNavyDate(e.raterDate), x: 499, y: 496.1, right: 563, block: "Block 42 (rater date)", size: 10)
        comments(p)
        ink.paragraph(p, e.qualifications, Area(x: 21, top: 248, right: 563, bottom: 229), block: "Block 44 (qualifications)",
                      sizes: [10, 9, 8], leading: { $0 })
        fillPromotionTable(p, individualY: 186.6, summaryY: 160)
        ink.check(p, e.retentionNo, Box(x: 456.5, y: 205.9, w: 14.4, h: 12.3))
        ink.check(p, e.retentionYes, Box(x: 536.4, y: 205.9, w: 14.4, h: 12.3))
        ink.paragraph(p, addressLines(e.reportingSenior).joined(separator: "\n"), Area(x: 389, top: 183, right: 563, bottom: 154.5),
                      block: "Block 48 (reporting senior address)", sizes: [9, 8, 7])
        ink.line(p, e.seniorRater, x: 22, y: 126, right: 302, block: "Block 49 (senior rater)", size: 10)
        ink.line(p, formatNavyDate(e.seniorRaterDate), x: 242, y: 120.2, right: 303, block: "Block 49 (senior rater date)", size: 10)
        if let g = options.summaryGroup {
            ink.line(p, formatAverage(g.average), x: 412.4, y: 111, right: 447, block: "Summary group average")
        }
        ink.check(p, e.statementYes, Box(x: 120.2, y: 74.9, w: 24.5, h: 12.2))
        ink.check(p, e.statementNo, Box(x: 272.2, y: 74.9, w: 24.4, h: 12.2))
        ink.paragraph(p, regularSeniorLine(e), Area(x: 310, top: 76, right: 563, bottom: 67), block: "Block 52 (regular reporting senior)",
                      sizes: [10, 9, 8], leading: { $0 })
    }

    mutating func fillChiefPage2(_ p: PDFPage) {
        comments(p)
        ink.line(p, e.individualRecommendation?.rawValue.uppercased(), x: 82, y: 243, right: 196, block: "Block 41 (individual recommendation)", size: 9.9)
        if let rank = e.summaryRank, rank > 0 { ink.inBox(p, String(rank), Box(x: 95, y: 223.2, w: 28.8, h: 12.2), size: 9.9) }
        if let g = options.summaryGroup { ink.inBox(p, String(g.size), Box(x: 163.4, y: 223.2, w: 28.8, h: 12.2), size: 9.9) }
        ink.inBox(p, formatAverage(memberTraitAverage(e)), Box(x: 223.2, y: 222.5, w: 36, h: 21.6))
        ink.inBox(p, e.rsca, Box(x: 350.6, y: 241.2, w: 28.8, h: 12.2), size: 9.9)
        if let g = options.summaryGroup { ink.inBox(p, formatAverage(g.average), Box(x: 350.6, y: 223.2, w: 28.8, h: 12.2), size: 9.9) }
        ink.line(p, e.primaryRecommendation, x: 434, y: 243, right: 563, block: "Block 46 (first recommendation)", size: 9)
        ink.line(p, e.secondaryRecommendation, x: 434, y: 225, right: 563, block: "Block 47 (second recommendation)", size: 9)
        for (i, v) in [e.summarySP, e.summaryProg, e.summaryProm, e.summaryMP, e.summaryEP].enumerated() {
            ink.inBox(p, v, Box(x: [128.2, 185.8, 236.2, 288, 341.3][i], y: 190.8, w: 28.8, h: 14.4), size: 9.9)
        }
        ink.check(p, e.statementYes, Box(x: 234, y: 162, w: 14.4, h: 12.2))
        ink.check(p, e.statementNo, Box(x: 313.2, y: 162, w: 14.4, h: 12.2))
        // Block 51: the form prints its own "Phone:" and "DSN:" labels.
        ink.paragraph(p, addressLines(e.reportingSenior, withPhone: false).joined(separator: "\n"), Area(x: 363, top: 128, right: 563, bottom: 92),
                      block: "Block 51 (reporting senior address)", sizes: [9.9, 9, 8, 7])
        ink.line(p, e.reportingSenior?.phone, x: 404, y: 81.7, right: 563, block: "Block 51 (phone)", size: 9.9)
        ink.line(p, e.reportingSenior?.dsn, x: 390, y: 67.3, right: 563, block: "Block 51 (DSN)", size: 9.9)
        ink.paragraph(p, regularSeniorLine(e), Area(x: 21, top: 88, right: 356, bottom: 76), block: "Block 52 (regular reporting senior)",
                      sizes: [10, 9, 8], leading: { $0 })
    }
}
