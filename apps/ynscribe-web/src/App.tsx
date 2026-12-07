import { useCallback, useEffect, useRef, useState } from "react";
import appLogo from "./assets/yn-scribe-logo.png";
import {
  AccDBImportError,
  AccessWriteError,
  YNScribeDocumentError,
  duplicateEvaluation,
  mergeImport,
  newDocument,
  newEvaluation,
  newReportingSeniorProfile,
  reportingSeniorLabel,
  sameReportingSenior,
  type AccDBImportResult,
  type Evaluation,
  type YNScribeDocument,
  type ReportType,
  type ReportingSenior,
  type ReportingSeniorProfile,
  type SummaryCounts,
  type SummaryProfile,
  withRsca,
  withRscaOnReport,
  withSummaryCounts,
} from "@ynscribe/core";
import {
  canSaveInPlace,
  exportAccDBFile,
  importAccDBFromDisk,
  openDocumentFile,
  readDroppedFile,
  saveDocumentFile,
  type SaveTarget,
} from "./fileAccess";
import { LetterDialog } from "./LetterDialog";
import { PdfDialog } from "./PdfDialog";
import { ReportEditor } from "./ReportEditor";
import { ReportList } from "./ReportList";
import { ReportingSeniors } from "./ReportingSeniors";
import { SummaryGroups } from "./SummaryGroups";

type Notice = { kind: "info" | "error"; text: string } | null;
type View = "reports" | "groups" | "seniors";

const UNTITLED: SaveTarget = { name: "Untitled.ynscribe", handle: null };
const isMac = typeof navigator !== "undefined" && /Mac|iPhone|iPad/.test(navigator.platform);
const MOD = isMac ? "⌘" : "Ctrl+";

/** First report in list order (by name), to select after opening a file. */
function firstReportId(evaluations: readonly Evaluation[]): string | null {
  const sorted = [...evaluations].sort((a, b) => a.member.lastName.localeCompare(b.member.lastName));
  return sorted[0]?.id ?? null;
}

