import { describe, expect, it } from "vitest";
import {
  DTE_LOOKUPS,
  isValidGradeBand,
  monthDaySpan,
  newEvaluation,
  parseISODate,
  standardsText,
  traitDisplayName,
  validateEvaluation,
  type Evaluation,
} from "../src";

/** An observed, periodic LCDR FITREP that passes every rule. */
function validFitrep(overrides: Partial<Evaluation> = {}): Evaluation {
  const base = newEvaluation({
    reportType: "FitRep",
    periodStart: "2024-11-01",
    periodEnd: "2025-10-31", // LCDR (O4) periodic: OCT31
    periodic: true,
    regularFlag: true,
    command: "USS EXAMPLE",
    promotionStatus: "REGULAR",
    physicalReadiness: "P",
    billetSubcategory: "NA",
    individualRecommendation: "Must Promote",
    traitScores: {
      professionalKnowledge: 4,
      equalOpportunity: 4,
      militaryBearing: 4,
      teamwork: 4,
      missionAccomplishment: 4,
      leadership: 4,
      tacticalPerformance: 4,
    },
    reportingSenior: {
      last: "SENIOR",
      first: "A",
      middleInitial: null,
      rank: "CDR",
      desig: "1110",
      title: "CO",
      uic: "12345",
      ssn: "000000000",
      address: null,
      address1: null,
      address2: null,
      city: null,
      state: "VA",
      zipCode: null,
      phone: null,
      dsn: null,
    },
  });
  base.member = {
    ...base.member,
    lastName: "SAILOR",
    firstName: "TEST",
    rate: "LCDR",
    designator: "1110",
    social: "000000000",
    uic: "54321",
  };
  return { ...base, ...overrides };
}

const ids = (e: Evaluation) => validateEvaluation(e).issues.map((i) => i.id);

describe("baseline", () => {
  it("a complete observed FITREP has no issues", () => {
    const result = validateEvaluation(validFitrep());
    expect(result.issues).toEqual([]);
    expect(result.isValid).toBe(true);
  });
});

describe("designator (block 3)", () => {
  const noDesig = (reportType: Evaluation["reportType"]) => {
    const e = validFitrep({ reportType });
    return { ...e, member: { ...e.member, designator: null } };
  };

  it("warns when a FITREP has no designator", () => {
    expect(ids(noDesig("FitRep"))).toContain("req.desig");
  });

  it("does not ask enlisted EVALs or CHIEFEVALs for one", () => {
    expect(ids(noDesig("Eval"))).not.toContain("req.desig");
    expect(ids(noDesig("ChiefEval"))).not.toContain("req.desig");
  });
});

describe("period and occasion", () => {
  it("requires both dates", () => {
    expect(ids(validFitrep({ periodEnd: null }))).toContain("period.missing");
  });

  it("rejects an end before the start", () => {
    expect(ids(validFitrep({ periodStart: "2025-10-31", periodEnd: "2024-11-01" }))).toContain("period.order");
  });

  it("allows exactly 15 months but not a day more", () => {
    expect(ids(validFitrep({ periodStart: "2024-07-31", periodEnd: "2025-10-31" }))).not.toContain("period.max");
    expect(ids(validFitrep({ periodStart: "2024-07-30", periodEnd: "2025-10-31" }))).toContain("period.max");
  });

  it("requires an occasion", () => {
    expect(ids(validFitrep({ periodic: false }))).toContain("occ.missing");
  });

  it("warns when a periodic end date misses the grade's PerDates month", () => {
    // LCDR (O4) periodics end in October per DTE PerDates.
    const o4 = DTE_LOOKUPS.periodicDates.find((p) => p.perGRADE.trim() === "O4");
    expect(o4).toBeDefined();
    const wrongMonth = ids(validFitrep({ periodStart: "2025-03-01", periodEnd: "2026-02-28" }));
    const rightMonth = ids(validFitrep({ periodStart: "2024-11-01", periodEnd: "2025-10-31" }));
    expect(wrongMonth).toContain("period.hint");
    expect(rightMonth).not.toContain("period.hint");
  });
});

