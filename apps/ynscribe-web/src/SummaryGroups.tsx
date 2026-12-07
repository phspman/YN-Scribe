import { useMemo, useState } from "react";
import {
  REPORT_TYPE_INFO,
  SUMMARY_COUNT_FIELDS,
  formatAverage,
  formatNavyDate,
  EVAL_TYPE_DISPLAY,
  reportsOutsideSummaryGroups,
  memberTraitAverage,
  nobLetters,
  planRsca,
  rscaCycleGroups,
  rscaReportsOutsideGroups,
  rscaFor,
  rscaPlacement,
  showsRsca,
  reportingSeniorLabel,
  sameReportingSenior,
  summaryCountsDiffer,
  summaryGroups,
  type Evaluation,
  type QuotaCheck,
  type ReportingSenior,
  type ReportingSeniorProfile,
  type RscaEntry,
  type RscaPlan,
  type SummaryCounts,
  type SummaryGroup,
} from "@ynscribe/core";

interface Props {
  evaluations: readonly Evaluation[];
  /** Saved reporting seniors, whose choice to group enlisted across UICs shapes the groups. */
  reportingSeniors: readonly ReportingSeniorProfile[];
  /** Shows a report in the report editor. */
  onOpenReport: (id: string) => void;
  /** Writes the tallied counts into block 43 of these reports. */
  onFillCounts: (ids: readonly string[], counts: SummaryCounts) => void;
  /** Groups a reporting senior's enlisted reports across UICs. */
  onGroupAcrossUICs: (senior: ReportingSenior) => void;
  /** Saves a reporting senior's RSCA for a paygrade, or removes it when null. */
  onSaveRsca: (senior: ReportingSenior, paygrade: string, entry: RscaEntry | null) => void;
  /** Puts the RSCA where each of these reports' forms take it (CHIEFEVAL block 44, E5/E6 comments). */
  onFillRsca: (ids: readonly string[], paygrade: string, rsca: number) => void;
  /** Opens the summary letter for a group, or every letter when null. */
  onSummaryLetter: (groupKey: string | null) => void;
}

const SHORT: Record<(typeof SUMMARY_COUNT_FIELDS)[number][0], string> = {
  summarySP: "SP",
  summaryProg: "Prog",
  summaryProm: "Prom",
  summaryMP: "MP",
  summaryEP: "EP",
};

const memberName = (e: Evaluation) => [e.member.lastName, e.member.firstName].filter(Boolean).join(", ") || "(no name)";
const groupTitle = (g: SummaryGroup) => [REPORT_TYPE_INFO[g.reportType].displayName, g.paygrade, g.promotionStatus].filter(Boolean).join(" · ");
/** What else the group's reports share, beyond the title: block 5, category or UIC, report type and billet subcategory. */
const groupTraits = (g: SummaryGroup) =>
  [
    g.dutyStatus,
    g.reportType === "FitRep" || g.categoryOrUic === "All UICs" ? g.categoryOrUic : `UIC ${g.categoryOrUic}`,
    g.reportKind === "regular" ? null : EVAL_TYPE_DISPLAY[g.reportKind],
    g.billetSubcategory === "NA" ? null : g.billetSubcategory,
  ].filter(Boolean) as string[];
/** Other groups of the same reporting senior that differ from `g` only by UIC: what grouping across UICs would merge. */
function otherUICGroups(g: SummaryGroup, groups: readonly SummaryGroup[]): SummaryGroup[] {
  if (g.reportType === "FitRep" || g.categoryOrUic === "All UICs" || !g.reportingSenior) return [];
  const rs = g.reportingSenior;
  return groups.filter(
    (o) =>
      o !== g &&
      o.reportType === g.reportType &&
      o.paygrade === g.paygrade &&
      o.dutyStatus === g.dutyStatus &&
      o.promotionStatus === g.promotionStatus &&
      o.periodEnd === g.periodEnd &&
      o.reportKind === g.reportKind &&
      o.billetSubcategory === g.billetSubcategory &&
      o.reportingSenior != null &&
      sameReportingSenior(o.reportingSenior, rs),
  );
}
const differing = (g: SummaryGroup) => g.reports.filter((r) => summaryCountsDiffer(r, g.counts));

