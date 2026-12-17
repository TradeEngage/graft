// What a Graft may send, and nothing else. It names nobody: a random id made
// on the Mac, totals by day, the day it began recording extra usage avoided,
// and each account's plan under a one-way hash. Anything else is dropped, and
// so is any day before FIRST_DAY: the team's figures start there.
//
// Extra usage avoided is kept only from version 4 (Graft 3.0.15), as
// `fallback`: the API price of the answers the relay recorded while an account
// was full (from 3.0.17; 3.0.15 and 3.0.16 recorded only answers another
// account gave while the first in Graft's order was full). Versions 2 and 3
// sent estimates that were wrong, and are dropped.

export const FIRST_DAY = '2026-12-01';

// Extra usage avoided counts from here: 3.0.15 and 3.0.16 followed an older
// rule. 3.0.17 to 3.0.19 counted answers relayed while any account was full,
// 3.0.20 on while the accounts' summed limits are past 100%; the two agree
// once an account is full, and a Mac counts by the newer one once it updates.
export const EXTRA_FIRST_DAY = '2026-12-17';

/** A day's extra usage avoided, or null before it was counted. */
export function extraOf(date, day) {
  return date >= EXTRA_FIRST_DAY ? day.fallback ?? null : null;
}

const DAY = /^\d{4}-\d{2}-\d{2}$/;
const INSTALL = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const SEAT = /^[0-9a-f]{16}$|^unknown$/;
const VERSION = /^\d{1,3}\.\d{1,3}\.\d{1,3}$/;
const PLAN = /^[A-Za-z0-9 _.+-]{1,30}$/;

function dollars(value) {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0 && value <= 1e6
    ? Math.round(value * 100) / 100 : null;
}

/** The report with only the fields kept, or null when anything is off. */
export function clean(body) {
  // 2: Graft 3.0.10 and 3.0.11. 3: up to 3.0.14, whose extra is an estimate and dropped.
  if (!body || (body.v !== 2 && body.v !== 3 && body.v !== 4)) return null;
  if (typeof body.install !== 'string' || !INSTALL.test(body.install)) return null;
  if (typeof body.graft !== 'string' || !VERSION.test(body.graft)) return null;
  if (!Array.isArray(body.days) || body.days.length > 62) return null;
  if (!Array.isArray(body.seats) || body.seats.length < 1 || body.seats.length > 20) return null;
  const extraSince = body.v === 4 && body.extraSince != null ? body.extraSince : null;
  if (extraSince !== null && (typeof extraSince !== 'string' || !DAY.test(extraSince))) return null;

  const days = [];
  for (const day of body.days) {
    if (!day || typeof day.date !== 'string' || !DAY.test(day.date)) return null;
    const cost = dollars(day.cost);
    if (cost === null || !Number.isInteger(day.tokens) || day.tokens < 0 || day.tokens > 1e12) return null;
    const fallback = body.v === 4 && day.extra != null ? dollars(day.extra) : null;
    if (body.v === 4 && day.extra != null && (fallback === null || fallback > cost + 0.01)) return null;
    if (day.date < FIRST_DAY) continue;
    days.push({ date: day.date, cost, tokens: day.tokens, fallback });
  }
  const seats = [];
  for (const seat of body.seats) {
    if (!seat || typeof seat.id !== 'string' || !SEAT.test(seat.id)) return null;
    if (seat.role !== 'main' && seat.role !== 'secondary') return null;
    if (seat.plan != null && (typeof seat.plan !== 'string' || !PLAN.test(seat.plan))) return null;
    seats.push({ id: seat.id, role: seat.role, plan: seat.plan ?? null });
  }
  return { install: body.install, graft: body.graft, days, seats, extraSince };
}
