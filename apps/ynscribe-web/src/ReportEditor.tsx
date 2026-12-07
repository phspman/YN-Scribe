import { useMemo } from "react";
import {
  AT_TYPES,
  DTE_LOOKUPS,
  EDITABLE_REPORT_TYPES,
  EVAL_TYPES,
  EVAL_TYPE_DISPLAY,
  INDIVIDUAL_RECOMMENDATIONS,
  REPORT_TYPE_INFO,
  TRAIT_ACCDB_COLUMN,
  activeTraits,
  applyEvalType,
  applyReportingSeniorProfile,
  emptyReportingSenior,
  enlistedRanks,
  evalTypeOf,
  formLabels,
  issuesByField,
  officerRanks,
  periodEndHint,
  physicalReadinessPickerValues,
  reportingSeniorLabel,
  sameReportingSenior,
  setTraitScore,
  standardsText,
  traitDisplayName,
  validateEvaluation,
  type AtType,
  type Evaluation,
  type EvalType,
  type IndividualRecommendation,
  type Member,
  type ReportType,
  type ReportingSenior,
  type ReportingSeniorProfile,
  type Trait,
  type ValidationIssue,
} from "@ynscribe/core";
import {
  Checkbox,
  DateField,
  FieldShell,
  NumberField,
  Section,
  Segmented,
  SelectField,
  TextArea,
  TextField,
  fieldDomId,
} from "./fields";
import { CommentsField } from "./CommentsField";

const L = DTE_LOOKUPS;
const OFFICER_RANKS = [...new Set(officerRanks(L).map((r) => r.rankRate))];
const ENLISTED_RATES = [...new Set(enlistedRanks(L).map((r) => r.rankRate))].sort();
const PROMOTION_STATUSES = L.promotionStatuses.map((r) => r.promotionStatusDn);
const PFA_VALUES = physicalReadinessPickerValues(L);
const BILLETS = L.billetSubcategories.map((r) => r.billetSubCatDn);
const STATES = L.states.map((s) => ({ value: s.stateCd, label: `${s.stateCd} — ${s.stateDn}` }));
const TRAIT_MARKS = [
  { value: 0, label: "NOB", title: "Not observed" },
  { value: 1, label: "1.0", title: "Below standards" },
  { value: 2, label: "2.0", title: "Progressing" },
  { value: 3, label: "3.0", title: "Meets standards" },
  { value: 4, label: "4.0", title: "Above standards" },
  { value: 5, label: "5.0", title: "Greatly exceeds standards" },
] as const;

type Update = (fn: (e: Evaluation) => Evaluation) => void;

interface Props {
  evaluation: Evaluation;
  update: Update;
  profiles: readonly ReportingSeniorProfile[];
  onSaveProfile: (senior: ReportingSenior) => void;
}

