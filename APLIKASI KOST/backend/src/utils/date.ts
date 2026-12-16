/**
 * Date helpers adhering to Asia/Jakarta operational rules (PRD 11.3, 11.4, TC-29).
 */

export function parseIsoDate(dateStr: string): { year: number; month: number; day: number } {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(dateStr);
  if (!match) {
    throw new Error(`Invalid YYYY-MM-DD date: ${dateStr}`);
  }
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const probe = new Date(Date.UTC(year, month - 1, day));
  if (
    probe.getUTCFullYear() !== year ||
    probe.getUTCMonth() + 1 !== month ||
    probe.getUTCDate() !== day
  ) {
    throw new Error(`Invalid calendar date: ${dateStr}`);
  }
  return { year, month, day };
}

export function daysInMonth(year: number, month1To12: number): number {
  return new Date(Date.UTC(year, month1To12, 0)).getUTCDate();
}

export function formatYmd(year: number, month1To12: number, day: number): string {
  return `${String(year).padStart(4, '0')}-${String(month1To12).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
}

/**
 * Adds months with end-of-month clamping (e.g., Jan 31 + 1 month -> Feb 28/29).
 */
export function addMonthsClamped(dateStr: string, monthsToAdd: number): string {
  const { year, month, day } = parseIsoDate(dateStr);
  const zeroBasedMonth = year * 12 + (month - 1) + monthsToAdd;
  const targetYear = Math.floor(zeroBasedMonth / 12);
  const targetMonth = (zeroBasedMonth % 12) + 1;
  const maxDay = daysInMonth(targetYear, targetMonth);
  const clampedDay = Math.min(day, maxDay);
  return formatYmd(targetYear, targetMonth, clampedDay);
}

/**
 * Computes billing period start/end and due_date for billing_month >= 2 (PRD 11.4).
 * If dueDay exceeds days in the billing month (e.g. 31 in Feb), uses last day of that month.
 */
export function computeMonthlyInvoiceDates(
  checkinDateStr: string,
  billingMonth: number,
  dueDay: number
): { periodStart: string; periodEnd: string; dueDate: string } {
  const periodStart = addMonthsClamped(checkinDateStr, billingMonth - 1);
  const nextPeriodStart = addMonthsClamped(checkinDateStr, billingMonth);
  const nextParsed = parseIsoDate(nextPeriodStart);
  const endDateObj = new Date(
    Date.UTC(nextParsed.year, nextParsed.month - 1, nextParsed.day - 1)
  );
  const periodEnd = formatYmd(
    endDateObj.getUTCFullYear(),
    endDateObj.getUTCMonth() + 1,
    endDateObj.getUTCDate()
  );

  const startParsed = parseIsoDate(periodStart);
  const clampedDueDay = Math.min(dueDay, daysInMonth(startParsed.year, startParsed.month));
  const dueDate = formatYmd(startParsed.year, startParsed.month, clampedDueDay);

  return { periodStart, periodEnd, dueDate };
}

export function todayJakartaYmd(now: Date = new Date()): string {
  const formatter = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Jakarta',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  });
  return formatter.format(now);
}
