import { readAll } from '../lib/store.js';
import { daily, month, monthKey, monthsBack, page, seatPrice } from '../lib/team.js';

// GET /api/team: the team's figures by month, newest first, for every Graft.
// GET /team: the same as a page. Anonymous, so open to anyone.
export async function GET(request) {
  const now = new Date();
  const price = seatPrice();
  const keys = monthsBack(monthKey(now), 12);
  const files = await Promise.all(keys.map((key) => readAll(`months/${key}/`)));
  const months = keys.map((key, i) => month(key, files[i], price, now))
    .filter((m, i) => i === 0 || m.installs > 0);
  const figures = { seatPrice: price, months, days: daily([...files[0], ...files[1]], now), updated: now.toISOString() };
  const html = new URL(request.url).searchParams.get('view') === 'page';
  return html
    ? new Response(page(figures), { headers: { 'Content-Type': 'text/html; charset=utf-8' } })
    : Response.json(figures);
}
