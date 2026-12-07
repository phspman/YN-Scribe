// Calendar-date helpers. Report dates are plain `YYYY-MM-DD` strings so they
// never drift across time zones (the first Swift app stored full timestamps, which can
// shift a day depending on the machine's zone).

import type { ISODate } from "./model";

const ISO_DATE = /^(\d{4})-(\d{2})-(\d{2})$/;
const MONTHS = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"] as const;

export interface DateParts {
  year: number;
  month: number; // 1–12
  day: number;
}

export function parseISODate(value: ISODate): DateParts | null {
  const m = ISO_DATE.exec(value);
  if (!m) return null;
  const parts = { year: Number(m[1]), month: Number(m[2]), day: Number(m[3]) };
  if (parts.month < 1 || parts.month > 12 || parts.day < 1 || parts.day > daysInMonth(parts.year, parts.month)) return null;
  return parts;
}

export function formatISODate(p: DateParts): ISODate {
  return `${String(p.year).padStart(4, "0")}-${String(p.month).padStart(2, "0")}-${String(p.day).padStart(2, "0")}`;
}

export function daysInMonth(year: number, month: number): number {
  return new Date(Date.UTC(year, month, 0)).getUTCDate();
}

function toUTC(p: DateParts): number {
  return Date.UTC(p.year, p.month - 1, p.day);
}

/** Whole days from `a` to `b` (negative if `b` is earlier). */
export function daysBetween(a: DateParts, b: DateParts): number {
  return Math.round((toUTC(b) - toUTC(a)) / 86_400_000);
}

export function compareDates(a: DateParts, b: DateParts): number {
  return toUTC(a) - toUTC(b);
}

/**
 * Whole months plus leftover days from `start` to `end`, matching Foundation's
 * `Calendar.dateComponents([.month, .day], from:to:)` for forward spans.
 */
export function monthDaySpan(start: DateParts, end: DateParts): { months: number; days: number } {
  let months = (end.year - start.year) * 12 + (end.month - start.month);
  if (end.day < start.day) months -= 1;
  const anchor = addMonths(start, months);
  return { months, days: daysBetween(anchor, end) };
}

/** Adds months, clamping the day to the end of the target month (Jan 31 + 1 month = Feb 28/29). */
export function addMonths(p: DateParts, months: number): DateParts {
  const index = p.year * 12 + (p.month - 1) + months;
  const year = Math.floor(index / 12);
  const month = (index % 12) + 1;
  return { year, month, day: Math.min(p.day, daysInMonth(year, month)) };
}

/** `30SEP` style. */
export function formatDayMonth(p: DateParts): string {
  return `${String(p.day).padStart(2, "0")}${MONTHS[p.month - 1]}`;
}

/** `SEP30` style, as used by DTE PerDates. */
export function formatMonthDay(p: DateParts): string {
  return `${MONTHS[p.month - 1]}${String(p.day).padStart(2, "0")}`;
}

/** NAVFIT98A print style, `24OCT01` (YYMMMDD). */
export function formatNavyDate(value: ISODate | null): string {
  if (!value) return "";
  const p = parseISODate(value);
  if (!p) return "";
  return `${String(p.year % 100).padStart(2, "0")}${MONTHS[p.month - 1]}${String(p.day).padStart(2, "0")}`;
}

/**
 * Reads the date part of an AccDB/JSON date value. Accepts `YYYY-MM-DD`,
 * `YYYY-MM-DD HH:mm:ss`, ISO 8601 with or without zone, and JS Date objects
 * (as produced by an in-browser .accdb reader). Time of day is dropped.
 */
export function coerceISODate(value: unknown): ISODate | null {
  if (value == null) return null;
  if (value instanceof Date) {
    if (Number.isNaN(value.getTime())) return null;
    // Access stores local wall-clock dates; readers hand them back as UTC instants.
    return formatISODate({ year: value.getUTCFullYear(), month: value.getUTCMonth() + 1, day: value.getUTCDate() });
  }
  const raw = String(value).trim();
  if (raw.length < 10) return null;
  const prefix = raw.slice(0, 10);
  return parseISODate(prefix) ? prefix : null;
}
