import { useState } from "react";
import {
  DTE_LOOKUPS,
  formatNavyDate,
  newReportingSeniorProfile,
  reportingSeniorLabel,
  sameReportingSenior,
  type Evaluation,
  type ReportingSenior,
  type ReportingSeniorProfile,
} from "@ynscribe/core";
import { Checkbox, Section, SelectField, TextArea, TextField } from "./fields";

const STATES = DTE_LOOKUPS.states.map((s) => ({ value: s.stateCd, label: `${s.stateCd} — ${s.stateDn}` }));

interface Props {
  profiles: readonly ReportingSeniorProfile[];
  evaluations: readonly Evaluation[];
  onChange: (profiles: ReportingSeniorProfile[]) => void;
}

/** Saved reporting seniors (blocks 22–27, 44) that reports can be filled from. */
export function ReportingSeniors({ profiles, evaluations, onChange }: Props) {
  const [selectedId, setSelectedId] = useState<string | null>(profiles[0]?.id ?? null);
  const selected = profiles.find((p) => p.id === selectedId) ?? null;

  const usedOn = (senior: ReportingSenior) =>
    evaluations.filter((e) => e.reportingSenior && sameReportingSenior(e.reportingSenior, senior)).length;

  const update = (id: string, senior: ReportingSenior) => onChange(profiles.map((p) => (p.id === id ? { ...p, senior } : p)));
  const removeRsca = (id: string, paygrade: string) =>
    onChange(profiles.map((p) => (p.id === id ? { ...p, rsca: p.rsca.filter((r) => r.paygrade !== paygrade) } : p)));
  const setAcrossUICs = (id: string, groupEnlistedAcrossUICs: boolean) =>
    onChange(profiles.map((p) => (p.id === id ? { ...p, groupEnlistedAcrossUICs } : p)));

  const add = () => {
    const p = newReportingSeniorProfile();
    onChange([...profiles, p]);
    setSelectedId(p.id);
  };

  const remove = () => {
    if (!selected) return;
    const rscas = selected.rsca.length ? ` Their saved RSCA${selected.rsca.length === 1 ? "" : "s"} (${selected.rsca.map((r) => r.paygrade).join(", ")}) will be removed too.` : "";
    if (!window.confirm(`Remove ${reportingSeniorLabel(selected.senior)} from saved reporting seniors? Reports that already use them are not changed.${rscas}`)) return;
    const rest = profiles.filter((p) => p.id !== selected.id);
    onChange(rest);
    setSelectedId(rest[0]?.id ?? null);
  };

  return (
    <div className="split">
      <aside className="sidebar" aria-label="Reporting seniors">
        <div className="sidebar-tools">
          <div className="sidebar-buttons">
            <button type="button" className="primary" onClick={add}>
              Add reporting senior
            </button>
            <button type="button" className="danger" onClick={remove} disabled={!selected}>
              Remove
            </button>
          </div>
        </div>
        <ul className="report-list" role="listbox" aria-label="Reporting seniors">
          {profiles.map((p) => (
            <li
              key={p.id}
              role="option"
              aria-selected={p.id === selectedId}
              className={p.id === selectedId ? "selected" : undefined}
              tabIndex={0}
              onClick={() => setSelectedId(p.id)}
              onKeyDown={(ev) => {
                if (ev.key === "Enter" || ev.key === " ") {
                  ev.preventDefault();
                  setSelectedId(p.id);
                }
              }}
            >
              <div className="row-main">
                <span className="row-name">{reportingSeniorLabel(p.senior)}</span>
              </div>
              <div className="row-sub">
                {[p.senior.uic, `used on ${usedOn(p.senior)} report(s)`].filter(Boolean).join(" · ")}
              </div>
            </li>
          ))}
          {profiles.length === 0 && (
            <li className="empty-row">None saved yet. Importing a NAVFIT98A database adds the reporting seniors it uses.</li>
          )}
        </ul>
      </aside>
      <div className="editor-pane">
        {selected ? (
          <div className="editor">
            <div className="editor-header">
              <div className="editor-title">
                <h1>{reportingSeniorLabel(selected.senior)}</h1>
                <span className="subtitle">Saved reporting senior. Fill a report from it in the report's Reporting Senior section.</span>
              </div>
            </div>
            <SeniorForm senior={selected.senior} onChange={(s) => update(selected.id, s)} />
            <Section
              title="Summary Groups"
              note="Enlisted reports are grouped by UIC (block 6). A reporting senior with more than one UIC may group all their enlisted reports together instead (BUPERSINST 1610.10H, table 1-4). Officer reports are never grouped by UIC."
            >
              <Checkbox
                label="Group my enlisted reports together across UICs"
                checked={selected.groupEnlistedAcrossUICs}
                onChange={(v) => setAcrossUICs(selected.id, v)}
              />
            </Section>
            <Section
              title="Cumulative averages (RSCA)"
              note="Entered from BUPERS Online in Summary Groups, one per paygrade, to plan each summary group against."
            >
              {selected.rsca.length === 0 ? (
                <p className="section-note rsca-none">None saved yet. Add one from a summary group of this reporting senior.</p>
              ) : (
                <table className="group-table rsca-list">
                  <thead>
                    <tr>
                      <th scope="col">Paygrade</th>
                      <th scope="col" className="num">RSCA</th>
                      <th scope="col" className="num">Reports</th>
                      <th scope="col">As of</th>
                      <th scope="col"><span className="visually-hidden">Remove</span></th>
                    </tr>
                  </thead>
                  <tbody>
                    {selected.rsca.map((r) => (
                      <tr key={r.paygrade}>
                        <td>{r.paygrade}</td>
                        <td className="num">{r.reports > 0 ? r.average.toFixed(2) : "—"}</td>
                        <td className="num">{r.reports}</td>
                        <td>{r.asOf ? formatNavyDate(r.asOf) : "—"}</td>
                        <td className="open">
                          <button type="button" onClick={() => removeRsca(selected.id, r.paygrade)}>
                            Remove
                          </button>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
            </Section>
          </div>
        ) : (
          <section className="empty">
            <h1>No reporting senior selected</h1>
            <p>Save the reporting seniors you use often, then fill blocks 22–27 and 44 of a report in one step.</p>
          </section>
        )}
      </div>
    </div>
  );
}

function SeniorForm({ senior: s, onChange }: { senior: ReportingSenior; onChange: (s: ReportingSenior) => void }) {
  const set = <K extends keyof ReportingSenior>(key: K, value: ReportingSenior[K]) => onChange({ ...s, [key]: value });
  return (
    <>
      <Section title="Reporting Senior (Blocks 22–27)">
        <TextField label="Last name" block="22" value={s.last} onChange={(v) => set("last", v)} upper />
        <TextField label="First initial" block="22" value={s.first} onChange={(v) => set("first", v)} upper maxLength={1} />
        <TextField label="MI" block="22" value={s.middleInitial} onChange={(v) => set("middleInitial", v)} upper maxLength={1} />
        <TextField label="Grade" block="23" value={s.rank} onChange={(v) => set("rank", v ?? "")} upper />
        <TextField label="Designator" block="24" value={s.desig} onChange={(v) => set("desig", v)} maxLength={4} />
        <TextField label="Title" block="25" value={s.title} onChange={(v) => set("title", v)} upper />
        <TextField label="UIC" block="26" value={s.uic} onChange={(v) => set("uic", v)} upper maxLength={5} />
        <TextField label="SSN" block="27" value={s.ssn} onChange={(v) => set("ssn", v)} sensitive maxLength={11} />
      </Section>
      <Section title="Address (Block 44)">
        <TextField label="Address line 1" value={s.address1} onChange={(v) => set("address1", v)} upper wide />
        <TextField label="Address line 2" value={s.address2} onChange={(v) => set("address2", v)} upper wide />
        <TextField label="City" value={s.city} onChange={(v) => set("city", v)} upper />
        <SelectField label="State" value={s.state} onChange={(v) => set("state", v)} options={STATES} />
        <TextField label="ZIP" value={s.zipCode} onChange={(v) => set("zipCode", v)} maxLength={10} />
        <TextField label="Phone" value={s.phone} onChange={(v) => set("phone", v)} />
        <TextField label="DSN" value={s.dsn} onChange={(v) => set("dsn", v)} />
        {s.address && !s.address1 && <TextArea label="Address (imported, one field)" value={s.address} onChange={(v) => set("address", v)} rows={2} />}
      </Section>
    </>
  );
}

