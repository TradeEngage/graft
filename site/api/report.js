import { clean } from '../lib/report.js';
import { read, write } from '../lib/store.js';

// POST /api/report: one Graft's daily totals, stored per install and month.
export async function POST(request) {
  const text = await request.text();
  if (text.length > 16 * 1024) return new Response('Too large', { status: 413 });
  let body;
  try { body = JSON.parse(text); } catch { return new Response('Not JSON', { status: 400 }); }
  const report = clean(body);
  if (!report) return new Response('Not a report', { status: 400 });

  const at = new Date().toISOString();
  await write(`installs/${report.install}.json`,
    { install: report.install, graft: report.graft, seats: report.seats, capacity: report.capacity, at });

  const byMonth = new Map();
  const month = (key) => {
    if (!byMonth.has(key)) byMonth.set(key, []);
    return byMonth.get(key);
  };
  for (const day of report.days) month(day.date.slice(0, 7)).push(day);
  month(at.slice(0, 7));
  for (const [key, days] of byMonth) {
    const pathname = `months/${key}/${report.install}.json`;
    const kept = (await read(pathname)) ?? { install: report.install, days: {}, seats: [] };
    delete kept.weeks;
    for (const day of days) {
      // An older Graft sends no extra; keep what a newer one said for that day.
      const extra = day.extra ?? kept.days[day.date]?.extra ?? null;
      kept.days[day.date] = { cost: day.cost, tokens: day.tokens, extra };
    }
    if (key === at.slice(0, 7)) kept.seats = [...new Set([...(kept.seats ?? []), ...report.seats.map((s) => s.id)])];
    await write(pathname, kept);
  }
  return new Response(null, { status: 204 });
}
