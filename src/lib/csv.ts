/**
 * Safe CSV cell encoding.
 * Text typed by sellers or customers (shop names, product titles, payment
 * references) must never become a live spreadsheet formula when a report is
 * opened, so any text starting with = + - @ (or a tab / carriage return) is
 * prefixed with an apostrophe. Real numbers are left untouched.
 */
const FORMULA_START = /^[=+\-@\t\r]/;
const PLAIN_NUMBER = /^-?\d+(\.\d+)?$/;

export function csvCell(value: unknown): string {
  if (value === null || value === undefined) return "";
  if (typeof value === "number") return Number.isFinite(value) ? String(value) : "";
  let s = String(value);
  if (FORMULA_START.test(s.trimStart()) && !PLAIN_NUMBER.test(s.trim())) s = `'${s}`;
  return /[",\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

export function csvRow(values: unknown[]): string {
  return values.map(csvCell).join(",");
}