export function ReportEditor({ evaluation: e, update, profiles, onSaveProfile }: Props) {
  const validation = useMemo(() => validateEvaluation(e), [e]);
  const byField = useMemo(() => issuesByField(validation.issues), [validation]);
  const issues = (key: string) => byField.get(key);
  const labels = formLabels(e.reportType);

  const set = <K extends keyof Evaluation>(key: K, value: Evaluation[K]) => update((x) => ({ ...x, [key]: value }));
  const setMember = <K extends keyof Member>(key: K, value: Member[K]) =>
    update((x) => ({ ...x, member: { ...x.member, [key]: value } }));
  const setRS = <K extends keyof ReportingSenior>(key: K, value: ReportingSenior[K]) =>
    update((x) => ({ ...x, reportingSenior: { ...(x.reportingSenior ?? emptyReportingSenior()), [key]: value } }));

  const rs = e.reportingSenior ?? emptyReportingSenior();
  const hint = periodEndHint(e);
  const rsIsSaved = e.reportingSenior != null && profiles.some((p) => sameReportingSenior(p.senior, rs));

  return (
    <div className="editor">
      <EditorHeader evaluation={e} issues={validation.issues} />

      <Section title="Report">
        <FieldShell label="Form">
          {(id) => (
            <select id={id} className="app-control" value={e.reportType} onChange={(ev) => set("reportType", ev.target.value as ReportType)}>
              {EDITABLE_REPORT_TYPES.map((t) => (
                <option key={t} value={t}>
                  {REPORT_TYPE_INFO[t].displayName} — {REPORT_TYPE_INFO[t].formTitle}
                </option>
              ))}
              {e.reportType === "Unknown" && <option value="Unknown">Unknown</option>}
            </select>
          )}
        </FieldShell>
        <FieldShell label="Type of report" block="16–17" fieldKey="evalType" issues={issues("evalType")} wide>
          {() => (
            <Segmented<EvalType>
              label="Type of report"
              name={`evaltype-${e.id}`}
              value={[e.regularFlag, e.concurrentFlag, e.nobFlag, e.opsCdrFlag].filter(Boolean).length === 1 ? evalTypeOf(e) : null}
              options={EVAL_TYPES.map((t) => ({ value: t, label: EVAL_TYPE_DISPLAY[t] }))}
              onChange={(t) => update((x) => applyEvalType(x, t))}
            />
          )}
        </FieldShell>
        <FieldShell label="Occasion for report" block="10–13" fieldKey="occasion" issues={issues("occasion")} full>
          {() => (
            <div className="checks">
              <Checkbox label="Periodic" checked={e.periodic} onChange={(v) => set("periodic", v)} />
              <Checkbox label="Detachment of Individual" checked={e.detInd} onChange={(v) => set("detInd", v)} />
              <Checkbox label="Promotion/Frocking" checked={e.frocking} onChange={(v) => set("frocking", v)} />
              <Checkbox label="Special" checked={e.special} onChange={(v) => set("special", v)} />
            </div>
          )}
        </FieldShell>
      </Section>

      <Section title="Member (Blocks 1–9)">
        <TextField label="Last name" block="1" fieldKey="member.lastName" issues={issues("member.lastName")} value={e.member.lastName} onChange={(v) => setMember("lastName", v ?? "")} upper />
        <TextField label="First name" block="1" fieldKey="member.firstName" issues={issues("member.firstName")} value={e.member.firstName} onChange={(v) => setMember("firstName", v ?? "")} upper />
        <TextField label="MI" block="1" value={e.member.middleInitial} onChange={(v) => setMember("middleInitial", v)} upper maxLength={3} />
        <TextField label="Suffix" block="1" value={e.member.suffix} onChange={(v) => setMember("suffix", v)} upper maxLength={4} />
        <TextField label={labels.rate} block="2" fieldKey="member.rate" issues={issues("member.rate")} value={e.member.rate} onChange={(v) => setMember("rate", v ?? "")} list={e.reportType === "FitRep" ? "dl-officer" : "dl-enlisted"} upper />
        <TextField label="Designator" block="3" fieldKey="member.designator" issues={issues("member.designator")} value={e.member.designator} onChange={(v) => setMember("designator", v)} maxLength={4} />
        <TextField label="SSN" block="4" fieldKey="member.social" issues={issues("member.social")} value={e.member.social} onChange={(v) => setMember("social", v)} sensitive maxLength={11} />
        <TextField label="DoD ID" value={e.member.dodId} onChange={(v) => setMember("dodId", v ?? "")} sensitive maxLength={10} />
        <SelectField label="Duty status" block="5" value={e.member.atType} onChange={(v) => setMember("atType", v as AtType | null)} options={AT_TYPES} />
        <TextField label="UIC" block="6" fieldKey="member.uic" issues={issues("member.uic")} value={e.member.uic} onChange={(v) => setMember("uic", v)} upper maxLength={5} />
        <TextField label="Ship/Station" block="7" fieldKey="command" issues={issues("command")} value={e.command} onChange={(v) => set("command", v)} upper wide />
        <SelectField label="Promotion status" block="8" fieldKey="promotionStatus" issues={issues("promotionStatus")} value={e.promotionStatus} onChange={(v) => set("promotionStatus", v)} options={PROMOTION_STATUSES} />
        <DateField label="Date reported" block="9" value={e.dateReported} onChange={(v) => set("dateReported", v)} />
        <TextField label="Warfare quals" value={e.member.warfareQuals} onChange={(v) => setMember("warfareQuals", v)} upper />
      </Section>

      <Section title="Period of Report (Blocks 14–15)">
        <DateField label="From" block="14" fieldKey="periodStart" issues={issues("periodStart")} value={e.periodStart} onChange={(v) => set("periodStart", v)} />
        <DateField
          label="To"
          block="15"
          fieldKey="periodEnd"
          issues={issues("periodEnd")}
          value={e.periodEnd}
          onChange={(v) => set("periodEnd", v)}
          hint={hint ? `Periodic reports for this grade end ${hint}.` : undefined}
        />
      </Section>

      <Section title="Physical Readiness & Billet (Blocks 20–21)">
        <SelectField label="Physical readiness" block="20" fieldKey="physicalReadiness" issues={issues("physicalReadiness")} value={e.physicalReadiness} onChange={(v) => set("physicalReadiness", v)} options={PFA_VALUES} />
        <DateField label="PFA date" value={e.physicalReadinessDate} onChange={(v) => set("physicalReadinessDate", v)} />
        <TextField label="Physical readiness (2nd cycle)" value={e.physicalReadiness2} onChange={(v) => set("physicalReadiness2", v)} upper />
        <SelectField label="Billet subcategory" block="21" fieldKey="billetSubcategory" issues={issues("billetSubcategory")} value={e.billetSubcategory} onChange={(v) => set("billetSubcategory", v)} options={BILLETS} />
      </Section>

      <Section
        title="Reporting Senior (Blocks 22–27, 44)"
        note={
          <span className="rs-tools">
            <select
              aria-label="Fill from a saved reporting senior"
              value=""
              onChange={(ev) => {
                const p = profiles.find((x) => x.id === ev.target.value);
                if (p) update((x) => applyReportingSeniorProfile(x, p));
              }}
            >
              <option value="">{profiles.length ? "Fill from saved reporting senior…" : "No saved reporting seniors yet"}</option>
              {profiles.map((p) => (
                <option key={p.id} value={p.id}>
                  {reportingSeniorLabel(p.senior)}
                </option>
              ))}
            </select>
            <button type="button" disabled={e.reportingSenior == null || rsIsSaved} onClick={() => onSaveProfile(rs)}>
              {rsIsSaved ? "Saved as a reporting senior" : "Save as reporting senior"}
            </button>
          </span>
        }
      >
        <TextField label="Last name" block="22" fieldKey="rs.last" issues={issues("rs.last")} value={rs.last} onChange={(v) => setRS("last", v)} upper />
        <TextField label="First initial" block="22" value={rs.first} onChange={(v) => setRS("first", v)} upper maxLength={1} />
        <TextField label="MI" block="22" value={rs.middleInitial} onChange={(v) => setRS("middleInitial", v)} upper maxLength={1} />
        <TextField label="Grade" block="23" fieldKey="rs.rank" issues={issues("rs.rank")} value={rs.rank} onChange={(v) => setRS("rank", v ?? "")} list="dl-officer" upper />
        <TextField label="Designator" block="24" value={rs.desig} onChange={(v) => setRS("desig", v)} maxLength={4} />
        <TextField label="Title" block="25" fieldKey="rs.title" issues={issues("rs.title")} value={rs.title} onChange={(v) => setRS("title", v)} upper />
        <TextField label="UIC" block="26" fieldKey="rs.uic" issues={issues("rs.uic")} value={rs.uic} onChange={(v) => setRS("uic", v)} upper maxLength={5} />
        <TextField label="SSN" block="27" fieldKey="rs.ssn" issues={issues("rs.ssn")} value={rs.ssn} onChange={(v) => setRS("ssn", v)} sensitive maxLength={11} />
        <TextField label="Address line 1" block="44" value={rs.address1} onChange={(v) => setRS("address1", v)} upper wide />
        <TextField label="Address line 2" block="44" value={rs.address2} onChange={(v) => setRS("address2", v)} upper wide />
        <TextField label="City" block="44" value={rs.city} onChange={(v) => setRS("city", v)} upper />
        <SelectField label="State" block="44" fieldKey="rs.state" issues={issues("rs.state")} value={rs.state} onChange={(v) => setRS("state", v)} options={STATES} />
        <TextField label="ZIP" block="44" value={rs.zipCode} onChange={(v) => setRS("zipCode", v)} maxLength={10} />
        <TextField label="Phone" value={rs.phone} onChange={(v) => setRS("phone", v)} />
        <TextField label="DSN" value={rs.dsn} onChange={(v) => setRS("dsn", v)} />
        {rs.address && !rs.address1 && (
          <TextArea label="Address (imported, one field)" block="44" value={rs.address} onChange={(v) => setRS("address", v)} rows={2} />
        )}
      </Section>

      <Section title={labels.duties}>
        <TextArea label="Command employment and command achievements" block="28" fieldKey="commandEmploymentAchievements" issues={issues("commandEmploymentAchievements")} value={e.commandEmploymentAchievements} onChange={(v) => set("commandEmploymentAchievements", v)} rows={3} />
        <TextField label="Primary duty abbreviation" block="29" fieldKey="primaryDutyAbbrev" issues={issues("primaryDutyAbbrev")} value={e.primaryDutyAbbrev} onChange={(v) => set("primaryDutyAbbrev", v)} upper maxLength={14} />
        <TextArea label={labels.collateralDuties} block="29" value={e.primaryCollateralDuties} onChange={(v) => set("primaryCollateralDuties", v)} rows={3} />
        {e.reportType !== "Eval" && (
          <TextArea label="Qualifications" value={e.qualifications} onChange={(v) => set("qualifications", v)} rows={2} />
        )}
      </Section>

      <Section title={labels.counseling} note={labels.counselingHelp}>
        <TextField label="Date counseled" value={e.dateCounseled} onChange={(v) => set("dateCounseled", v)} upper placeholder="e.g. 25MAR19 or NOT REQ" />
        <TextField label="Counselor" value={e.counselor} onChange={(v) => set("counselor", v)} upper />
      </Section>

      <TraitSection evaluation={e} update={update} title={labels.traits} issues={issues} />

      <Section title={labels.career} note={labels.careerHelp}>
        <TextField label={labels.primaryRecommendation} fieldKey="primaryRecommendation" issues={issues("primaryRecommendation")} value={e.primaryRecommendation} onChange={(v) => set("primaryRecommendation", v)} upper maxLength={20} />
        <TextField label={labels.secondaryRecommendation} value={e.secondaryRecommendation} onChange={(v) => set("secondaryRecommendation", v)} upper maxLength={20} />
      </Section>

      <Section title={labels.comments}>
        <CommentsField evaluation={e} label="Comments on performance" issues={issues("comments")} update={update} />
        <TextArea label="Notes to self (not printed)" value={e.userComments} onChange={(v) => set("userComments", v)} rows={2} />
      </Section>

      {labels.qualificationsBlock && (
        <Section title={labels.qualificationsBlock} note="Education, awards, community involvement, etc., during this period.">
          <TextArea label="Qualifications / achievements" value={e.qualifications} onChange={(v) => set("qualifications", v)} rows={4} />
        </Section>
      )}

      <Section title={labels.promotion}>
        <FieldShell label="Individual promotion recommendation" fieldKey="individualRecommendation" issues={issues("individualRecommendation")} full>
          {() => (
            <Segmented<IndividualRecommendation>
              label="Individual promotion recommendation"
              name={`promo-${e.id}`}
              value={e.individualRecommendation}
              options={INDIVIDUAL_RECOMMENDATIONS.map((r) => ({ value: r, label: r }))}
              onChange={(r) => set("individualRecommendation", r)}
            />
          )}
        </FieldShell>
        <FieldShell label="Summary group counts" fieldKey="summary" issues={issues("summary")} full>
          {() => (
            <div className="summary-counts">
              {(
                [
                  ["summarySP", "Sig. Prob."],
                  ["summaryProg", "Progressing"],
                  ["summaryProm", "Promotable"],
                  ["summaryMP", "Must Prom."],
                  ["summaryEP", "Early Prom."],
                ] as const
              ).map(([key, label]) => (
                <label key={key}>
                  <span>{label}</span>
                  <input type="text" inputMode="numeric" value={e[key] ?? ""} onChange={(ev) => set(key, ev.target.value.trim() === "" ? null : ev.target.value)} />
                </label>
              ))}
            </div>
          )}
        </FieldShell>
        <NumberField label="Summary rank" value={e.summaryRank} onChange={(v) => set("summaryRank", v)} />
        <TextField label="RSCA" value={e.rsca} onChange={(v) => set("rsca", v)} maxLength={5} />
      </Section>

      <Section title="Signatures & Member Statement">
        <TextField label="Rater" value={e.rater} onChange={(v) => set("rater", v)} upper />
        <DateField label="Rater date" value={e.raterDate} onChange={(v) => set("raterDate", v)} />
        <TextField label="Senior rater" value={e.seniorRater} onChange={(v) => set("seniorRater", v)} upper />
        <DateField label="Senior rater date" value={e.seniorRaterDate} onChange={(v) => set("seniorRaterDate", v)} />
        <FieldShell label="Retention" full>
          {() => (
            <YesNo name={`ret-${e.id}`} yes={e.retentionYes} no={e.retentionNo} onChange={(yes, no) => update((x) => ({ ...x, retentionYes: yes, retentionNo: no }))} />
          )}
        </FieldShell>
        <FieldShell label="Member intends to submit a statement" full>
          {() => (
            <YesNo name={`stmt-${e.id}`} yes={e.statementYes} no={e.statementNo} onChange={(yes, no) => update((x) => ({ ...x, statementYes: yes, statementNo: no }))} />
          )}
        </FieldShell>
      </Section>

      <Section title="Regular Reporting Senior (Higher)">
        <TextField label="Last name" value={e.rrsLastName} onChange={(v) => set("rrsLastName", v)} upper />
        <TextField label="First initial" value={e.rrsFirstInitial} onChange={(v) => set("rrsFirstInitial", v)} upper maxLength={1} />
        <TextField label="MI" value={e.rrsMiddleInitial} onChange={(v) => set("rrsMiddleInitial", v)} upper maxLength={1} />
        <TextField label="Grade" value={e.rrsGrade} onChange={(v) => set("rrsGrade", v)} list="dl-officer" upper />
        <TextField label="Command" value={e.rrsCommand} onChange={(v) => set("rrsCommand", v)} upper wide />
        <TextField label="UIC" value={e.rrsUIC} onChange={(v) => set("rrsUIC", v)} upper maxLength={5} />
      </Section>

      {e.sourceDatabase && (
        <Section title="Imported From">
          <p className="meta">
            {e.sourceDatabase}
            {e.reportID != null && <> · ReportID {e.reportID}</>}
            {e.parentFolderID != null && <> · Folder {e.parentFolderID}</>}
          </p>
        </Section>
      )}

      <datalist id="dl-officer">
        {OFFICER_RANKS.map((r) => (
          <option key={r} value={r} />
        ))}
      </datalist>
      <datalist id="dl-enlisted">
        {ENLISTED_RATES.map((r) => (
          <option key={r} value={r} />
        ))}
      </datalist>
    </div>
  );
}

