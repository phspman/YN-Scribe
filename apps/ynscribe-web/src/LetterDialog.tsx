import { useEffect, useMemo, useRef, useState } from "react";
import {
  formatNavyDate,
  summaryLetters,
  type Evaluation,
  type ReportingSeniorProfile,
  type SummaryLetter,
  type SummaryLetterDetails,
  type SummaryProfile,
} from "@ynscribe/core";
import { canLoadLocalFonts, letterFileName, loadCourierNew, makeLetterPdf, type PdfOutput } from "./pdfOutput";

type Scope = "this" | "all";

interface Props {
  evaluations: readonly Evaluation[];
  reportingSeniors: readonly ReportingSeniorProfile[];
  /** NAVFIT98A's saved letter details (on time, ISIC address, e-mail, phone). */
  summaryProfiles: readonly SummaryProfile[];
  /** The summary group the dialog was opened from, if any. */
  groupKey: string | null;
  docName: string;
  /** Saves the details to the profile at `index`, or as a new profile when null. */
  onSaveProfile: (profile: SummaryProfile, index: number | null) => void;
  onClose: () => void;
}

const detailsFrom = (p: SummaryProfile | undefined, letter: SummaryLetter | undefined): SummaryLetterDetails => ({
  // Left blank until the senior says: YES certifies the reports went in on time.
  onTime: p?.onTimeYes ? true : p?.onTimeNo ? false : null,
  isicAddress: p?.isicAddress ?? null,
  isicUic: p?.isicUic ?? null,
  email: p?.email ?? null,
  phone: p?.phone ?? letter?.reportingSenior?.phone ?? null,
});

const letterLabel = (l: SummaryLetter) =>
  [l.kind === "nob" ? "NOB reports" : l.paygrade, l.periodEnd ? `to ${formatNavyDate(l.periodEnd)}` : null, `${l.members.length} member${l.members.length === 1 ? "" : "s"}`]
    .filter(Boolean)
    .join(" · ");

