import { purgeMonthsBefore, readAll } from '../lib/store.js';
import { daily, extraSince, FIRST_MONTH, macs, month, monthKey, monthsBack, page, seatPrice } from '../lib/team.js';

// GET /api/team: the team's figures by month, newest first, for every Graft.
// GET /team: the same as a page. Anonymous, so open to anyone.
export async function GET(request) {
  const now = new Date();
  const price = seatPrice();
  await purgeMonthsBefore(FIRST_MONTH);
  const keys = monthsBack(monthKey(now), 12);
  const files = await Promise.all(keys.map((key) => readAll(`months/${key}/`)));
  const months = keys.map((key, i) => month(key, files[i], price, now))
    .filter((m, i) => i === 0 || m.installs > 0);
  const [current] = months;
  const installs = await readAll('installs/');
  // Every day since the start, so each Graft can add up any period itself.
  const figures = { seatPrice: price, seats: current.seats, installs: current.installs, months,
    days: daily(files.flat(), now, 400), extraSince: extraSince(files.flat()), macs: macs(files.flat(), installs),
    updated: now.toISOString() };
  const html = new URL(request.url).searchParams.get('view') === 'page';
  return html
    ? new Response(page(figures), { headers: { 'Content-Type': 'text/html; charset=utf-8' } })
    : Response.json(figures);
}