describe("report type flags", () => {
  it("requires exactly one type", () => {
    expect(ids(validFitrep({ regularFlag: false }))).toContain("type.missing");
    expect(ids(validFitrep({ concurrentFlag: true }))).toContain("type.multi");
  });
});

describe("DTE vocabulary", () => {
  it("flags values outside the DTE lists", () => {
    expect(ids(validFitrep({ promotionStatus: "BOGUS" }))).toContain("vocab.promoStatus");
    expect(ids(validFitrep({ physicalReadiness: "Q" }))).toContain("vocab.pfa");
    expect(ids(validFitrep({ billetSubcategory: "NOPE" }))).toContain("vocab.billet");
  });

  it("warns on unknown ranks and rejects out-of-band grades", () => {
    const e = validFitrep();
    e.member.rate = "XYZZY";
    expect(ids(e)).toContain("vocab.rank");
    const general = validFitrep();
    general.member.rate = "GEN"; // OtherRanks grade O10
    expect(ids(general)).toContain("vocab.grade");
  });

  it("checks grade bands", () => {
    expect(isValidGradeBand("E9")).toBe(true);
    expect(isValidGradeBand("W5")).toBe(true);
    expect(isValidGradeBand("W6")).toBe(false);
    expect(isValidGradeBand("O10")).toBe(false);
    expect(isValidGradeBand("X1")).toBe(false);
  });

  it("rejects trait scores outside NOB / 1–5", () => {
    const e = validFitrep();
    e.traitScores.leadership = 7;
    expect(ids(e)).toEqual(expect.arrayContaining(["vocab.trait.LEAD", "trait.range.LEAD"]));
  });

  it("requires a promotion recommendation on observed reports", () => {
    expect(ids(validFitrep({ individualRecommendation: null }))).toContain("req.promo");
  });
});

describe("traits by report type", () => {
  it("requires FITREP traits but not EVAL-only ones", () => {
    const e = validFitrep();
    delete e.traitScores.tacticalPerformance;
    expect(ids(e)).toContain("trait.missing.TAC");
    expect(ids(e)).not.toContain("trait.missing.QUAL");
  });

  it("requires QUAL and PA instead of MIS and TAC on an EVAL", () => {
    const issues = ids(validFitrep({ reportType: "Eval" }));
    expect(issues).toEqual(expect.arrayContaining(["trait.missing.QUAL", "trait.missing.PA"]));
    expect(issues).not.toContain("trait.missing.MIS");
  });

  it("uses form-specific trait titles", () => {
    expect(traitDisplayName("professionalKnowledge", "FitRep")).toBe("PROFESSIONAL EXPERTISE");
    expect(traitDisplayName("professionalKnowledge", "Eval")).toBe("PROFESSIONAL KNOWLEDGE");
    expect(traitDisplayName("professionalKnowledge", "ChiefEval")).toBe("TECHNICAL MASTERY");
    expect(traitDisplayName("qualityOfWork", "ChiefEval")).toBe("QUALITY OF WORK");
  });

  it("finds DTE standards text for a mark", () => {
    expect(standardsText(DTE_LOOKUPS, "leadership", 3, "FitRep")).toBeTruthy();
  });
});