/** Preview of the summary letters (NAVPERS 1610/1), with the details that go on them, download and print. */
export function LetterDialog({ evaluations, reportingSeniors, summaryProfiles, groupKey, docName, onSaveProfile, onClose }: Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  const frame = useRef<HTMLIFrameElement>(null);
  const letters = useMemo(() => summaryLetters(evaluations, { reportingSeniors }), [evaluations, reportingSeniors]);
  const current = letters.find((l) => l.key === groupKey) ?? null;
  const [scope, setScope] = useState<Scope>(current ? "this" : "all");
  const [maskSSN, setMaskSSN] = useState(false);
  const [profileIndex, setProfileIndex] = useState<number | null>(summaryProfiles.length > 0 ? 0 : null);
  const [details, setDetails] = useState<SummaryLetterDetails>(() => detailsFrom(summaryProfiles[0], current ?? letters[0]));
  // Rendering follows typing after a pause, not on every key.
  const [rendered, setRendered] = useState(details);
  const [saved, setSaved] = useState(false);
  const [output, setOutput] = useState<(PdfOutput & { url: string }) | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [printNote, setPrintNote] = useState<string | null>(null);
  const [fontTry, setFontTry] = useState(0);

  const chosen = scope === "this" && current ? [current] : letters;

  useEffect(() => {
    dialog.current?.showModal();
  }, []);

  useEffect(() => {
    const t = setTimeout(() => setRendered(details), 400);
    return () => clearTimeout(t);
  }, [details]);

  useEffect(() => {
    let live = true;
    let url: string | null = null;
    setError(null);
    setPrintNote(null);
    if (chosen.length === 0) {
      setOutput(null);
      return;
    }
    makeLetterPdf(chosen, rendered, maskSSN).then(
      (out) => {
        if (!live) return;
        url = URL.createObjectURL(out.blob);
        setOutput({ ...out, url });
      },
      (e: unknown) => live && setError(e instanceof Error ? e.message : String(e)),
    );
    return () => {
      live = false;
      if (url) URL.revokeObjectURL(url);
    };
    // `chosen` is derived from these.
  }, [scope, maskSSN, letters, groupKey, rendered, fontTry]);

  const set = (patch: Partial<SummaryLetterDetails>) => {
    setDetails((d) => ({ ...d, ...patch }));
    setSaved(false);
  };

  const pickProfile = (value: string) => {
    const i = value === "" ? null : Number(value);
    setProfileIndex(i);
    setDetails(detailsFrom(i == null ? undefined : summaryProfiles[i], current ?? letters[0]));
    setSaved(false);
  };

  const saveProfile = () => {
    const base = profileIndex == null ? undefined : summaryProfiles[profileIndex];
    onSaveProfile(
      {
        profileName: base?.profileName ?? "Summary",
        onTimeYes: details.onTime === true,
        onTimeNo: details.onTime === false,
        isicAddress: details.isicAddress,
        isicUic: details.isicUic,
        email: details.email,
        phone: details.phone,
        sourceDatabase: base?.sourceDatabase ?? null,
      },
      profileIndex,
    );
    if (profileIndex == null) setProfileIndex(summaryProfiles.length);
    setSaved(true);
  };

  const askForCourierNew = () => {
    void loadCourierNew().then((font) => {
      if (font) setFontTry((n) => n + 1);
      else setPrintNote("Courier New is still unavailable. Check that it's installed and that this page may use your fonts (the site permissions next to the address bar).");
    });
  };

  const fileName = letterFileName(chosen, docName);
  const download = () => {
    if (!output) return;
    const a = document.createElement("a");
    a.href = output.url;
    a.download = fileName;
    a.click();
  };
  const print = () => {
    try {
      frame.current?.contentWindow?.focus();
      frame.current?.contentWindow?.print();
    } catch {
      setPrintNote("This browser won't print from here. Use the print button in the preview's toolbar, or download the PDF and print it.");
    }
  };

  const text = (v: string) => (v.trim() === "" ? null : v);
  const nob = letters.filter((l) => l.kind === "nob").length;
  // Reports with no block 42 recommendation yet: listed, but not in the breakout, so TOTAL comes up short.
  const noRecommendation = chosen.flatMap((l) => (l.kind === "group" ? l.reports.filter((r) => !r.individualRecommendation) : [])).length;

  return (
    <dialog
      ref={dialog}
      className="pdf-dialog"
      aria-labelledby="letter-title"
      onCancel={(e) => {
        e.preventDefault();
        onClose();
      }}
      onClose={onClose}
    >
      <header className="pdf-head">
        <h2 id="letter-title">Summary letter</h2>
        <div className="pdf-options">
          <div className="segmented" role="radiogroup" aria-label="Letters to include">
            <label className={scope === "this" ? "on" : undefined} title={current ? letterLabel(current) : undefined}>
              <input type="radio" name="letter-scope" checked={scope === "this"} disabled={!current} onChange={() => setScope("this")} />
              {current?.kind === "nob" ? "This letter" : "This group"}
            </label>
            <label className={scope === "all" ? "on" : undefined}>
              <input type="radio" name="letter-scope" checked={scope === "all"} disabled={letters.length === 0} onChange={() => setScope("all")} />
              All letters ({letters.length})
            </label>
          </div>
          <label className="checkbox" title="Prints ***-**-1234 for the reporting senior's SSN, for drafts and routing copies">
            <input type="checkbox" checked={maskSSN} onChange={(e) => setMaskSSN(e.target.checked)} />
            Mask SSN (working copy)
          </label>
        </div>
        <div className="pdf-actions">
          <button type="button" onClick={print} disabled={!output}>
            Print…
          </button>
          <button type="button" className="primary" onClick={download} disabled={!output}>
            Download PDF
          </button>
          <button type="button" onClick={onClose}>
            Close
          </button>
        </div>
      </header>

      <div className="letter-details">
        <div className="field">
          <label htmlFor="letter-profile">Saved details</label>
          <select id="letter-profile" value={profileIndex ?? ""} onChange={(e) => pickProfile(e.target.value)}>
            <option value="">None</option>
            {summaryProfiles.map((p, i) => (
              <option key={i} value={i}>
                {p.profileName || `Profile ${i + 1}`}
              </option>
            ))}
          </select>
        </div>
        <div className="field">
          <span className="field-label" id="letter-ontime">Submitted on time</span>
          <div className="segmented" role="radiogroup" aria-labelledby="letter-ontime">
            {([
              [true, "Yes"],
              [false, "No"],
              [null, "Blank"],
            ] as const).map(([v, label]) => (
              <label key={label} className={details.onTime === v ? "on" : undefined}>
                <input type="radio" name="letter-ontime" checked={details.onTime === v} onChange={() => set({ onTime: v })} />
                {label}
              </label>
            ))}
          </div>
        </div>
        <div className="field">
          <label htmlFor="letter-isic-uic">ISIC UIC</label>
          <input id="letter-isic-uic" type="text" maxLength={6} value={details.isicUic ?? ""} onChange={(e) => set({ isicUic: text(e.target.value.toUpperCase()) })} />
        </div>
        <div className="field">
          <label htmlFor="letter-email">E-mail</label>
          <input id="letter-email" type="text" value={details.email ?? ""} onChange={(e) => set({ email: text(e.target.value) })} />
        </div>
        <div className="field">
          <label htmlFor="letter-phone">Phone</label>
          <input id="letter-phone" type="text" value={details.phone ?? ""} onChange={(e) => set({ phone: text(e.target.value) })} />
        </div>
        <div className="field letter-address">
          <label htmlFor="letter-isic">ISIC address</label>
          <textarea id="letter-isic" rows={3} value={details.isicAddress ?? ""} onChange={(e) => set({ isicAddress: text(e.target.value) })} />
        </div>
        <div className="letter-save">
          <button type="button" onClick={saveProfile} disabled={saved}>
            {saved ? "Saved" : profileIndex == null ? "Save these details" : "Update saved details"}
          </button>
        </div>
      </div>

      {(output?.overflow.length || printNote || error || output?.font === "Courier" || details.onTime === false || noRecommendation > 0 || (scope === "all" && nob > 0)) && (
        <div className="pdf-notes">
          {error && <div className="issue error">Couldn't make the PDF: {error}</div>}
          {output && output.overflow.length > 0 && (
            <div className="issue warning">
              Text that doesn't fit was cut off:
              <ul>
                {[...new Set(output.overflow)].map((o) => (
                  <li key={o}>{o}</li>
                ))}
              </ul>
            </div>
          )}
          {noRecommendation > 0 && (
            <div className="issue warning">
              {noRecommendation} report{noRecommendation === 1 ? " has" : "s have"} no promotion recommendation (block 42) yet. They're listed
              on the letter but not counted in the breakout, so its TOTAL won't match the number of individuals.
            </div>
          )}
          {details.onTime === false && <div className="hint">A late summary letter needs a letter to NAVPERSCOM explaining why, attached to it.</div>}
          {scope === "all" && nob > 0 && (
            <div className="hint">
              Reports with an NOB recommendation are in no summary group. They're on {nob === 1 ? "a letter" : `${nob} letters`} of their own, one per
              reporting senior and end date, with NOB for the trait average.
            </div>
          )}
          {output?.font === "Courier" && (
            <div className="hint font-note">
              {canLoadLocalFonts() ? (
                <>
                  <span>Values are in Courier: the browser didn't give this page Courier New, which NAVFIT98A prints in.</span>
                  <button type="button" onClick={askForCourierNew}>
                    Use Courier New
                  </button>
                </>
              ) : (
                <span>Values are in Courier: this browser can't give the page Courier New, which NAVFIT98A prints in. Edge or Chrome can.</span>
              )}
            </div>
          )}
          {printNote && <div className="hint">{printNote}</div>}
        </div>
      )}

      <div className="pdf-body">
        {output ? (
          <iframe ref={frame} title={`Preview of ${fileName}`} src={output.url} />
        ) : (
          <p className="pdf-wait">{error ? "" : chosen.length === 0 ? "There are no summary letters to print." : "Filling in the letters…"}</p>
        )}
      </div>
    </dialog>
  );
}
