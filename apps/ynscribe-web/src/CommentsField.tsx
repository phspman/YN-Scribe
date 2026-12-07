// Performance comments (FITREP block 41, EVAL 43, CHIEFEVAL 40) as they print:
// Courier New at the report's pitch, in a box exactly a printed line wide, with
// a live count of the lines the form holds, a shaded zone past the last line
// that prints, and one-click centering for opening and closing lines.

import { useLayoutEffect, useMemo, useRef, useState, type CSSProperties, type KeyboardEvent } from "react";
import {
  centerLine,
  commentsFit,
  commentsPitch,
  isCentered,
  recenterComments,
  type Evaluation,
  type ValidationIssue,
} from "@ynscribe/core";
import { FieldShell, Segmented, orNull } from "./fields";

const PITCHES = [
  { value: "10 POINT", label: "10 point", title: "92 characters a line" },
  { value: "12 POINT", label: "12 point", title: "77 characters a line" },
] as const;
type Pitch = (typeof PITCHES)[number]["value"];

interface Props {
  evaluation: Evaluation;
  label: string;
  issues?: readonly ValidationIssue[] | undefined;
  update: (fn: (e: Evaluation) => Evaluation) => void;
}

const isMac = typeof navigator !== "undefined" && /Mac|iPhone|iPad/.test(navigator.platform);

export function CommentsField({ evaluation: e, label, issues, update }: Props) {
  const ref = useRef<HTMLTextAreaElement>(null);
  const text = e.comments ?? "";
  const fit = useMemo(() => commentsFit(e.reportType, e.commentsPitch, text), [e.reportType, e.commentsPitch, text]);
  const { size, columns } = commentsPitch(e.commentsPitch);
  const pitch: Pitch = size === 12 ? "12 POINT" : "10 POINT";
  const [note, setNote] = useState<string | null>(null);
  // Caret to restore after a change made from a button or shortcut.
  const pendingSelection = useRef<[number, number] | null>(null);

  // Grow with the text instead of scrolling: a scrollbar would take its width
  // out of the line and wrap it short of the form's columns.
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    el.style.height = "";
    const { paddingTop, paddingBottom } = getComputedStyle(el);
    const pad = parseFloat(paddingTop) + parseFloat(paddingBottom);
    if (el.scrollHeight - pad > el.clientHeight - pad) el.style.height = `${el.scrollHeight - pad}px`;
    if (pendingSelection.current) {
      el.focus();
      el.setSelectionRange(...pendingSelection.current);
      pendingSelection.current = null;
    }
  }, [text, size, columns]);

  const setComments = (v: string) => update((x) => ({ ...x, comments: orNull(v) }));

  const setPitch = (p: Pitch) =>
    update((x) => {
      const from = commentsPitch(x.commentsPitch).columns;
      const to = commentsPitch(p).columns;
      const comments = x.comments == null ? null : recenterComments(x.comments, from, to);
      return { ...x, commentsPitch: p, comments };
    });

  /** Centers the lines the caret or selection is on, or un-centers them if they all are. */
  const toggleCenter = () => {
    const el = ref.current;
    if (!el) return;
    const lines = text.split("\n");
    const startLine = text.slice(0, el.selectionStart).split("\n").length - 1;
    const endLine = text.slice(0, el.selectionEnd).split("\n").length - 1;
    const picked = lines.slice(startLine, endLine + 1);
    const filled = picked.filter((l) => l.trim() !== "");
    if (filled.length === 0) {
      setNote("Put the cursor on the line to center, such as an opening or closing statement.");
      return;
    }
    const tooLong = filled.find((l) => l.trim().length >= columns);
    if (tooLong) {
      const n = tooLong.trim().length;
      setNote(
        n > columns
          ? `That paragraph runs onto more than one printed line (${n} characters; a line holds ${columns}), so it can't be centered. Center a short line such as an opening or closing statement.`
          : `That line fills the whole printed line (${columns} characters), so there's no room to center it.`,
      );
      return;
    }
    const uncenter = filled.every((l) => isCentered(l, columns));
    const changed = picked.map((l) => (l.trim() === "" ? l : uncenter ? l.trim() : centerLine(l, columns)));
    lines.splice(startLine, picked.length, ...changed);
    const next = lines.join("\n");
    const lineStart = lines.slice(0, startLine).join("\n").length + (startLine > 0 ? 1 : 0);
    const end = lineStart + changed.join("\n").length;
    pendingSelection.current = startLine === endLine ? [end, end] : [lineStart, end];
    setNote(null);
    setComments(next);
  };

  const onKeyDown = (ev: KeyboardEvent<HTMLTextAreaElement>) => {
    if ((isMac ? ev.metaKey : ev.ctrlKey) && !ev.shiftKey && !ev.altKey && ev.key.toLowerCase() === "e") {
      ev.preventDefault();
      toggleCenter();
    }
  };

  const shortcut = isMac ? "⌘E" : "Ctrl+E";
  const max = fit?.layout.lines ?? 0;
  const used = fit?.lines.length ?? 0;
  const over = fit?.overflow ?? 0;
  const lastLine = fit?.lines[fit.lines.length - 1] ?? "";

  return (
    <FieldShell
      label={label}
      block={fit?.layout.block}
      fieldKey="comments"
      issues={issues}
      full
      hint={
        fit ? (
          <>
            <span>
              {used === 0
                ? `Holds ${max} lines of ${columns} characters.`
                : over > 0
                  ? `${over} line${over === 1 ? "" : "s"} past the end of the block (shaded): shorten the comments${size === 12 ? " or switch to 10 point" : ""}.`
                  : `${used === max ? "The block is full" : `${max - used} line${max - used === 1 ? "" : "s"} left`}; ${columns - lastLine.length} characters left on the last line.`}
            </span>
            <span className={`count${over > 0 ? " over" : ""}`}>
              {used} / {max} lines
            </span>
          </>
        ) : undefined
      }
    >
      {(id, describedBy) => (
        <div className="comments-field">
          <div className="comments-tools">
            <Segmented label="Type size" name={`${id}-pitch`} value={pitch} options={PITCHES} onChange={setPitch} />
            <button
              type="button"
              onMouseDown={(ev) => ev.preventDefault() /* keep the caret in the text */}
              onClick={toggleCenter}
              title={`Center the line the cursor is on, for an opening or closing statement; again to undo (${shortcut})`}
            >
              Center line
            </button>
            {fit && (
              <span className="line-meter" aria-hidden="true">
                <span style={{ width: `${Math.min(100, (used / max) * 100)}%` }} className={over > 0 ? "over" : used === max ? "full" : undefined} />
              </span>
            )}
          </div>
          {note && <div className="hint comments-note">{note}</div>}
          <textarea
            ref={ref}
            id={id}
            rows={max || 14}
            value={text}
            spellCheck
            aria-describedby={describedBy}
            className="typed"
            style={
              {
                fontSize: `${size}pt`,
                // Courier New sets every character 0.6em wide; the pixel absorbs rounding.
                width: `calc(${+(columns * 0.6).toFixed(2)}em + 1px)`,
                "--printed-lines": max || 9999,
              } as CSSProperties
            }
            onKeyDown={onKeyDown}
            onChange={(ev) => {
              setNote(null);
              setComments(ev.target.value);
            }}
          />
        </div>
      )}
    </FieldShell>
  );
}