describe("promotion and adverse marks", () => {
  it("caps non-LDO ensigns and LTJGs at Promotable", () => {
    const e = validFitrep();
    e.member = { ...e.member, rate: "LTJG", designator: "1110" };
    e.individualRecommendation = "Must Promote";
    expect(ids(e)).toContain("promo.o1o2");
    e.individualRecommendation = "Promotable";
    expect(ids(e)).not.toContain("promo.o1o2");
    e.individualRecommendation = "Early Promote";
    e.member = { ...e.member, designator: "6180" };
    expect(ids(e)).not.toContain("promo.o1o2");
  });

  it("blocks Promotable or higher with a 1.0", () => {
    const e = validFitrep();
    e.traitScores.teamwork = 1;
    expect(ids(e)).toContain("adverse.1.0");
  });

  it("blocks Promotable or higher with three 2.0s", () => {
    const e = validFitrep();
    e.traitScores.teamwork = 2;
    e.traitScores.leadership = 2;
    e.traitScores.professionalKnowledge = 2;
    expect(ids(e)).toContain("adverse.three2");
  });

  it("blocks Promotable or higher with Climate/EO or Character at 2.0 (FITREP and EVAL)", () => {
    for (const reportType of ["FitRep", "Eval"] as const) {
      const e = validFitrep({ reportType, individualRecommendation: "Promotable" });
      e.traitScores.equalOpportunity = 2;
      e.traitScores.militaryBearing = 2;
      const errors = validateEvaluation(e).errors.map((i) => i.id);
      expect(errors).toContain("adverse.eo");
      expect(errors).toContain("adverse.mil");
    }
  });

  it("checks Accountability, not the EO and Character slots, on a CHIEFEVAL", () => {
    const e = validFitrep({ reportType: "ChiefEval", individualRecommendation: "Promotable" });
    // On the CHIEFEVAL these slots are Institutional Expertise and Professionalism.
    e.traitScores.equalOpportunity = 2;
    e.traitScores.militaryBearing = 2;
    expect(ids(e)).not.toContain("adverse.eo");
    expect(ids(e)).not.toContain("adverse.mil");
    expect(ids(e)).not.toContain("adverse.accountability");
    e.traitScores.missionAccomplishment = 2;
    expect(ids(e)).toContain("adverse.accountability");
    e.individualRecommendation = "Progressing";
    expect(ids(e)).not.toContain("adverse.accountability");
  });

  it("allows one or two 2.0s with Promotable but not with Must Promote or Early Promote", () => {
    const e = validFitrep({ individualRecommendation: "Promotable" });
    e.traitScores.teamwork = 2;
    e.traitScores.leadership = 2;
    expect(ids(e)).not.toContain("promo.mpep2");
    expect(ids(e)).not.toContain("adverse.three2");
    for (const rec of ["Must Promote", "Early Promote"] as const) {
      e.individualRecommendation = rec;
      expect(ids(e)).toContain("promo.mpep2");
    }
    e.traitScores.teamwork = 3;
    e.traitScores.leadership = 3;
    expect(ids(e)).not.toContain("promo.mpep2");
  });

  it("allows the same marks with Progressing", () => {
    const e = validFitrep({ individualRecommendation: "Progressing" });
    e.traitScores.teamwork = 1;
    expect(ids(e)).not.toContain("adverse.1.0");
  });

  it("bars adverse marks on an Observed report with an NOB recommendation (6-3)", () => {
    const partial = (scores: Partial<Evaluation["traitScores"]>, reportType: Evaluation["reportType"] = "FitRep") =>
      validFitrep({
        reportType,
        individualRecommendation: "NOB",
        comments: "Reported aboard late in the period; three traits graded.",
        traitScores: { professionalKnowledge: 0, equalOpportunity: 0, militaryBearing: 0, teamwork: 0, missionAccomplishment: 0, leadership: 0, tacticalPerformance: 0, ...scores },
      });
    const message = (e: Evaluation) => validateEvaluation(e).errors.find((i) => i.id === "partial.adverse")?.message;

    expect(ids(partial({ professionalKnowledge: 3, teamwork: 4, leadership: 3 }))).not.toContain("partial.adverse");
    expect(message(partial({ professionalKnowledge: 1, teamwork: 4, leadership: 3 }))).toContain("a trait graded 1.0");
    expect(message(partial({ equalOpportunity: 2, teamwork: 4, leadership: 3 }))).toContain("COMMAND OR ORGANIZATIONAL CLIMATE at 2.0 or below");
    expect(message(partial({ militaryBearing: 2, teamwork: 4, leadership: 3 }))).toContain("MILITARY BEARING/CHARACTER at 2.0 or below");
    expect(message(partial({ professionalKnowledge: 2, teamwork: 2, leadership: 2 }))).toContain("three traits graded 2.0");
    // On a CHIEFEVAL those slots are Institutional Expertise and Professionalism.
    expect(ids(partial({ equalOpportunity: 2, militaryBearing: 2, leadership: 3 }, "ChiefEval"))).not.toContain("partial.adverse");
    // A promotion recommendation is checked by the block 42 rules instead.
    expect(ids({ ...partial({ professionalKnowledge: 1, teamwork: 4, leadership: 3 }), individualRecommendation: "Progressing" })).not.toContain("partial.adverse");
  });

  it("needs at least one graded trait for a non-NOB recommendation", () => {
    const e = validFitrep();
    for (const k of Object.keys(e.traitScores) as (keyof typeof e.traitScores)[]) e.traitScores[k] = 0;
    expect(ids(e)).toContain("promo.allNob");
  });
});

