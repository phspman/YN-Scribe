import { useMemo, useState } from "react";
import {
  EDITABLE_REPORT_TYPES,
  REPORT_TYPE_INFO,
  formatNavyDate,
  validateEvaluation,
  type Evaluation,
  type ReportType,
} from "@ynscribe/core";

interface Props {
  evaluations: readonly Evaluation[];
  selectedId: string | null;
  onSelect: (id: string) => void;
  onNew: (type: ReportType) => void;
  onDuplicate: () => void;
  onDelete: () => void;
}

export function ReportList({ evaluations, selectedId, onSelect, onNew, onDuplicate, onDelete }: Props) {
  const [query, setQuery] = useState("");

  const rows = useMemo(() => {
    const q = query.trim().toUpperCase();
    return [...evaluations]
      .filter((e) => {
        if (!q) return true;
        const hay = [e.member.lastName, e.member.firstName, e.member.rate, e.command, REPORT_TYPE_INFO[e.reportType].displayName]
          .join(" ")
          .toUpperCase();
        return hay.includes(q);
      })
      .sort(
        (a, b) =>
          a.member.lastName.localeCompare(b.member.lastName) ||
          a.member.firstName.localeCompare(b.member.firstName) ||
          (a.periodEnd ?? "").localeCompare(b.periodEnd ?? ""),
      )
      .map((e) => ({ e, v: validateEvaluation(e) }));
  }, [evaluations, query]);

  return (
    <aside className="sidebar" aria-label="Reports">
      <div className="sidebar-tools">
        <input type="search" placeholder={`Search ${evaluations.length} report${evaluations.length === 1 ? "" : "s"}`} value={query} onChange={(e) => setQuery(e.target.value)} aria-label="Search reports" />
        <div className="sidebar-buttons">
          <select
            aria-label="New report"
            value=""
            onChange={(e) => {
              if (e.target.value) onNew(e.target.value as ReportType);
            }}
          >
            <option value="">New report…</option>
            {EDITABLE_REPORT_TYPES.map((t) => (
              <option key={t} value={t}>
                {REPORT_TYPE_INFO[t].displayName}
              </option>
            ))}
          </select>
          <button type="button" onClick={onDuplicate} disabled={!selectedId} title="Copy the selected report to start a new one">
            Duplicate
          </button>
          <button type="button" onClick={onDelete} disabled={!selectedId} className="danger">
            Delete
          </button>
        </div>
      </div>
      <ul className="report-list" role="listbox" aria-label="Reports">
        {rows.map(({ e, v }) => (
          <li
            key={e.id}
            role="option"
            aria-selected={e.id === selectedId}
            className={e.id === selectedId ? "selected" : undefined}
            tabIndex={0}
            onClick={() => onSelect(e.id)}
            onKeyDown={(ev) => {
              if (ev.key === "Enter" || ev.key === " ") {
                ev.preventDefault();
                onSelect(e.id);
              }
            }}
          >
            <div className="row-main">
              <span className="row-name">{[e.member.lastName, e.member.firstName].filter(Boolean).join(", ") || "(no name)"}</span>
              <span className="row-status">
                {v.errors.length > 0 ? (
                  <span className="dot error" title={`${v.errors.length} error(s)`}>{v.errors.length}</span>
                ) : v.warnings.length > 0 ? (
                  <span className="dot warning" title={`${v.warnings.length} warning(s)`}>{v.warnings.length}</span>
                ) : (
                  <span className="dot ok" title="No problems found">✓</span>
                )}
              </span>
            </div>
            <div className="row-sub">
              {[e.member.rate, REPORT_TYPE_INFO[e.reportType].displayName, e.periodEnd ? `to ${formatNavyDate(e.periodEnd)}` : null]
                .filter(Boolean)
                .join(" · ")}
            </div>
          </li>
        ))}
        {rows.length === 0 && <li className="empty-row">No reports match “{query}”.</li>}
      </ul>
    </aside>
  );
}
