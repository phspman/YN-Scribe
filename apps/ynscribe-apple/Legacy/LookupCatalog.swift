//
//  LookupCatalog.swift
//  YN Scribe
//
//  Seeds promo/PFA/billet/rank/trait-standard lookups from NF98A_Dte dump.
//

import Foundation

struct LookupCatalog: Sendable {
    struct PromotionRecommendation: Codable, Identifiable, Hashable {
        var promotionID: Int
        var promotionDn: String
        var promotionVal: String

        var id: Int { promotionID }
        var value: Int { Int(Double(promotionVal) ?? 0) }
    }

    struct PromotionStatus: Codable, Identifiable, Hashable {
        var promotionID: Int
        var promotionStatusDn: String
        var id: Int { promotionID }
    }

    struct PhysicalReadiness: Codable, Identifiable, Hashable {
        var physicalReadinessID: Int
        var physicalReadinessDn: String
        var id: Int { physicalReadinessID }
    }

    struct TraitPerformance: Codable, Identifiable, Hashable {
        var performID: Int
        var perFormGd: String
        var performVal: String
        var id: Int { performID }
        var score: Int { Int(Double(performVal) ?? 0) }
    }

    struct TraitStandard: Codable, Identifiable, Hashable {
        var id: Int
        var performID: Int
        var traitID: Int
        var description: String?
    }

    struct BilletSubcategory: Codable, Identifiable, Hashable {
        var bscid: Int
        var billetSubCatDn: String
        var id: Int { bscid }
    }

    struct RankRating: Codable, Identifiable, Hashable {
        var id: Int
        var offEnlCd: String
        var rankRate: String
        var grade: String
    }

    struct OtherRank: Codable, Identifiable, Hashable {
        var othRnkID: Int
        var offEnlCd: String
        var othRank: String
        var othRankDN: String
        var grade: String
        var id: Int { othRnkID }
    }

    struct PeriodicDate: Codable, Hashable {
        var perCLASS: String
        var perGRADE: String
        var perDATE: String
    }

    struct State: Codable, Identifiable, Hashable {
        var stateID: Int
        var stateCd: String
        var stateDn: String
        var id: Int { stateID }
    }

    struct TraitIdGuess: Codable, Hashable {
        var traitId: Int
        var column: String
        var block: Int?
        var key: String
    }

    struct Gap: Codable, Hashable {
        var table: String
        var status: String
        var detail: String
    }

    let promotionRecommendations: [PromotionRecommendation]
    let promotionStatuses: [PromotionStatus]
    let physicalReadiness: [PhysicalReadiness]
    let traitPerformance: [TraitPerformance]
    let traitStandards: [TraitStandard]
    let billetSubcategories: [BilletSubcategory]
    let ranks: [RankRating]
    let otherRanks: [OtherRank]
    let periodicDates: [PeriodicDate]
    let states: [State]
    let traitIdGuess: [TraitIdGuess]
    let gaps: [Gap]

    /// Common FITREP Block 20 letter codes observed in AccDB user data (not always in DTE Dn list).
    static let physicalReadinessCodes: [String] = [
        "P", "F", "M", "N", "W", "XS", "XX"
    ]

    static let shared: LookupCatalog = {
        guard let url = Bundle.main.url(forResource: "dte-lookups", withExtension: "json", subdirectory: "Lookups")
                ?? Bundle.main.url(forResource: "dte-lookups", withExtension: "json") else {
            return .empty
        }
        do {
            let data = try Data(contentsOf: url)
            return try LookupCatalog.decode(from: data)
        } catch {
            assertionFailure("Failed to load dte-lookups.json: \(error)")
            return .empty
        }
    }()

    static let empty = LookupCatalog(
        promotionRecommendations: [],
        promotionStatuses: [],
        physicalReadiness: [],
        traitPerformance: [],
        traitStandards: [],
        billetSubcategories: [],
        ranks: [],
        otherRanks: [],
        periodicDates: [],
        states: [],
        traitIdGuess: [],
        gaps: []
    )