describe("wholly NOB reports", () => {
  function nob(overrides: Partial<Evaluation> = {}): Evaluation {
    return validFitrep({
      nobFlag: true,
      regularFlag: false,
      individualRecommendation: "NOB",
      periodStart: "2025-09-01",
      periodEnd: "2025-10-31",
      traitScores: {},
      comments: "TEMADD to school.",
      commandEmploymentAchievements: "Shore command.",
      primaryDutyAbbrev: "STU",
      ...overrides,
    });
  }

  it("a clean NOB report passes", () => {
    expect(ids(nob())).toEqual([]);
  });

  it("forbids graded traits, career recs, summary and non-NA billets", () => {
    const issues = ids(
      nob({
        traitScores: { leadership: 4 },
        primaryRecommendation: "XO",
        summaryMP: "2",
        billetSubcategory: "BASIC",
      }),
    );
    expect(issues).toEqual(expect.arrayContaining(["nob.trait.LEAD", "nob.career", "nob.summary", "nob.billet"]));
  });

  it("requires promotion recommendation NOB", () => {
    expect(ids(nob({ individualRecommendation: "Promotable" }))).toContain("nob.promo");
    expect(ids(nob({ individualRecommendation: null }))).toContain("nob.promo.missing");
  });

  it("warns about very short and very long NOB periods", () => {
    expect(ids(nob({ periodStart: "2025-10-25", periodEnd: "2025-10-31" }))).toContain("nob.short");
    expect(ids(nob({ periodStart: "2025-05-01", periodEnd: "2025-10-31" }))).toContain("nob.long");
  });

  it("asks for comments, employment and duties", () => {
    const issues = ids(nob({ comments: null, commandEmploymentAchievements: null, primaryDutyAbbrev: null }));
    expect(issues).toEqual(expect.arrayContaining(["nob.comments", "nob.achievements", "nob.duties"]));
  });
});

describe("observed reports with NOB promotion (BUPERSINST 6-3)", () => {
  it("allows up to three graded traits, asking for a reason", () => {
    const e = validFitrep({
      individualRecommendation: "NOB",
      traitScores: {
        professionalKnowledge: 4,
        equalOpportunity: 4,
        militaryBearing: 4,
        teamwork: 0,
        missionAccomplishment: 0,
        leadership: 0,
        tacticalPerformance: 0,
      },
    });
    expect(ids(e)).toEqual(["partial.reason"]);
  });

  it("rejects more than three graded traits", () => {
    expect(ids(validFitrep({ individualRecommendation: "NOB" }))).toContain("partial.tooMany");
  });

  it("warns when fewer than three traits back a recommendation", () => {
    const e = validFitrep({
      traitScores: {
        professionalKnowledge: 4,
        equalOpportunity: 0,
        militaryBearing: 0,
        teamwork: 0,
        missionAccomplishment: 0,
        leadership: 0,
        tacticalPerformance: 0,
      },
    });
    expect(ids(e)).toContain("partial.minThree");
  });
});

describe("reporting senior", () => {
  it("requires a reporting senior", () => {
    const issues = ids(validFitrep({ reportingSenior: null }));
    expect(issues).toEqual(expect.arrayContaining(["rs.last", "rs.grade", "rs.title", "rs.uic", "rs.ssn"]));
  });

  it("warns on unknown states", () => {
    const e = validFitrep();
    e.reportingSenior!.state = "ZZ";
    expect(ids(e)).toContain("vocab.state");
  });
});

describe("month/day span", () => {
  it("matches Foundation's month arithmetic", () => {
    const span = (a: string, b: string) => monthDaySpan(parseISODate(a)!, parseISODate(b)!);
    expect(span("2025-01-15", "2026-04-15")).toEqual({ months: 15, days: 0 });
    expect(span("2025-01-31", "2025-03-01")).toEqual({ months: 1, days: 1 });
    expect(span("2024-01-31", "2024-02-29")).toEqual({ months: 0, days: 29 });
  });
});
