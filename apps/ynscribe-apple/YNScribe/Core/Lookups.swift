//
//  Lookups.swift
//  YN Scribe
//
//  DTE lookup catalog (promotion, PFA, billet, rank, trait standards, periodic
//  dates, states), from packages/core/src/lookups.ts. The data is the bundled
//  Resources/Lookups/dte-lookups.json, a reshaped dump of NF98A_Dte.accdb
//  (the same file as packages/schema/dte-lookups.json).
//

import Foundation

struct LookupCatalog {
    struct PromotionRecommendation { var promotionID: Int; var promotionDn: String; var value: Int }
    struct PromotionStatus { var promotionID: Int; var promotionStatusDn: String }
    struct PhysicalReadiness { var physicalReadinessID: Int; var physicalReadinessDn: String }
    struct TraitPerformance { var performID: Int; var perFormGd: String; var score: Int }
    struct TraitStandard { var id: Int; var performID: Int; var traitID: Int; var description: String? }
    struct BilletSubcategory { var bscid: Int; var billetSubCatDn: String }
    struct RankRating { var id: Int; var offEnlCd: String; var rankRate: String; var grade: String }
    struct OtherRank { var othRnkID: Int; var offEnlCd: String; var othRank: String; var othRankDN: String; var grade: String }
    struct PeriodicDate { var perCLASS: String; var perGRADE: String; var perDATE: String }
    struct State { var stateID: Int; var stateCd: String; var stateDn: String }
    struct TraitIdGuess { var traitId: Int; var column: String; var block: Int?; var key: String }

    var promotionRecommendations: [PromotionRecommendation] = []
    var promotionStatuses: [PromotionStatus] = []
    var physicalReadiness: [PhysicalReadiness] = []
    var traitPerformance: [TraitPerformance] = []
    var traitStandards: [TraitStandard] = []
    var billetSubcategories: [BilletSubcategory] = []
    var ranks: [RankRating] = []
    var otherRanks: [OtherRank] = []
    var periodicDates: [PeriodicDate] = []
    var states: [State] = []
    var traitIdGuess: [TraitIdGuess] = []

    /// The bundled DTE catalog from NF98A_Dte.accdb.
    static let dte: LookupCatalog = {
        guard let url = Bundle.main.url(forResource: "dte-lookups", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let payload = try? JSONSerialization.jsonObject(with: data) else { return LookupCatalog() }
        return LookupCatalog(payload: payload)
    }()

    init() {}

    /// Builds a catalog from the PascalCase AccDB dump shape used by dte-lookups.json.
    init(payload: Any) {
        let p = payload as? [String: Any] ?? [:]
        func rows(_ key: String) -> [[String: Any]] { p[key] as? [[String: Any]] ?? [] }
        func num(_ v: Any?) -> Int {
            if let n = v as? NSNumber { return Int(truncating: n) }
            if let s = v as? String, let d = Double(s.trimmingCharacters(in: .whitespaces)) { return Int(d) }
            return 0
        }
        func str(_ v: Any?) -> String {
            switch v {
            case nil, is NSNull: return ""
            case let s as String: return s
            case let n as NSNumber: return n.stringValue
            default: return String(describing: v!)
            }
        }
        promotionRecommendations = rows("promotionRecommendations").map {
            .init(promotionID: num($0["PromotionID"]), promotionDn: str($0["PromotionDn"]), value: num($0["PromotionVal"]))
        }
        promotionStatuses = rows("promotionStatuses").map {
            .init(promotionID: num($0["PromotionID"]), promotionStatusDn: str($0["PromotionStatusDn"]))
        }
        physicalReadiness = rows("physicalReadiness").map {
            .init(physicalReadinessID: num($0["PhysicalReadinessID"]), physicalReadinessDn: str($0["PhysicalReadinessDn"]))
        }
        traitPerformance = rows("traitPerformance").map {
            .init(performID: num($0["PerformID"]), perFormGd: str($0["PerFormGd"]), score: num($0["PerformVal"]))
        }
        traitStandards = rows("traitStandards").map {
            .init(id: num($0["ID"]), performID: num($0["PerformID"]), traitID: num($0["TraitID"]),
                  description: ($0["Description"] == nil || $0["Description"] is NSNull) ? nil : str($0["Description"]))
        }
        billetSubcategories = rows("billetSubcategories").map {
            .init(bscid: num($0["BSCID"]), billetSubCatDn: str($0["BilletSubCatDn"]))
        }
        ranks = rows("ranks").map {
            .init(id: num($0["ID"]), offEnlCd: str($0["OffEnlCd"]), rankRate: str($0["RankRate"]).trimmed, grade: str($0["Grade"]).trimmed)
        }
        otherRanks = rows("otherRanks").map {
            .init(othRnkID: num($0["OthRnkID"]), offEnlCd: str($0["OffEnlCd"]), othRank: str($0["OthRank"]),
                  othRankDN: str($0["OthRankDN"]), grade: str($0["Grade"]))
        }
        periodicDates = rows("periodicDates").map {
            .init(perCLASS: str($0["PerCLASS"]), perGRADE: str($0["PerGRADE"]), perDATE: str($0["PerDATE"]))
        }
        states = rows("states").map { .init(stateID: num($0["StateID"]), stateCd: str($0["StateCd"]), stateDn: str($0["StateDn"])) }
        traitIdGuess = rows("traitIdGuess").map {
            .init(traitId: num($0["traitId"]), column: str($0["column"]),
                  block: ($0["block"] == nil || $0["block"] is NSNull) ? nil : num($0["block"]), key: str($0["key"]))
        }
    }

    /// Common block 20 letter codes seen in AccDB user data (not always in the DTE Dn list).
    static let physicalReadinessCodes = ["P", "F", "M", "N", "W", "XS", "XX"]

    var officerRanks: [String] {
        var seen = Set<String>()
        return ranks.filter { $0.offEnlCd == "O" }.map(\.rankRate).sorted().filter { seen.insert($0).inserted }
    }

    var enlistedRates: [String] {
        Array(Set(ranks.filter { $0.offEnlCd == "E" }.map(\.rankRate))).sorted()
    }

    /// Block 20 choices: the AccDB letter codes first, then any extra DTE descriptions.
    var physicalReadinessPickerValues: [String] {
        var values = Self.physicalReadinessCodes
        for item in physicalReadiness where !values.contains(item.physicalReadinessDn) {
            values.append(item.physicalReadinessDn)
        }
        return values
    }

    /// DTE standards text for a trait mark (score 0 = NOB … 5), or nil if the DTE has none.
    func standardsText(_ trait: Trait, score: Int, reportType: ReportType = .fitRep) -> String? {
        guard let traitID = trait.standardId(for: reportType)
                ?? traitIdGuess.first(where: { $0.key == trait.rawValue || $0.column == trait.accdbColumn })?.traitId else { return nil }
        let performID = score + 1 // PerformID 1 = NOB(0), 2 = 1.0, … 6 = 5.0
        return traitStandards.first { $0.traitID == traitID && $0.performID == performID }?.description
    }

    /// Paygrade (E6, O3, …) for a rate or rank, from the DTE rank tables.
    func paygrade(forRate rate: String) -> String? {
        if let rank = ranks.first(where: { $0.rankRate.trimmed == rate }) { return rank.grade.trimmed }
        return otherRanks.first { $0.othRank == rate }?.grade.trimmed
    }
}