    static func decode(from data: Data) throws -> LookupCatalog {
        let decoder = JSONDecoder()
        // AccDB dump keys are PascalCase / mixed; map via custom CodingKeys on a payload wrapper.
        let payload = try decoder.decode(Payload.self, from: data)
        return LookupCatalog(
            promotionRecommendations: payload.promotionRecommendations.map {
                PromotionRecommendation(
                    promotionID: $0.PromotionID,
                    promotionDn: $0.PromotionDn,
                    promotionVal: $0.PromotionVal
                )
            },
            promotionStatuses: payload.promotionStatuses.map {
                PromotionStatus(promotionID: $0.PromotionID, promotionStatusDn: $0.PromotionStatusDn)
            },
            physicalReadiness: payload.physicalReadiness.map {
                PhysicalReadiness(physicalReadinessID: $0.PhysicalReadinessID, physicalReadinessDn: $0.PhysicalReadinessDn)
            },
            traitPerformance: payload.traitPerformance.map {
                TraitPerformance(performID: $0.PerformID, perFormGd: $0.PerFormGd, performVal: $0.PerformVal)
            },
            traitStandards: payload.traitStandards.map {
                TraitStandard(id: $0.ID, performID: $0.PerformID, traitID: $0.TraitID, description: $0.Description)
            },
            billetSubcategories: payload.billetSubcategories.map {
                BilletSubcategory(bscid: $0.BSCID, billetSubCatDn: $0.BilletSubCatDn)
            },
            ranks: payload.ranks.map {
                RankRating(id: $0.ID, offEnlCd: $0.OffEnlCd, rankRate: $0.RankRate.trimmingCharacters(in: .whitespaces), grade: $0.Grade.trimmingCharacters(in: .whitespaces))
            },
            otherRanks: payload.otherRanks.map {
                OtherRank(othRnkID: $0.OthRnkID, offEnlCd: $0.OffEnlCd, othRank: $0.OthRank, othRankDN: $0.OthRankDN, grade: $0.Grade)
            },
            periodicDates: payload.periodicDates.map {
                PeriodicDate(perCLASS: $0.PerCLASS, perGRADE: $0.PerGRADE, perDATE: $0.PerDATE)
            },
            states: payload.states.map {
                State(stateID: $0.StateID, stateCd: $0.StateCd, stateDn: $0.StateDn)
            },
            traitIdGuess: payload.traitIdGuess,
            gaps: payload.gaps
        )
    }

    var officerRanks: [RankRating] {
        ranks.filter { $0.offEnlCd == "O" }.sorted { $0.rankRate < $1.rankRate }
    }

    var enlistedRanks: [RankRating] {
        // Prefer short unique rate titles where practical; full catalog is large.
        ranks.filter { $0.offEnlCd == "E" }
    }

    var physicalReadinessPickerValues: [String] {
        var values = LookupCatalog.physicalReadinessCodes
        for item in physicalReadiness {
            if !values.contains(item.physicalReadinessDn) {
                values.append(item.physicalReadinessDn)
            }
        }
        return values
    }

    func standardsText(for trait: Trait, score: Int, reportType: ReportType = .fitRep) -> String? {
        let traitID = trait.traitStandardId(for: reportType)
            ?? traitIdGuess.first(where: { $0.key == trait.rawValue || $0.column == trait.accdbColumn })?.traitId
        guard let traitID else { return nil }
        let performID = score + 1 // PerformID 1 = NOB(0), 2 = 1.0, … 6 = 5.0
        return traitStandards.first { $0.traitID == traitID && $0.performID == performID }?.description
    }

    // MARK: - Raw AccDB JSON shapes

    private struct Payload: Codable {
        var promotionRecommendations: [PromoRecomRow]
        var promotionStatuses: [PromoStatusRow]
        var physicalReadiness: [PFARow]
        var traitPerformance: [TraitPerfRow]
        var traitStandards: [TraitStdRow]
        var billetSubcategories: [BilletRow]
        var ranks: [RankRow]
        var otherRanks: [OtherRankRow]
        var periodicDates: [PerDateRow]
        var states: [StateRow]
        var traitIdGuess: [TraitIdGuess]
        var gaps: [Gap]

        struct PromoRecomRow: Codable {
            var PromotionID: Int
            var PromotionDn: String
            var PromotionVal: String
        }
        struct PromoStatusRow: Codable {
            var PromotionID: Int
            var PromotionStatusDn: String
        }
        struct PFARow: Codable {
            var PhysicalReadinessID: Int
            var PhysicalReadinessDn: String
        }
        struct TraitPerfRow: Codable {
            var PerformID: Int
            var PerFormGd: String
            var PerformVal: String
        }
        struct TraitStdRow: Codable {
            var ID: Int
            var PerformID: Int
            var TraitID: Int
            var Description: String?
        }
        struct BilletRow: Codable {
            var BSCID: Int
            var BilletSubCatDn: String
        }
        struct RankRow: Codable {
            var ID: Int
            var OffEnlCd: String
            var RankRate: String
            var Grade: String
        }
        struct OtherRankRow: Codable {
            var OthRnkID: Int
            var OffEnlCd: String
            var OthRank: String
            var OthRankDN: String
            var Grade: String
        }
        struct PerDateRow: Codable {
            var PerCLASS: String
            var PerGRADE: String
            var PerDATE: String
        }
        struct StateRow: Codable {
            var StateID: Int
            var StateCd: String
            var StateDn: String
        }
    }
}
