// What a Graft may send once a day, and nothing else. It names nobody: a
// random id made on the Mac, totals by day and by week, what one seat covers,
// and each account's plan under a one-way hash. Anything else is dropped.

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
  if (!body || body.v !== 2) return null;
  if (typeof body.install !== 'string' || !INSTALL.test(body.install)) return null;
  if (typeof body.graft !== 'string' || !VERSION.test(body.graft)) return null;
  if (!Array.isArray(body.days) || body.days.length > 14) return null;
  if (!Array.isArray(body.weeks) || body.weeks.length > 8) return null;
  if (!Array.isArray(body.seats) || body.seats.length < 1 || body.seats.length > 20) return null;
  const capacity = body.capacity === null || body.capacity === undefined ? null : dollars(body.capacity);
  if (body.capacity !== null && body.capacity !== undefined && capacity === null) return null;

  const days = [];
  for (const day of body.days) {
    if (!day || typeof day.date !== 'string' || !DAY.test(day.date)) return null;
    const cost = dollars(day.cost);
    if (cost === null || !Number.isInteger(day.tokens) || day.tokens < 0 || day.tokens > 1e12) return null;
    days.push({ date: day.date, cost, tokens: day.tokens });
  }
  const weeks = [];
  for (const week of body.weeks) {
    if (!week || typeof week.end !== 'string' || !DAY.test(week.end)) return null;
    const value = dollars(week.value);
    const extra = week.extra === null || week.extra === undefined ? null : dollars(week.extra);
    if (value === null || (week.extra != null && extra === null) || (extra !== null && extra > value + 0.01)) return null;
    weeks.push({ end: week.end, value, extra });
  }
  const seats = [];
  for (const seat of body.seats) {
    if (!seat || typeof seat.id !== 'string' || !SEAT.test(seat.id)) return null;
    if (seat.role !== 'main' && seat.role !== 'secondary') return null;
    if (seat.plan != null && (typeof seat.plan !== 'string' || !PLAN.test(seat.plan))) return null;
    seats.push({ id: seat.id, role: seat.role, plan: seat.plan ?? null });
  }
  return { install: body.install, graft: body.graft, days, weeks, seats, capacity };
}