/** Reports grouped into summary groups as BUPERSINST 1610.10H tables 1-3 and 1-4 define them. */
export function SummaryGroups({ evaluations, reportingSeniors, onOpenReport, onFillCounts, onGroupAcrossUICs, onSaveRsca, onFillRsca, onSummaryLetter }: Props) {
  const groups = useMemo(() => summaryGroups(evaluations, { reportingSeniors }), [evaluations, reportingSeniors]);
  const outside = useMemo(() => reportsOutsideSummaryGroups(evaluations), [evaluations]);
  const nob = useMemo(() => nobLetters(evaluations, { reportingSeniors }), [evaluations, reportingSeniors]);
  const [selectedKey, setSelectedKey] = useState<string | null>(groups[0]?.key ?? null);
  // A group's key changes when a report joins or leaves it; then keep showing the group that holds its first report.
  const [anchorId, setAnchorId] = useState<string | null>(groups[0]?.reports[0]?.id ?? null);
  const selected =
    groups.find((g) => g.key === selectedKey) ?? groups.find((g) => g.reports.some((r) => r.id === anchorId)) ?? groups[0] ?? null;

  const select = (g: SummaryGroup) => {
    setSelectedKey(g.key);
    setAnchorId(g.reports[0]?.id ?? null);
  };

  return (
    <div className="split">
      <aside className="sidebar" aria-label="Summary groups">
        <div className="sidebar-tools">
          <span className="subtitle">
            Reports that share form, paygrade, duty status, competitive category (officers) or UIC (enlisted), promotion
            status, period end, type of report, billet subcategory and reporting senior. Latest first.
          </span>
          <button type="button" onClick={() => onSummaryLetter(null)} disabled={groups.length === 0 && outside.length === 0}>
            All summary letters…
          </button>
        </div>
        <ul className="report-list" role="listbox" aria-label="Summary groups">
          {groups.map((g) => {
            const off = differing(g).length;
            const over = g.quota?.problems.length ?? 0;
            return (
              <li
                key={g.key}
                role="option"
                aria-selected={g === selected}
                className={g === selected ? "selected" : undefined}
                tabIndex={0}
                onClick={() => select(g)}
                onKeyDown={(ev) => {
                  if (ev.key === "Enter" || ev.key === " ") {
                    ev.preventDefault();
                    select(g);
                  }
                }}
              >
                <div className="row-main">
                  <span className="row-name">{groupTitle(g)}</span>
                  <span className="row-status">
                    {over > 0 ? (
                      <span className="dot error" title={g.quota!.problems.join(" ")}>!</span>
                    ) : off > 0 ? (
                      <span className="dot warning" title={`Block 43 differs on ${off} report(s)`}>{off}</span>
                    ) : (
                      <span className="dot ok" title="Block 43 matches">✓</span>
                    )}
                  </span>
                </div>
                <div className="row-sub">
                  {[
                    g.periodEnd ? `to ${formatNavyDate(g.periodEnd)}` : "no period end",
                    ...groupTraits(g),
                    g.reportingSenior ? reportingSeniorLabel(g.reportingSenior) : "no reporting senior",
                    `${g.stats.size} report${g.stats.size === 1 ? "" : "s"}`,
                  ].join(" · ")}
                </div>
              </li>
            );
          })}
        </ul>
        {outside.length > 0 && (
          <section className="nob-letters" aria-label="Reports in no summary group">
            <p className="section-note">
              {outside.length} report{outside.length === 1 ? " has" : "s have"} an NOB promotion recommendation and{" "}
              {outside.length === 1 ? "is" : "are"} in no summary group. Each reporting senior and end date gets its own letter.
            </p>
            <ul>
              {nob.map((l) => (
                <li key={l.key}>
                  <span>
                    {[
                      l.reportingSenior ? reportingSeniorLabel(l.reportingSenior) : "No reporting senior",
                      l.periodEnd ? `to ${formatNavyDate(l.periodEnd)}` : "no period end",
                      `${l.reports.length} report${l.reports.length === 1 ? "" : "s"}`,
                    ].join(" · ")}
                  </span>
                  <button type="button" onClick={() => onSummaryLetter(l.key)}>
                    Summary letter…
                  </button>
                </li>
              ))}
            </ul>
          </section>
        )}
      </aside>
      <div className="editor-pane">
        {selected ? (
          <GroupDetail
            group={selected}
            otherUICs={otherUICGroups(selected, groups)}
            onOpenReport={onOpenReport}
            onFillCounts={onFillCounts}
            onGroupAcrossUICs={onGroupAcrossUICs}
            onSaveRsca={onSaveRsca}
            onFillRsca={onFillRsca}
            rsca={rscaFor(reportingSeniors, selected.reportingSenior, selected.paygrade)}
            cycle={rscaCycleGroups(selected, groups)}
            outside={rscaReportsOutsideGroups(selected, evaluations)}
            onSummaryLetter={onSummaryLetter}
          />
        ) : (
          <section className="empty">
            <h1>No summary groups</h1>
            <p>Add reports to see them grouped as the forms count them.</p>
          </section>
        )}
      </div>
    </div>
  );
}