export function App() {
  const [doc, setDoc] = useState<YNScribeDocument>(newDocument);
  const [target, setTarget] = useState<SaveTarget>(UNTITLED);
  const [dirty, setDirty] = useState(false);
  const [notice, setNotice] = useState<Notice>(null);
  const [dragging, setDragging] = useState(false);
  const [view, setView] = useState<View>("reports");
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [pdfOpen, setPdfOpen] = useState(false);
  /** The summary letter dialog: open for a summary group's key, or for every letter when the key is null. */
  const [letterFor, setLetterFor] = useState<{ groupKey: string | null } | null>(null);
  const busy = useRef(false);

  // Warn before closing the tab with unsaved work.
  useEffect(() => {
    if (!dirty) return;
    const onBeforeUnload = (e: BeforeUnloadEvent) => {
      e.preventDefault();
      e.returnValue = "";
    };
    window.addEventListener("beforeunload", onBeforeUnload);
    return () => window.removeEventListener("beforeunload", onBeforeUnload);
  }, [dirty]);

  useEffect(() => {
    document.title = `${dirty ? "• " : ""}${target.name} — YN Scribe`;
  }, [dirty, target.name]);

  const confirmDiscard = useCallback(
    () => !dirty || window.confirm(`${target.name} has unsaved changes. Discard them?`),
    [dirty, target.name],
  );

  /** Runs a file action, turning failures into an on-screen message. */
  const run = useCallback(async (action: () => Promise<void>) => {
    if (busy.current) return;
    busy.current = true;
    try {
      await action();
    } catch (e) {
      const known = e instanceof AccDBImportError || e instanceof YNScribeDocumentError || e instanceof AccessWriteError;
      setNotice({ kind: "error", text: known ? e.message : `Something went wrong: ${e instanceof Error ? e.message : String(e)}` });
    } finally {
      busy.current = false;
    }
  }, []);

  /** Every edit goes through here so the document is marked unsaved. */
  const edit = useCallback((fn: (d: YNScribeDocument) => YNScribeDocument) => {
    setDoc(fn);
    setDirty(true);
  }, []);

  const updateEvaluation = useCallback(
    (id: string, fn: (e: Evaluation) => Evaluation) =>
      edit((d) => ({ ...d, evaluations: d.evaluations.map((e) => (e.id === id ? fn(e) : e)) })),
    [edit],
  );

  const loadDocument = (next: YNScribeDocument, nextTarget: SaveTarget, message: string) => {
    setDoc(next);
    setTarget(nextTarget);
    setDirty(false);
    setSelectedId(firstReportId(next.evaluations));
    setView("reports");
    setNotice({ kind: "info", text: message });
  };

  const applyImport = useCallback(
    (result: AccDBImportResult) => {
      edit((d) => mergeImport(d, result));
      // An untitled document takes its name from the first database imported into it.
      setTarget((t) => (t !== UNTITLED ? t : { name: result.sourceName.replace(/\.(accdb|mdb)$/i, ".ynscribe"), handle: null }));
      setSelectedId((id) => id ?? firstReportId(result.evaluations));
      setView("reports");
      setNotice({
        kind: "info",
        text: `${result.sourceName}: ${result.messages.join(". ")}. Save to keep them in a .ynscribe file.`,
      });
    },
    [edit],
  );

  const onNew = () => {
    if (!confirmDiscard()) return;
    setDoc(newDocument());
    setTarget(UNTITLED);
    setDirty(false);
    setSelectedId(null);
    setNotice(null);
  };

  const onOpen = () =>
    run(async () => {
      if (!confirmDiscard()) return;
      const opened = await openDocumentFile();
      if (!opened) return;
      loadDocument(opened.doc, { name: opened.name, handle: opened.handle }, `Opened ${opened.name}: ${opened.doc.evaluations.length} report(s).`);
    });

  const onImport = () =>
    run(async () => {
      const result = await importAccDBFromDisk();
      if (result) applyImport(result);
    });

  const onExportAccDB = () =>
    run(async () => {
      const out = await exportAccDBFile(doc, target.name);
      if (!out) return;
      const where = out.downloaded ? `Downloaded ${out.name}.` : `Exported ${out.name}.`;
      const more = out.notes.length > 3 ? ` And ${out.notes.length - 3} more like these.` : "";
      const notes = out.notes.length ? ` Note: ${out.notes.slice(0, 3).join(" ")}${more}` : "";
      setNotice({
        kind: "info",
        text: `${where} It has ${out.reports} report(s) for NAVFIT98A. Open it in NAVFIT98A and check the reports before you rely on it. Summary letter profiles aren't exported.${notes}`,
      });
    });

  const onSave = (saveAs: boolean) =>
    run(async () => {
      const saved = await saveDocumentFile(doc, target, saveAs);
      if (!saved) return;
      setTarget(saved);
      setDirty(false);
      setNotice({
        kind: "info",
        text: saved.handle ? `Saved ${saved.name}.` : `Downloaded ${saved.name}. Move it from your Downloads folder to where you keep your records.`,
      });
    });

  // Report list actions.
  const onNewReport = (reportType: ReportType) => {
    const e = newEvaluation({ reportType });
    edit((d) => ({ ...d, evaluations: [...d.evaluations, e] }));
    setSelectedId(e.id);
    setView("reports");
  };
  const onDuplicate = () => {
    const source = doc.evaluations.find((e) => e.id === selectedId);
    if (!source) return;
    const copy = duplicateEvaluation(source);
    edit((d) => ({ ...d, evaluations: [...d.evaluations, copy] }));
    setSelectedId(copy.id);
    setNotice({ kind: "info", text: "Duplicated the report. Update the period, marks and comments for the new one." });
  };
  const onDelete = () => {
    const victim = doc.evaluations.find((e) => e.id === selectedId);
    if (!victim) return;
    const name = [victim.member.lastName, victim.member.firstName].filter(Boolean).join(", ") || "this report";
    if (!window.confirm(`Delete the report for ${name}? To get it back, close without saving or open an earlier copy of the file.`)) return;
    edit((d) => ({ ...d, evaluations: d.evaluations.filter((e) => e.id !== victim.id) }));
    setSelectedId(firstReportId(doc.evaluations.filter((e) => e.id !== victim.id)));
  };

  const onSaveProfile = (senior: ReportingSenior) => {
    edit((d) =>
      d.reportingSeniors.some((p) => sameReportingSenior(p.senior, senior))
        ? d
        : { ...d, reportingSeniors: [...d.reportingSeniors, newReportingSeniorProfile(senior)] },
    );
    setNotice({ kind: "info", text: "Saved the reporting senior. Use it on other reports from the Reporting Senior section." });
  };
  const onOpenReport = (id: string) => {
    setSelectedId(id);
    setView("reports");
  };
  const onFillCounts = (ids: readonly string[], counts: SummaryCounts) => {
    const set = new Set(ids);
    edit((d) => ({ ...d, evaluations: d.evaluations.map((e) => (set.has(e.id) ? withSummaryCounts(e, counts) : e)) }));
    setNotice({ kind: "info", text: `Filled block 43 on ${ids.length} report(s). Save to keep the change.` });
  };

  /** Turns on grouping enlisted across UICs for a reporting senior, saving them first if they aren't saved yet. */
  const onGroupAcrossUICs = (senior: ReportingSenior) => {
    edit((d) => {
      const known = d.reportingSeniors.some((p) => sameReportingSenior(p.senior, senior));
      return {
        ...d,
        reportingSeniors: known
          ? d.reportingSeniors.map((p) => (sameReportingSenior(p.senior, senior) ? { ...p, groupEnlistedAcrossUICs: true } : p))
          : [...d.reportingSeniors, { ...newReportingSeniorProfile(senior), groupEnlistedAcrossUICs: true }],
      };
    });
    setNotice({
      kind: "info",
      text: `${reportingSeniorLabel(senior)}: enlisted reports are now grouped across UICs. Change this under Reporting Seniors.`,
    });
  };

  const onSaveSummaryProfile = (profile: SummaryProfile, index: number | null) =>
    edit((d) => ({
      ...d,
      summaryProfiles: index == null ? [...d.summaryProfiles, profile] : d.summaryProfiles.map((p, i) => (i === index ? profile : p)),
    }));

  const onProfilesChange = (reportingSeniors: ReportingSeniorProfile[]) => edit((d) => ({ ...d, reportingSeniors }));

  const onPdf = () => {
    if (doc.evaluations.length === 0) {
      setNotice({ kind: "info", text: "There are no reports to print yet." });
      return;
    }
    setPdfOpen(true);
  };

  // Keyboard shortcuts: Ctrl/⌘+S save, +Shift save as, +O open, +P print/PDF.
  const shortcuts = useRef({ onSave, onOpen, onPdf });
  shortcuts.current = { onSave, onOpen, onPdf };
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (!(e.ctrlKey || e.metaKey)) return;
      const key = e.key.toLowerCase();
      if (key === "s") {
        e.preventDefault();
        void shortcuts.current.onSave(e.shiftKey);
      } else if (key === "o") {
        e.preventDefault();
        void shortcuts.current.onOpen();
      } else if (key === "p") {
        // Printing this page itself is of no use; print the forms instead.
        e.preventDefault();
        shortcuts.current.onPdf();
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, []);

  const onDrop = (e: React.DragEvent) => {
    e.preventDefault();
    setDragging(false);
    const file = e.dataTransfer.files[0];
    if (!file) return;
    void run(async () => {
      const read = await readDroppedFile(file);
      if (read.kind === "accdb") {
        applyImport(read.result);
      } else {
        if (!confirmDiscard()) return;
        // A dropped file has no handle, so Save asks where to write.
        loadDocument(read.doc, { name: file.name, handle: null }, `Opened ${file.name}: ${read.doc.evaluations.length} report(s).`);
      }
    });
  };

  const selected = doc.evaluations.find((e) => e.id === selectedId) ?? null;
  const isEmpty = doc.evaluations.length === 0 && doc.reportingSeniors.length === 0;

  return (
    <div
      className={`app${dragging ? " dragging" : ""}`}
      onDragOver={(e) => {
        if (!e.dataTransfer.types.includes("Files")) return;
        e.preventDefault();
        setDragging(true);
      }}
      onDragLeave={(e) => {
        if (e.currentTarget === e.target) setDragging(false);
      }}
      onDrop={onDrop}
    >
      <header className="toolbar">
        <div className="brand">
          <span className="brand-mark">
            <img className="brand-logo" src={appLogo} alt="" />
            YN Scribe
          </span>
          <span className="file-name" title={target.name}>
            {target.name}
            {dirty && <span className="dirty" aria-label="unsaved changes"> • unsaved</span>}
          </span>
        </div>
        {!isEmpty && (
          <nav className="tabs" aria-label="Views">
            <button className={view === "reports" ? "active" : undefined} aria-current={view === "reports" ? "page" : undefined} onClick={() => setView("reports")}>
              Reports ({doc.evaluations.length})
            </button>
            <button className={view === "groups" ? "active" : undefined} aria-current={view === "groups" ? "page" : undefined} onClick={() => setView("groups")} disabled={doc.evaluations.length === 0}>
              Summary Groups
            </button>
            <button className={view === "seniors" ? "active" : undefined} aria-current={view === "seniors" ? "page" : undefined} onClick={() => setView("seniors")}>
              Reporting Seniors ({doc.reportingSeniors.length})
            </button>
          </nav>
        )}
        <nav className="actions" aria-label="File">
          <button onClick={onNew}>New</button>
          <button onClick={onOpen} title={`Open a YN Scribe file (${MOD}O)`}>
            Open…
          </button>
          <button onClick={onImport} title="Import reports from a NAVFIT98A .accdb database">
            Import…
          </button>
          <button onClick={onExportAccDB} disabled={doc.evaluations.length === 0} title="Save the reports as a NAVFIT98A .accdb database">
            Export .accdb…
          </button>
          <button className="primary" onClick={() => onSave(false)} title={`Save (${MOD}S)`}>
            Save
          </button>
          <button onClick={() => onSave(true)} title={`Save as a new file (${MOD}Shift+S)`}>
            Save As…
          </button>
          <button onClick={onPdf} disabled={doc.evaluations.length === 0} title={`Preview, print or download the filled-in forms (${MOD}P)`}>
            Print / PDF…
          </button>
        </nav>
      </header>

      {notice && (
        <div className={`notice ${notice.kind}`} role={notice.kind === "error" ? "alert" : "status"}>
          <span>{notice.text}</span>
          <button className="link" onClick={() => setNotice(null)} aria-label="Dismiss">
            ✕
          </button>
        </div>
      )}

      <main>
        {isEmpty ? (
          <EmptyState onOpen={onOpen} onImport={onImport} onNewReport={() => onNewReport("FitRep")} />
        ) : view === "groups" ? (
          <SummaryGroups
            evaluations={doc.evaluations}
            reportingSeniors={doc.reportingSeniors}
            onOpenReport={onOpenReport}
            onFillCounts={onFillCounts}
            onGroupAcrossUICs={onGroupAcrossUICs}
            onFillRsca={(ids, paygrade, value) => {
              const set = new Set(ids);
              edit((d) => ({ ...d, evaluations: d.evaluations.map((e) => (set.has(e.id) ? withRscaOnReport(e, paygrade, value) : e)) }));
              setNotice({ kind: "info", text: `Put the PSG RSCA (${value.toFixed(2)}) on ${ids.length} report(s). Save to keep the change.` });
            }}
            onSaveRsca={(senior, paygrade, entry) => edit((d) => ({ ...d, reportingSeniors: withRsca(d.reportingSeniors, senior, paygrade, entry) }))}
            onSummaryLetter={(groupKey) => setLetterFor({ groupKey })}
          />
        ) : view === "seniors" ? (
          <ReportingSeniors profiles={doc.reportingSeniors} evaluations={doc.evaluations} onChange={onProfilesChange} />
        ) : (
          <div className="split">
            <ReportList
              evaluations={doc.evaluations}
              selectedId={selectedId}
              onSelect={setSelectedId}
              onNew={onNewReport}
              onDuplicate={onDuplicate}
              onDelete={onDelete}
            />
            <div className="editor-pane">
              {selected ? (
                <ReportEditor
                  key={selected.id}
                  evaluation={selected}
                  update={(fn) => updateEvaluation(selected.id, fn)}
                  profiles={doc.reportingSeniors}
                  onSaveProfile={onSaveProfile}
                />
              ) : (
                <section className="empty">
                  <h1>No report selected</h1>
                  <p>Choose a report on the left, or start a new one.</p>
                </section>
              )}
            </div>
          </div>
        )}
      </main>

      <footer className="footer">
        <span>
          Your reports stay on this computer. This page makes no network connections; data leaves only in files you save.
        </span>
        {!canSaveInPlace() && <span>In this browser, Save downloads a copy. Use Edge or Chrome to save in place.</span>}
        <span className="version">
          YN Scribe {__YNSCRIBE_VERSION__} ({__YNSCRIBE_BUILD_DATE__})
        </span>
      </footer>

      {pdfOpen && <PdfDialog evaluations={doc.evaluations} reportingSeniors={doc.reportingSeniors} selected={view === "reports" ? selected : null} docName={target.name} onClose={() => setPdfOpen(false)} />}

      {letterFor && (
        <LetterDialog
          evaluations={doc.evaluations}
          reportingSeniors={doc.reportingSeniors}
          summaryProfiles={doc.summaryProfiles}
          groupKey={letterFor.groupKey}
          docName={target.name}
          onSaveProfile={onSaveSummaryProfile}
          onClose={() => setLetterFor(null)}
        />
      )}

      {dragging && <div className="drop-overlay">Drop a .ynscribe or NAVFIT98A .accdb file</div>}
    </div>
  );
}

function EmptyState({ onOpen, onImport, onNewReport }: { onOpen: () => void; onImport: () => void; onNewReport: () => void }) {
  return (
    <section className="empty welcome">
      <img className="empty-logo" src={appLogo} alt="" />
      <h1>No reports yet</h1>
      <p>Open a YN Scribe file, bring in your reports from NAVFIT98A, or start a new report. You can also drop a file anywhere on this page.</p>
      <div className="empty-actions">
        <button className="primary" onClick={onImport}>
          Import NAVFIT98A database (.accdb)
        </button>
        <button onClick={onOpen}>Open YN Scribe file (.ynscribe)</button>
        <button onClick={onNewReport}>Start a new report</button>
      </div>
    </section>
  );
}