function YesNo({ name, yes, no, onChange }: { name: string; yes: boolean; no: boolean; onChange: (yes: boolean, no: boolean) => void }) {
  return (
    <Segmented<"yes" | "no">
      label={name}
      name={name}
      value={yes ? "yes" : no ? "no" : null}
      options={[
        { value: "yes", label: "Yes" },
        { value: "no", label: "No" },
      ]}
      onChange={(v) => onChange(v === "yes", v === "no")}
    />
  );
}

function TraitSection({
  evaluation: e,
  update,
  title,
  issues,
}: {
  evaluation: Evaluation;
  update: Update;
  title: string;
  issues: (key: string) => ValidationIssue[] | undefined;
}) {
  const sectionIssues = issues("traits");
  return (
    <section className="form-section" id={fieldDomId("traits")}>
      <h2>{title}</h2>
      {sectionIssues?.map((i) => (
        <div key={i.id} className={`issue ${i.severity} section-issue`}>
          {i.message}
        </div>
      ))}
      <div className="traits">
        {activeTraits(e).map((trait, index) => (
          <TraitRow key={trait} evaluation={e} trait={trait} block={33 + index} update={update} issues={issues(`traits.${trait}`)} />
        ))}
      </div>
    </section>
  );
}

function TraitRow({
  evaluation: e,
  trait,
  block,
  update,
  issues = [],
}: {
  evaluation: Evaluation;
  trait: Trait;
  block: number;
  update: Update;
  issues?: ValidationIssue[] | undefined;
}) {
  const score = e.traitScores[trait] ?? null;
  const standards = score != null ? standardsText(L, trait, score, e.reportType) : null;
  const hasError = issues.some((i) => i.severity === "error");
  return (
    <div className={`trait${hasError ? " has-error" : issues.length ? " has-warning" : ""}`} id={fieldDomId(`traits.${trait}`)}>
      <div className="trait-head">
        <div>
          <div className="trait-name">
            {traitDisplayName(trait, e.reportType)}
            <span className="block-tag">{block}</span>
          </div>
          <div className="trait-col">{TRAIT_ACCDB_COLUMN[trait]}</div>
        </div>
        <div className="trait-controls">
          <Segmented<number>
            label={traitDisplayName(trait, e.reportType)}
            name={`trait-${e.id}-${trait}`}
            value={score}
            options={TRAIT_MARKS}
            onChange={(v) => update((x) => setTraitScore(x, trait, v))}
          />
          <button type="button" className="link clear" disabled={score == null} onClick={() => update((x) => setTraitScore(x, trait, null))} title="Leave this trait unmarked">
            Clear
          </button>
        </div>
      </div>
      {standards && <p className="standards">{standards}</p>}
      {issues.map((i) => (
        <div key={i.id} className={`issue ${i.severity}`}>
          {i.message}
        </div>
      ))}
    </div>
  );
}