function GroupDetail({
  group: g,
  otherUICs,
  onOpenReport,
  onFillCounts,
  onGroupAcrossUICs,
  onSaveRsca,
  onFillRsca,
  rsca,
  cycle,
  outside,
  onSummaryLetter,
}: {
  group: SummaryGroup;
  otherUICs: readonly SummaryGroup[];
  rsca: RscaEntry | null;
  cycle: readonly SummaryGroup[];
  outside: readonly Evaluation[];
} & Omit<Props, "evaluations" | "reportingSeniors">) {
  const off = differing(g);
  const plan = rsca ? planRsca(rsca, g.reports) : null;
  // Other groups of this senior in this paygrade ending the same day move the same RSCA, and so do
  // their reports with an NOB recommendation that grade some traits.
  const cyclePlan = rsca && (cycle.length > 1 || outside.length > 0) ? planRsca(rsca, [...cycle.flatMap((c) => c.reports), ...outside]) : null;
  // Nothing to compare against before the senior's first report in this paygrade.
  const vsRsca = plan && plan.before.reports > 0 ? new Map(plan.members.map((m) => [m.evaluationId, m.vsRsca])) : null;
  const missingRec = g.reports.filter((r) => !r.individualRecommendation).length;
  let rank = 0;

  return (
    <div className="editor">
      <div className="editor-header">
        <div className="editor-title">
          <h1>{groupTitle(g)}</h1>
          <span className="subtitle">
            {[
              g.periodEnd ? `Period ending ${formatNavyDate(g.periodEnd)}` : "No period end",
              ...groupTraits(g),
              g.reportingSenior ? reportingSeniorLabel(g.reportingSenior) : "No reporting senior",
            ].join(" · ")}
          </span>
        </div>
        <div className="editor-actions">
          <button type="button" onClick={() => onSummaryLetter(g.key)}>
            Summary letter…
          </button>
        </div>
      </div>

      {otherUICs.length > 0 && g.reportingSenior && (
        <div className="group-uic" role="status">
          <span>
            This reporting senior also has {otherUICs.reduce((n, o) => n + o.stats.size, 0)} report(s) like these under{" "}
            {otherUICs.map((o) => `UIC ${o.categoryOrUic}`).join(", ")}. A reporting senior with more than one UIC may group all
            their enlisted reports together.
          </span>
          <button type="button" onClick={() => onGroupAcrossUICs(g.reportingSenior!)}>
            Group across UICs
          </button>
        </div>
      )}

      <section className="form-section">
        <h2>Summary group</h2>
        <div className="group-stats">
          <Stat label="Reports" value={String(g.stats.size)} />
          <Stat label="Summary group average" value={formatAverage(g.stats.average)} />
          {SUMMARY_COUNT_FIELDS.map(([f, name]) => (
            <Stat key={f} label={name} value={String(g.counts[f])} />
          ))}
        </div>
        <p className="section-note group-note">
          Counts are tallied from the promotion recommendation (block 42) of the reports in this file. Reports with an NOB
          recommendation are in no summary group and leave block 43 blank.
          {missingRec > 0 && ` ${missingRec} report(s) have no recommendation yet.`}
        </p>
        {off.length > 0 && (
          <div className="group-fix" role="status">
            <span>
              Block 43 on {off.length} report{off.length === 1 ? "" : "s"} doesn't match these counts. If some of the group's
              reports are in another file, the entered counts may be right.
            </span>
            <button type="button" onClick={() => onFillCounts(off.map((r) => r.id), g.counts)}>
              Fill block 43 on {off.length} report{off.length === 1 ? "" : "s"}
            </button>
          </div>
        )}
      </section>

      {g.quota && <QuotaPanel quota={g.quota} />}

      {g.reportingSenior && (
        <RscaPanel
          key={g.key}
          group={g}
          entry={rsca}
          plan={plan}
          cycle={cycle}
          outside={outside.length}
          cyclePlan={cyclePlan}
          onSave={(entry) => onSaveRsca(g.reportingSenior!, g.paygrade, entry)}
          onFill={(ids, value) => onFillRsca(ids, g.paygrade, value)}
        />
      )}

      <section className="form-section">
        <h2>Reports by member trait average</h2>
        <div className="table-wrap">
          <table className="group-table">
            <thead>
              <tr>
                <th scope="col" className="num">#</th>
                <th scope="col">Member</th>
                <th scope="col">Rate</th>
                <th scope="col" className="num">Trait avg</th>
                <th scope="col">Recommendation</th>
                {vsRsca && <th scope="col" className="num">vs RSCA</th>}
                <th scope="col">Block 43</th>
                <th scope="col"><span className="visually-hidden">Open</span></th>
              </tr>
            </thead>
            <tbody>
              {g.reports.map((r) => {
                const avg = memberTraitAverage(r);
                if (avg != null) rank += 1;
                const differs = off.includes(r);
                return (
                  <tr key={r.id}>
                    <td className="num">{avg != null ? rank : "—"}</td>
                    <td className="member">{memberName(r)}</td>
                    <td>{r.member.rate}</td>
                    <td className="num">{avg == null ? "—" : formatAverage(avg)}</td>
                    <td>{r.individualRecommendation ?? <span className="issue warning">Not set</span>}</td>
                    {vsRsca && <td className="num">{vsRsca.has(r.id) ? signed(vsRsca.get(r.id)!) : "—"}</td>}
                    <td>
                      {differs ? (
                        <span className="badge warning" title={SUMMARY_COUNT_FIELDS.map(([f]) => `${SHORT[f]} ${r[f] ?? "–"}`).join(", ")}>
                          {SUMMARY_COUNT_FIELDS.map(([f]) => r[f]?.trim() || "0").join("/")}
                        </span>
                      ) : (
                        <span className="badge ok">Matches</span>
                      )}
                    </td>
                    <td className="open">
                      <button type="button" onClick={() => onOpenReport(r.id)}>
                        Open
                      </button>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
        <p className="section-note group-note">
          Block 43 shows the entered counts as SP/Prog/Prom/MP/EP where they differ.
        </p>
      </section>
    </div>
  );
}

function QuotaPanel({ quota: q }: { quota: QuotaCheck }) {
  const mpMax = q.mustPromoteAllowed;
  return (
    <section className="form-section">
      <h2>Early Promote and Must Promote limits</h2>
      <div className="group-stats">
        <Stat label="Early Promote used / allowed" value={`${q.earlyPromote} / ${q.limits.earlyPromote}`} over={q.earlyPromote > q.limits.earlyPromote} />
        <Stat
          label="Must Promote used / allowed"
          value={`${q.mustPromote} / ${mpMax ?? "no limit"}`}
          over={mpMax != null && q.mustPromote > mpMax}
        />
      </div>
      {q.problems.length > 0 && (
        <div className="group-over" role="alert">
          {q.problems.map((p) => (
            <div key={p}>{p}</div>
          ))}
        </div>
      )}
      <p className="section-note group-note">
        {q.limits.basis}, figured on the group's {q.limits.observed} report{q.limits.observed === 1 ? "" : "s"} and rounded up.
        Each Early Promote not used allows one more Must Promote; a group of two may have one of each. Source: BUPERSINST
        1610.10H, table 1-2.
      </p>
    </section>
  );
}

const signed = (n: number) => (n >= 0.005 ? "+" : n <= -0.005 ? "−" : "±") + Math.abs(n).toFixed(2);

/** The reporting senior's RSCA for this paygrade, entered from BUPERS Online, and what this group does to it. */
function RscaPanel({
  group: g,
  entry,
  plan,
  cycle,
  outside,
  cyclePlan,
  onSave,
  onFill,
}: {
  group: SummaryGroup;
  entry: RscaEntry | null;
  plan: RscaPlan | null;
  cycle: readonly SummaryGroup[];
  /** Reports with an NOB recommendation that still count toward the RSCA this cycle. */
  outside: number;
  cyclePlan: RscaPlan | null;
  onSave: (entry: RscaEntry | null) => void;
  onFill: (ids: readonly string[], rsca: number) => void;
}) {
  const [editing, setEditing] = useState(false);
  // An entry with 0 reports has no average to show: start the field blank.
  const shownAverage = (x: RscaEntry | null) => (x && x.reports > 0 ? x.average.toFixed(2) : "");
  const [average, setAverage] = useState(shownAverage(entry));
  const [reports, setReports] = useState(entry ? String(entry.reports) : "");
  const [asOf, setAsOf] = useState(entry?.asOf ?? "");
  const avg = Number(average);
  const count = Number(reports);
  // With 0 reports (a senior's first in this paygrade) the average doesn't matter.
  const canSave = reports.trim() !== "" && Number.isInteger(count) && count >= 0 && (count === 0 || (average.trim() !== "" && avg >= 1 && avg <= 5));

  const save = () => {
    if (!canSave) return;
    onSave({ paygrade: g.paygrade, average: count === 0 ? 0 : avg, reports: count, asOf: asOf || null });
    setEditing(false);
  };

  const enlistedE5E6 = g.reportType === "Eval" && (g.paygrade === "E5" || g.paygrade === "E6");
  // The value the reports take: after this group, or after the whole cycle when there's more than one group.
  const psg = (cyclePlan ?? plan)?.after ?? 0;
  const placeable = plan ? g.reports.filter((r) => rscaPlacement(r, g.paygrade) != null) : [];
  const pending = placeable.filter((r) => !showsRsca(r, g.paygrade, psg));
  const form = (
    <form
      className="rsca-form"
      onSubmit={(ev) => {
        ev.preventDefault();
        save();
      }}
    >
      <label>
        <span>RSCA</span>
        <input type="number" step="0.01" min="1" max="5" inputMode="decimal" value={average} onChange={(e) => setAverage(e.target.value)} placeholder="3.85" />
      </label>
      <label>
        <span>Reports</span>
        <input type="number" step="1" min="0" inputMode="numeric" value={reports} onChange={(e) => setReports(e.target.value)} placeholder="24" />
      </label>
      <label>
        <span>As of</span>
        <input type="date" value={asOf} onChange={(e) => setAsOf(e.target.value)} />
      </label>
      {!canSave && reports.trim() !== "" && (
        <span className="rsca-hint">
          {Number.isInteger(count) && count >= 0 ? "Enter the RSCA, from 1.00 to 5.00." : "Reports must be a whole number."}
        </span>
      )}
      <div className="rsca-form-actions">
        <button type="submit" className="primary" disabled={!canSave}>
          Save
        </button>
        {entry && (
          <button type="button" onClick={() => setEditing(false)}>
            Cancel
          </button>
        )}
      </div>
    </form>
  );

  return (
    <section className="form-section">
      <h2>Reporting senior cumulative average ({g.paygrade})</h2>
      {!entry || editing ? (
        <>
          <p className="section-note group-note">
            Copy the reporting senior's current {g.paygrade} RSCA and the number of reports behind it from their BUPERS Online
            summary (0 reports if these are their first). YN Scribe keeps it with the reporting senior and shows where this group
            leaves it.
          </p>
          {form}
        </>
      ) : (
        <>
          <div className="group-stats">
            <Stat label={`RSCA now, ${entry.reports} report${entry.reports === 1 ? "" : "s"}${entry.asOf ? ` (${formatNavyDate(entry.asOf)})` : ""}`} value={entry.reports ? formatAverage(entry.average) : "—"} />
            <Stat label={`This group's mean, ${plan!.members.length} report${plan!.members.length === 1 ? "" : "s"}`} value={plan!.groupMean == null ? "—" : formatAverage(plan!.groupMean)} />
            <Stat label={`After this group, ${plan!.afterReports} reports`} value={formatAverage(plan!.after)} />
            {cyclePlan && (
              <Stat
                label={`After every ${g.paygrade} report ending ${formatNavyDate(g.periodEnd)} (${[
                  `${cycle.length} group${cycle.length === 1 ? "" : "s"}`,
                  outside > 0 ? `${outside} NOB recommendation${outside === 1 ? "" : "s"}` : null,
                ]
                  .filter(Boolean)
                  .join(", ")}), ${cyclePlan.afterReports} reports`}
                value={formatAverage(cyclePlan.after)}
              />
            )}
            {entry.reports > 0 && <Stat label="Change" value={signed((cyclePlan ?? plan!).after - entry.average)} />}
          </div>
          {placeable.length > 0 && (
            <div className="group-fix" role="status">
              <span>
                {pending.length === 0
                  ? `Every report shows the PSG RSCA, ${formatAverage(psg)}.`
                  : `${pending.length} report${pending.length === 1 ? " doesn't" : "s don't"} show the PSG RSCA, ${formatAverage(psg)}${
                      g.reportType === "ChiefEval" ? ", in block 44" : ", as the last line of the comments"
                    }.`}
              </span>
              {pending.length > 0 && (
                <button type="button" onClick={() => onFill(pending.map((r) => r.id), psg)}>
                  Put it on {pending.length} report{pending.length === 1 ? "" : "s"}
                </button>
              )}
            </div>
          )}
          <p className="section-note group-note">
            The RSCA is the average of every member trait average the reporting senior has given in this paygrade, each report
            counting once; reports with no graded trait don't count. Above zero in the table means above the current RSCA.
            {cycle.length > 1 && " The reporting senior has other groups in this paygrade ending the same day; all of them move the same RSCA."}
            {outside > 0 && " Reports with an NOB recommendation that grade some traits are in no summary group but still count toward the RSCA (6-3)."}
            {cyclePlan && " The reports take the RSCA after all of them."}
            {enlistedE5E6 && " E5 and E6 EVALs must end their comments (block 43) with the post summary group (PSG) RSCA."}
            {g.reportType === "ChiefEval" && " YN Scribe puts the PSG RSCA in the CHIEFEVAL's RSCA box (block 44); the instruction doesn't say whether that box takes it before or after the group."}
            {" "}Source: BUPERSINST 1610.10H.
          </p>
          <div className="rsca-actions">
            <button
              type="button"
              onClick={() => {
                setAverage(shownAverage(entry));
                setReports(String(entry.reports));
                setAsOf(entry.asOf ?? "");
                setEditing(true);
              }}
            >
              Change RSCA
            </button>
            <button type="button" onClick={() => onSave(null)}>
              Remove
            </button>
          </div>
        </>
      )}
    </section>
  );
}

function Stat({ label, value, over }: { label: string; value: string; over?: boolean }) {
  return (
    <div className={`stat${over ? " over" : ""}`}>
      <span className="stat-value">{value}</span>
      <span className="stat-label">{label}</span>
    </div>
  );
}
