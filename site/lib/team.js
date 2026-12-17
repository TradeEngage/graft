// The team's figures from what the installs sent. Pure: no storage here, so
// it can be checked on sample data.

import { extraOf, FIRST_DAY } from './report.js';

export const FIRST_MONTH = FIRST_DAY.slice(0, 7);

export const seatPrice = () => Number(process.env.GRAFT_SEAT_PRICE) || 125;

export function monthKey(date) { return date.toISOString().slice(0, 7); }

export function monthsBack(key, count) {
  let [year, number] = key.split('-').map(Number);
  const keys = [];
  for (let i = 0; i < count; i++) {
    if (`${year}-${String(number).padStart(2, '0')}` < FIRST_MONTH) break;
    keys.push(`${year}-${String(number).padStart(2, '0')}`);
    number -= 1;
    if (number === 0) { number = 12; year -= 1; }
  }
  return keys;
}

/** How much of a month the seats are paid for: all of a past one, so far of this one. */
export function paidShare(key, now) {
  if (key !== monthKey(now)) return 1;
  const [year, number] = key.split('-').map(Number);
  const days = new Date(Date.UTC(year, number, 0)).getUTCDate();
  const start = Date.UTC(year, number - 1, 1);
  return Math.min(1, (now.getTime() - start) / (days * 86_400_000));
}

/** The last `count` days, oldest first: the team's usage and tokens each day. */
export function daily(files, now, count = 30) {
  const totals = new Map();
  for (const file of files) {
    for (const [date, day] of Object.entries(file.days ?? {})) {
      if (date < FIRST_DAY) continue;
      const total = totals.get(date) ?? { value: 0, tokens: 0, extra: 0, installs: 0 };
      total.value += day.cost; total.tokens += day.tokens; total.extra += extraOf(date, day) ?? 0; total.installs += 1;
      totals.set(date, total);
    }
  }
  const days = [];
  for (let back = count - 1; back >= 0; back--) {
    const date = new Date(now.getTime() - back * 86_400_000).toISOString().slice(0, 10);
    if (date < FIRST_DAY) continue;
    const total = totals.get(date) ?? { value: 0, tokens: 0, extra: 0, installs: 0 };
    days.push({ date, value: Math.round(total.value * 100) / 100, tokens: total.tokens,
      extra: Math.round(total.extra * 100) / 100, installs: total.installs });
  }
  return days;
}

/** The first day any Mac recorded extra usage avoided, or null. */
export function extraSince(files) {
  let first = null;
  for (const file of files) {
    for (const [date, day] of Object.entries(file.days ?? {})) {
      if (extraOf(date, day) != null && (!first || date < first)) first = date;
    }
  }
  return first;
}

/** One line per Mac, by the first characters of its random id: no names, to
 *  see whether one Graft is under-reading. */
export function macs(files, installs) {
  const byId = new Map();
  for (const file of files) {
    const id = file.install?.slice(0, 6) ?? '?';
    const mac = byId.get(id) ?? { id, value: 0, extra: 0, days: 0, first: null, last: null, withExtra: 0 };
    for (const [date, day] of Object.entries(file.days ?? {})) {
      if (date < FIRST_DAY) continue;
      mac.value += day.cost; mac.extra += extraOf(date, day) ?? 0; mac.days += 1;
      if (extraOf(date, day) != null) mac.withExtra += 1;
      if (!mac.first || date < mac.first) mac.first = date;
      if (!mac.last || date > mac.last) mac.last = date;
    }
    byId.set(id, mac);
  }
  for (const install of installs) {
    const mac = byId.get(install.install?.slice(0, 6));
    if (mac) { mac.graft = install.graft; mac.reported = install.at; mac.extraSince = install.extraSince; mac.seats = install.seats?.length; }
  }
  return [...byId.values()].map((m) => ({ ...m, value: Math.round(m.value), extra: Math.round(m.extra) }))
    .sort((a, b) => b.value - a.value);
}

/** One month's totals from every install's file for it. */
export function month(key, files, price, now) {
  let value = 0, tokens = 0, extra = 0;
  const seats = new Set();
  const counted = new Set();
  for (const file of files) {
    for (const [date, day] of Object.entries(file.days ?? {})) {
      if (date < FIRST_DAY) continue;
      value += day.cost; tokens += day.tokens;
      const avoided = extraOf(date, day);
      if (avoided != null) { extra += avoided; counted.add(date); }
    }
    for (const seat of file.seats ?? []) if (seat !== 'unknown') seats.add(seat);
  }
  const round = (n) => Math.round(n * 100) / 100;
  // Net savings sets extra usage avoided against the seats over the days it covers.
  const [year, number] = key.split('-').map(Number);
  const length = new Date(Date.UTC(year, number, 0)).getUTCDate();
  const net = counted.size ? round(extra - seats.size * price * counted.size / length) : null;
  return { month: key, value: round(value), tokens, extra: round(extra), net,
    paid: round(seats.size * price * paidShare(key, now)), seats: seats.size, installs: files.length };
}