function EditorHeader({ evaluation: e, issues }: { evaluation: Evaluation; issues: ValidationIssue[] }) {
  const errors = issues.filter((i) => i.severity === "error");
  const warnings = issues.filter((i) => i.severity === "warning");
  const name = [e.member.lastName, e.member.firstName].filter(Boolean).join(", ") || "New report";
  const jump = (issue: ValidationIssue) => {
    const key = issuesByField([issue]).keys().next().value;
    const el = key ? document.getElementById(fieldDomId(key)) : null;
    if (!el) return;
    el.scrollIntoView({ behavior: "smooth", block: "center" });
    el.querySelector<HTMLElement>("input, select, textarea")?.focus({ preventScroll: true });
  };
  return (
    <div className="editor-header">
      <div className="editor-title">
        <h1>{name}</h1>
        <span className="subtitle">
          {REPORT_TYPE_INFO[e.reportType].displayName} · {REPORT_TYPE_INFO[e.reportType].formEdition}
        </span>
      </div>
      <details className="issue-summary" open={errors.length > 0 && errors.length <= 6}>
        <summary>
          {issues.length === 0 ? (
            <span className="badge ok">No problems found</span>
          ) : (
            <>
              {errors.length > 0 && <span className="badge error">{errors.length} error{errors.length === 1 ? "" : "s"}</span>}
              {warnings.length > 0 && <span className="badge warning">{warnings.length} warning{warnings.length === 1 ? "" : "s"}</span>}
            </>
          )}
        </summary>
        {issues.length > 0 && (
          <ul>
            {[...errors, ...warnings].map((i) => (
              <li key={i.id}>
                <button type="button" className={`issue-link ${i.severity}`} onClick={() => jump(i)}>
                  <span className="issue-field">{i.field}</span> {i.message}
                </button>
              </li>
            ))}
          </ul>
        )}
        <p className="disclaimer">
          Checks follow the NAVFIT98A lookup lists and BUPERSINST 1610.10. They help catch mistakes but are not an official PES certification.
        </p>
      </details>
    </div>
  );
}
