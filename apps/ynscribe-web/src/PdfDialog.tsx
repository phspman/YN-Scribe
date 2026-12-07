import { useEffect, useRef, useState } from "react";
import type { Evaluation, ReportingSeniorProfile } from "@ynscribe/core";
import { canLoadLocalFonts, canPrint, loadCourierNew, makePdf, pdfFileName, type PdfOutput } from "./pdfOutput";

type Scope = "selected" | "all";

interface Props {
  evaluations: readonly Evaluation[];
  /** Saved reporting seniors, whose grouping choices decide summary group size and average. */
  reportingSeniors: readonly ReportingSeniorProfile[];
  selected: Evaluation | null;
  docName: string;
  onClose: () => void;
}

/** Preview of the filled NAVPERS forms, with download and print. */
export function PdfDialog({ evaluations, reportingSeniors, selected, docName, onClose }: Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  const frame = useRef<HTMLIFrameElement>(null);
  const printableAll = evaluations.filter(canPrint);
  const [scope, setScope] = useState<Scope>(selected && canPrint(selected) ? "selected" : "all");
  const [maskSSN, setMaskSSN] = useState(false);
  const [output, setOutput] = useState<(PdfOutput & { url: string }) | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [printNote, setPrintNote] = useState<string | null>(null);
  // Bumped to render again once Courier New becomes available.
  const [fontTry, setFontTry] = useState(0);

  const reports = scope === "selected" && selected ? [selected] : sortForPrint(printableAll);

  useEffect(() => {
    dialog.current?.showModal();
  }, []);

  // Re-render whenever the choice changes; drop results that arrive after a newer request.
  useEffect(() => {
    let current = true;
    let url: string | null = null;
    setError(null);
    setPrintNote(null);
    if (reports.length === 0) {
      setOutput(null);
      return;
    }
    makePdf(reports, evaluations, reportingSeniors, maskSSN).then(
      (out) => {
        if (!current) return;
        url = URL.createObjectURL(out.blob);
        setOutput({ ...out, url });
      },
      (e: unknown) => current && setError(e instanceof Error ? e.message : String(e)),
    );
    return () => {
      current = false;
      if (url) URL.revokeObjectURL(url);
    };
    // `reports` is derived from these.
  }, [scope, maskSSN, evaluations, reportingSeniors, selected, fontTry]);

  // A click is what lets the browser ask for the font, so this runs from the button.
  const askForCourierNew = () => {
    void loadCourierNew().then((font) => {
      if (font) setFontTry((n) => n + 1);
      else setPrintNote("Courier New is still unavailable. Check that it's installed and that this page may use your fonts (the site permissions next to the address bar).");
    });
  };
  const fallbackFont = output?.font === "Courier";

  const fileName = pdfFileName(reports, docName);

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

  const skipped = evaluations.length - printableAll.length;

  return (
    <dialog
      ref={dialog}
      className="pdf-dialog"
      aria-labelledby="pdf-title"
      // Escape: unmount straight away rather than waiting for the close event.
      onCancel={(e) => {
        e.preventDefault();
        onClose();
      }}
      onClose={onClose}
    >
      <header className="pdf-head">
        <h2 id="pdf-title">Print / PDF</h2>
        <div className="pdf-options">
          <div className="segmented" role="radiogroup" aria-label="Reports to include">
            <label className={scope === "selected" ? "on" : undefined}>
              <input type="radio" name="pdf-scope" checked={scope === "selected"} disabled={!selected || !canPrint(selected)} onChange={() => setScope("selected")} />
              This report
            </label>
            <label className={scope === "all" ? "on" : undefined}>
              <input type="radio" name="pdf-scope" checked={scope === "all"} disabled={printableAll.length === 0} onChange={() => setScope("all")} />
              All reports ({printableAll.length})
            </label>
          </div>
          <label className="checkbox" title="Prints ***-**-1234 in blocks 4 and 27, for drafts and routing copies">
            <input type="checkbox" checked={maskSSN} onChange={(e) => setMaskSSN(e.target.checked)} />
            Mask SSNs (working copy)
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

      {(output?.overflow.length || skipped > 0 || printNote || error || fallbackFont) && (
        <div className="pdf-notes">
          {error && <div className="issue error">Couldn't make the PDF: {error}</div>}
          {output && output.overflow.length > 0 && (
            <div className="issue warning">
              Text that doesn't fit was cut off. Shorten it before printing the final copy:
              <ul>
                {[...new Set(output.overflow)].map((o) => (
                  <li key={o}>{o}</li>
                ))}
              </ul>
            </div>
          )}
          {skipped > 0 && scope === "all" && (
            <div className="hint">
              {skipped} report{skipped === 1 ? " has" : "s have"} no form type and {skipped === 1 ? "is" : "are"} left out.
            </div>
          )}
          {fallbackFont && (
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
          <p className="pdf-wait">{error ? "" : reports.length === 0 ? "There are no reports to print." : "Filling in the forms…"}</p>
        )}
      </div>
    </dialog>
  );
}

/** Printing order for a batch: by name, then period end. */
function sortForPrint(list: readonly Evaluation[]): Evaluation[] {
  return [...list].sort(
    (a, b) =>
      a.member.lastName.localeCompare(b.member.lastName) ||
      a.member.firstName.localeCompare(b.member.firstName) ||
      (a.periodEnd ?? "").localeCompare(b.periodEnd ?? ""),
  );
}
