// Form controls for the report editor. Every control takes the validation
// issues for its field and shows them underneath; the wrapper's id lets the
// issue summary scroll to it.

import { useId, useState, type ReactNode } from "react";
import type { ValidationIssue } from "@ynscribe/core";

export const fieldDomId = (key: string) => `field-${key.replace(/[^a-zA-Z0-9_-]/g, "-")}`;

/** Empty input → null, matching the model's "not entered". */
export const orNull = (v: string): string | null => (v.trim() === "" ? null : v);

interface FieldShellProps {
  label: string;
  block?: string | undefined;
  fieldKey?: string | undefined;
  issues?: readonly ValidationIssue[] | undefined;
  hint?: ReactNode;
  wide?: boolean | undefined;
  full?: boolean | undefined;
  children: (id: string, describedBy: string | undefined) => ReactNode;
}

export function FieldShell({ label, block, fieldKey, issues = [], hint, wide, full, children }: FieldShellProps) {
  const id = useId();
  const hasError = issues.some((i) => i.severity === "error");
  const hasWarning = !hasError && issues.length > 0;
  const describedBy = issues.length > 0 || hint ? `${id}-desc` : undefined;
  return (
    <div
      className={`field${wide ? " wide" : ""}${full ? " full" : ""}${hasError ? " has-error" : ""}${hasWarning ? " has-warning" : ""}`}
      id={fieldKey ? fieldDomId(fieldKey) : undefined}
    >
      <label htmlFor={id}>
        {label}
        {block && <span className="block-tag">{block}</span>}
      </label>
      {children(id, describedBy)}
      {(issues.length > 0 || hint) && (
        <div id={`${id}-desc`} className="field-notes">
          {hint && <div className="hint">{hint}</div>}
          {issues.map((i) => (
            <div key={i.id} className={`issue ${i.severity}`}>
              {i.message}
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

interface TextProps {
  label: string;
  block?: string;
  fieldKey?: string;
  issues?: readonly ValidationIssue[] | undefined;
  value: string | null | undefined;
  onChange: (value: string | null) => void;
  hint?: ReactNode;
  wide?: boolean;
  full?: boolean;
  list?: string;
  maxLength?: number;
  upper?: boolean;
  placeholder?: string;
  /** Hide the value on screen (SSNs), without turning it into a password field. */
  sensitive?: boolean;
}

export function TextField({ value, onChange, list, maxLength, upper, placeholder, sensitive, ...shell }: TextProps) {
  const [reveal, setReveal] = useState(false);
  return (
    <FieldShell {...shell}>
      {(id, describedBy) => (
        <div className={sensitive ? "sensitive-wrap" : undefined}>
          <input
            id={id}
            type="text"
            className={sensitive && !reveal ? "masked" : undefined}
            value={value ?? ""}
            list={list}
            maxLength={maxLength}
            placeholder={placeholder}
            autoComplete="off"
            spellCheck={false}
            aria-describedby={describedBy}
            aria-invalid={shell.issues?.some((i) => i.severity === "error") || undefined}
            onChange={(e) => onChange(orNull(upper ? e.target.value.toUpperCase() : e.target.value))}
          />
          {sensitive && (
            <button type="button" className="reveal" onClick={() => setReveal((r) => !r)} aria-pressed={reveal}>
              {reveal ? "Hide" : "Show"}
            </button>
          )}
        </div>
      )}
    </FieldShell>
  );
}

interface TextAreaProps extends Omit<TextProps, "list" | "upper" | "sensitive"> {
  rows?: number;
  showCount?: boolean;
}

export function TextArea({ value, onChange, rows = 4, maxLength, placeholder, showCount, ...shell }: TextAreaProps) {
  const text = value ?? "";
  return (
    <FieldShell
      {...shell}
      full
      hint={
        showCount || shell.hint ? (
          <>
            {shell.hint}
            {showCount && (
              <span className="count">
                {text.length.toLocaleString()} characters, {text === "" ? 0 : text.split("\n").length} lines
              </span>
            )}
          </>
        ) : undefined
      }
    >
      {(id, describedBy) => (
        <textarea
          id={id}
          rows={rows}
          value={text}
          maxLength={maxLength}
          placeholder={placeholder}
          aria-describedby={describedBy}
          onChange={(e) => onChange(orNull(e.target.value))}
        />
      )}
    </FieldShell>
  );
}

interface SelectProps {
  label: string;
  block?: string;
  fieldKey?: string;
  issues?: readonly ValidationIssue[] | undefined;
  value: string | null | undefined;
  onChange: (value: string | null) => void;
  options: readonly (string | { value: string; label: string })[];
  hint?: ReactNode;
  wide?: boolean;
  allowBlank?: boolean;
}

export function SelectField({ value, onChange, options, allowBlank = true, ...shell }: SelectProps) {
  const normalized = options.map((o) => (typeof o === "string" ? { value: o, label: o } : o));
  const current = value ?? "";
  // Keep an imported value that isn't in the list visible instead of silently changing it.
  const extra = current !== "" && !normalized.some((o) => o.value === current);
  return (
    <FieldShell {...shell}>
      {(id, describedBy) => (
        <select id={id} value={current} aria-describedby={describedBy} onChange={(e) => onChange(orNull(e.target.value))}>
          {allowBlank && <option value="">—</option>}
          {extra && <option value={current}>{current} (not in list)</option>}
          {normalized.map((o) => (
            <option key={o.value} value={o.value}>
              {o.label}
            </option>
          ))}
        </select>
      )}
    </FieldShell>
  );
}

interface DateProps {
  label: string;
  block?: string;
  fieldKey?: string;
  issues?: readonly ValidationIssue[] | undefined;
  value: string | null;
  onChange: (value: string | null) => void;
  hint?: ReactNode;
}

export function DateField({ value, onChange, ...shell }: DateProps) {
  return (
    <FieldShell {...shell}>
      {(id, describedBy) => (
        <input id={id} type="date" value={value ?? ""} aria-describedby={describedBy} onChange={(e) => onChange(orNull(e.target.value))} />
      )}
    </FieldShell>
  );
}

interface NumberProps {
  label: string;
  fieldKey?: string;
  value: number | null;
  onChange: (value: number | null) => void;
}

export function NumberField({ label, fieldKey, value, onChange }: NumberProps) {
  return (
    <FieldShell label={label} fieldKey={fieldKey}>
      {(id) => (
        <input
          id={id}
          type="number"
          min={0}
          value={value ?? ""}
          onChange={(e) => onChange(e.target.value === "" ? null : Math.trunc(Number(e.target.value)))}
        />
      )}
    </FieldShell>
  );
}

/** A row of mutually exclusive buttons (radio group), e.g. trait marks or block 16 type. */
export function Segmented<T extends string | number>({
  label,
  value,
  options,
  onChange,
  name,
}: {
  label: string;
  value: T | null;
  options: readonly { value: T; label: string; title?: string }[];
  onChange: (value: T) => void;
  name: string;
}) {
  return (
    <div className="segmented" role="radiogroup" aria-label={label}>
      {options.map((o) => (
        <label key={String(o.value)} className={value === o.value ? "on" : undefined} title={o.title}>
          <input type="radio" name={name} checked={value === o.value} onChange={() => onChange(o.value)} />
          {o.label}
        </label>
      ))}
    </div>
  );
}

export function Checkbox({ label, checked, onChange, block }: { label: string; checked: boolean; onChange: (v: boolean) => void; block?: string }) {
  return (
    <label className="checkbox">
      <input type="checkbox" checked={checked} onChange={(e) => onChange(e.target.checked)} />
      {label}
      {block && <span className="block-tag">{block}</span>}
    </label>
  );
}

export function Section({ title, id, children, note }: { title: string; id?: string; children: ReactNode; note?: ReactNode }) {
  return (
    <section className="form-section" id={id}>
      <h2>{title}</h2>
      {note && <p className="section-note">{note}</p>}
      <div className="grid">{children}</div>
    </section>
  );
}
