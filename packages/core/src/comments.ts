// Performance comments (FITREP block 41, EVAL block 43, CHIEFEVAL block 40):
// how many lines and columns the printed block holds, how text wraps into it,
// and centering a line in it. The PDF and the editor both use these, so what
// the editor counts is what prints.

import type { ReportType } from "./model";

/**
 * Text as it prints: common typography mapped to plain characters (WinAnsi,
 * which the standard PDF fonts need), tabs to four spaces, anything else dropped.
 */
export function printable(s: string): string {
  return s
    .replace(/[‘’ʼ]/g, "'")
    .replace(/[“”]/g, '"')
    .replace(/[–—]/g, "-")
    .replace(/…/g, "...")
    .replace(/ /g, " ")
    .replace(/\t/g, "    ")
    .replace(/[^\x20-\x7E\n¡-ÿ]/g, "");
}

/** NAVFIT98A's "10 POINT" (the default) sets 92 Courier columns a line, "12 POINT" sets 77. */
export function commentsPitch(pitch: string | null | undefined): { size: 10 | 12; columns: number } {
  return /12/.test(pitch ?? "") ? { size: 12, columns: 77 } : { size: 10, columns: 92 };
}

/** Comment lines are 12 points apart (6 lines per inch) at either pitch. */
export const COMMENTS_LEADING = 12;

/**
 * Where each form's comments box sits on page 2, in PDF points from the
 * bottom-left: the baseline of the box's printed label, and the lowest
 * baseline a line of comments may use.
 */
const COMMENTS_BOX: Partial<Record<ReportType, { block: string; labelBaseline: number; bottom: number }>> = {
  FitRep: { block: "Block 41", labelBaseline: 452.9, bottom: 229 },
  Eval: { block: "Block 43", labelBaseline: 467.3, bottom: 270 },
  ChiefEval: { block: "Block 40", labelBaseline: 371.4, bottom: 280 },
};

export interface CommentsLayout {
  /** The form block, e.g. "Block 41". */
  block: string;
  size: 10 | 12;
  columns: number;
  /** Lines the block holds. */
  lines: number;
  /** Baseline of the first line and the lowest one allowed (PDF points). */
  top: number;
  bottom: number;
}

/** The comments box of this report's form at this pitch; null for a report type with no form. */
export function commentsLayout(reportType: ReportType, pitch: string | null | undefined): CommentsLayout | null {
  const box = COMMENTS_BOX[reportType];
  if (!box) return null;
  const { size, columns } = commentsPitch(pitch);
  const top = box.labelBaseline - 2 - size;
  return { block: box.block, size, columns, lines: Math.floor((top - box.bottom) / COMMENTS_LEADING) + 1, top, bottom: box.bottom };
}

/**
 * Wraps comments into printed lines of at most `columns` characters the way a
 * text box does: explicit line breaks are kept, lines break at the last space
 * that fits, and spaces are kept as typed (so indents and centering survive),
 * except those at a break, which fall away. A word longer than a line is cut.
 * Trailing blank lines are dropped.
 */
export function wrapComments(text: string, columns: number): string[] {
  const out: string[] = [];
  for (let rest of text.replace(/\r\n?/g, "\n").replace(/\t/g, "    ").split("\n")) {
    while (rest.length > columns) {
      const space = rest.lastIndexOf(" ", columns);
      // Only a space after some text is a break point; leading spaces are an indent.
      if (space > 0 && rest.slice(0, space).trim() !== "") {
        out.push(rest.slice(0, space).trimEnd());
        rest = rest.slice(space).trimStart();
      } else {
        out.push(rest.slice(0, columns));
        rest = rest.slice(columns);
      }
    }
    out.push(rest.trimEnd());
  }
  while (out.length && out[out.length - 1] === "") out.pop();
  return out;
}

/** How the comments fit their block, counted on the text as it prints. */
export interface CommentsFit {
  layout: CommentsLayout;
  lines: string[];
  /** Lines past the end of the block, which don't print. */
  overflow: number;
}

export function commentsFit(reportType: ReportType, pitch: string | null | undefined, text: string | null | undefined): CommentsFit | null {
  const layout = commentsLayout(reportType, pitch);
  if (!layout) return null;
  const lines = wrapComments(printable(text ?? ""), layout.columns);
  return { layout, lines, overflow: Math.max(0, lines.length - layout.lines) };
}

/**
 * The line centered in `columns`: leading and trailing spaces are dropped and
 * it is indented by half the room left (rounded down, as typed by hand).
 * A line too long to center comes back without its outer spaces.
 */
export function centerLine(line: string, columns: number): string {
  const text = line.trim();
  return " ".repeat(Math.max(0, Math.floor((columns - text.length) / 2))) + text;
}

/** Whether the line is centered in `columns` the way centerLine() does it. */
export function isCentered(line: string, columns: number): boolean {
  const text = line.trim();
  return text !== "" && text.length < columns && line.trimEnd() === centerLine(text, columns) && line !== text;
}

/**
 * Re-centers, for a new pitch, every line that was centered at the old one,
 * so a pitch change doesn't leave opening and closing lines off center.
 */
export function recenterComments(text: string, fromColumns: number, toColumns: number): string {
  if (fromColumns === toColumns) return text;
  return text
    .split("\n")
    .map((l) => (isCentered(l, fromColumns) ? centerLine(l, toColumns) : l))
    .join("\n");
}
