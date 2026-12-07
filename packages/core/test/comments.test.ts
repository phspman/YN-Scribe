import { describe, expect, it } from "vitest";
import {
  centerLine,
  commentsFit,
  commentsLayout,
  isCentered,
  newEvaluation,
  recenterComments,
  validateEvaluation,
  wrapComments,
} from "../src";

describe("commentsLayout", () => {
  it("knows each form's block, columns and lines at both pitches", () => {
    const pick = (t: Parameters<typeof commentsLayout>[0], p: string | null) => {
      const l = commentsLayout(t, p)!;
      return [l.block, l.size, l.columns, l.lines];
    };
    expect(pick("FitRep", null)).toEqual(["Block 41", 10, 92, 18]);
    expect(pick("FitRep", "12 POINT")).toEqual(["Block 41", 12, 77, 18]);
    expect(pick("Eval", "10 POINT")).toEqual(["Block 43", 10, 92, 16]);
    expect(pick("ChiefEval", null)).toEqual(["Block 40", 10, 92, 7]);
    expect(commentsLayout("Unknown", null)).toBeNull();
  });
});

describe("wrapComments", () => {
  it("breaks at the last space that fits, dropping the spaces at the break", () => {
    expect(wrapComments("aaa bbb ccc", 7)).toEqual(["aaa bbb", "ccc"]);
    expect(wrapComments("aaa bbb  ccc", 8)).toEqual(["aaa bbb", "ccc"]);
    // A space right after the last column still lets the line fill all of it.
    expect(wrapComments("aaaa bbbb cccc", 9)).toEqual(["aaaa bbbb", "cccc"]);
  });

  it("keeps explicit line breaks, blank lines and leading spaces", () => {
    expect(wrapComments("   *** TOP ***\n\n- one\n   indented", 20)).toEqual(["   *** TOP ***", "", "- one", "   indented"]);
  });

  it("cuts a word longer than a line and drops trailing blank lines", () => {
    expect(wrapComments("abcdefghij", 4)).toEqual(["abcd", "efgh", "ij"]);
    expect(wrapComments("one\n\n\n", 10)).toEqual(["one"]);
    expect(wrapComments("", 10)).toEqual([]);
  });

  it("wraps the NAVFIT98A screenshot's line of 91 at 92 columns onto one line", () => {
    const l = "assume operational control of multiple seized Iranian-flagged vessels, including VLCC AZHIN";
    expect(wrapComments(`${l} carrying`, 92)).toEqual([l, "carrying"]);
  });
});

describe("centering", () => {
  it("indents by half the room left, rounded down", () => {
    expect(centerLine("ab", 10)).toBe("    ab");
    expect(centerLine("  abc  ", 10)).toBe("   abc");
    const head = "*** OUTSTANDING MARITIME LEADER WHO DELIVERED IN HIGH-RISK OPERATIONS! ***";
    expect(head.length).toBe(74);
    expect(centerLine(head, 92)).toBe(" ".repeat(9) + head);
  });

  it("recognizes its own centering and re-centers it for a new pitch", () => {
    expect(isCentered("    ab", 10)).toBe(true);
    expect(isCentered("ab", 10)).toBe(false);
    expect(isCentered("  ab", 10)).toBe(false);
    const text = `${centerLine("*** TOP ***", 92)}\n- body line\n${centerLine("*** END ***", 92)}`;
    expect(recenterComments(text, 92, 77)).toBe(`${centerLine("*** TOP ***", 77)}\n- body line\n${centerLine("*** END ***", 77)}`);
  });
});

describe("commentsFit", () => {
  it("counts what prints and what doesn't", () => {
    const text = Array.from({ length: 20 }, (_, i) => `line ${i + 1}`).join("\n");
    const fit = commentsFit("FitRep", null, text)!;
    expect(fit.lines.length).toBe(20);
    expect(fit.overflow).toBe(2);
    // Typography counts as it prints: an ellipsis is three characters.
    expect(commentsFit("FitRep", null, "x".repeat(90) + "…")!.lines.length).toBe(2);
  });

  it("is a validation error when comments run past the block", () => {
    const e = newEvaluation({ reportType: "FitRep", comments: Array.from({ length: 19 }, () => "x").join("\n") });
    const issue = validateEvaluation(e).issues.find((i) => i.id === "comments.overflow");
    expect(issue?.severity).toBe("error");
    expect(issue?.message).toBe("Comments run 19 lines; Block 41 holds 18 at 10 POINT. The last line won't print.");
    expect(validateEvaluation({ ...e, comments: "short" }).issues.some((i) => i.id === "comments.overflow")).toBe(false);
  });
});