const escape = (text) => String(text).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const money = (n) => (n < 0 ? '−$' : '$') + Math.abs(Math.round(n)).toLocaleString('en-US');
const label = (key) => new Date(key + '-15T12:00:00Z').toLocaleString('en-US', { month: 'long', year: 'numeric', timeZone: 'UTC' });

const short = (n) => n >= 1e9 ? (n / 1e9).toFixed(1) + 'B' : n >= 1e6 ? Math.round(n / 1e6) + 'M' : String(n);

function bars(days) {
  if (!days.length) return '';
  const top = Math.max(1, ...days.map((d) => d.tokens));
  const cells = days.map((d) => `<div class="bar" style="height:${(100 * d.tokens / top).toFixed(1)}%" title="${escape(d.date)}: ${short(d.tokens)} tokens, ${money(d.value)}"></div>`).join('');
  return `<div class="bars">${cells}</div><div class="axis"><span>${escape(days[0].date)}</span><span>Tokens a day, highest ${short(top)}</span><span>${escape(days[days.length - 1].date)}</span></div>`;
}

export function page(figures) {
  const [current] = figures.months;
  const tile = (title, value, strong) => `<div class="tile${strong ? ' strong' : ''}"><span>${title}</span><b>${value}</b></div>`;
  const rows = figures.months.map((m) => `<tr><td>${escape(label(m.month))}</td><td class="n">${money(m.value)}</td><td class="n">${money(m.paid)}</td><td class="n">${money(m.extra)}</td><td class="n">${m.net == null ? '–' : money(m.net)}</td><td class="n muted">${m.seats}</td><td class="n muted">${m.installs}</td></tr>`).join('');
  return `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Graft team usage</title><meta name="robots" content="noindex">
<style>
body{font:15px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;margin:0;padding:32px;color:#1d1d1f;background:#fbfbfd}
h1{font-size:22px;margin:0 0 4px}.sub{color:#6e6e73;margin:0 0 24px}
.tiles{display:flex;gap:12px;flex-wrap:wrap;margin-bottom:28px}.tile{background:#fff;border:1px solid #e5e5ea;border-radius:12px;padding:14px 18px;min-width:170px}
.tile b{display:block;font-size:26px;font-weight:500}.tile.strong b{font-weight:700}.tile span{color:#6e6e73;font-size:13px}
table{border-collapse:collapse;width:100%;max-width:900px;background:#fff;border:1px solid #e5e5ea;border-radius:12px;overflow:hidden}
th,td{padding:10px 12px;border-bottom:1px solid #f0f0f3;text-align:left}th{font-size:12px;color:#6e6e73;font-weight:600;background:#f7f7f9}
.n{text-align:right;font-variant-numeric:tabular-nums}.strong{font-weight:600}.muted{color:#6e6e73}
.note{color:#6e6e73;font-size:13px;margin-top:18px;max-width:760px}
h2{font-size:16px;margin:8px 0 10px}
.bars{display:flex;align-items:flex-end;gap:3px;height:140px;max-width:900px;margin-bottom:6px;border-bottom:1px solid #e5e5ea}
.bar{flex:1;background:#d97757;border-radius:3px 3px 0 0;min-height:1px}
.axis{display:flex;justify-content:space-between;max-width:900px;color:#6e6e73;font-size:12px;margin-bottom:28px}
</style></head><body>
<h1>Graft team usage</h1><p class="sub">${escape(label(current.month))} so far · ${current.installs} Macs reporting · ${current.seats} seats at ${money(figures.seatPrice)} a month</p>
<div class="tiles">${tile('Usage at API prices', money(current.value))}${tile('Paid for seats', money(current.paid))}${tile('Extra usage avoided', money(current.extra))}${tile('Net savings', current.net == null ? '–' : money(current.net), true)}</div>
<h2>By day</h2>${bars(figures.days ?? [])}
<h2>By month</h2>
<table><thead><tr><th>Month</th><th class="n">Usage at API prices</th><th class="n">Paid for seats</th><th class="n">Extra usage avoided</th><th class="n">Net savings</th><th class="n">Seats</th><th class="n">Macs</th></tr></thead><tbody>${rows}</tbody></table>
<p class="note">Claude Code only, counted on each Mac and reported once an hour, anonymously. Usage at API prices is what the same tokens would cost at Anthropic's API prices. Paid for seats counts each Claude account once, at the seat price, for the part of the month gone. Extra usage avoided is the API price of every answer Graft relays while the connected accounts together have used more than one account holds: their 5-hour windows, their weeks or their Fable weeks added up, past 100%. One account alone would have paid for these answers as extra usage. Net savings is extra usage avoided less what the seats cost over the same days. Extra usage avoided is counted ${figures.extraSince ? 'from ' + escape(new Date(figures.extraSince + 'T12:00:00Z').toLocaleString('en-US', { month: 'long', day: 'numeric', year: 'numeric', timeZone: 'UTC' })) : 'once a Mac on Graft 3.0.15 or later reports'}.</p>
</body></html>`;
}
