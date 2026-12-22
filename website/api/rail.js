// Rail Mate's middle server: the only way the app and the website reach
// irctc.dev. The key stays here, in the IRCTC_API_KEY setting, never in the
// app or the pages.
//
//   GET /api/rail?kind=station&code=NDLS&hours=2   live arrivals and departures
//   GET /api/rail?kind=pnr&pnr=1234567890          PNR status
//   GET /api/rail?kind=fare&no=12951&from=NDLS&to=MMCT&quota=GN   fares
//   GET /api/rail?kind=train&no=12626&date=2026-12-21   where that run is now
//
// Answers are reused for a short while to save credits, and each visitor may
// ask only so often. Errors come back as { error: <reason> } with reasons the
// app can show in its own words: bad_request, busy, no_credits, not_found,
// unavailable.

const UPSTREAM = 'https://api.irctc.dev';
const code = s => typeof s === 'string' && /^[A-Z]{2,6}$/.test(s);
/** A run's start date: from 5 days ago to tomorrow, by the date in India. */
const runDate = s => {
  if (typeof s !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(s)) return false;
  const day = Date.parse(s + 'T00:00:00Z') / 86400000, today = Math.floor((Date.now() + 5.5 * 3600000) / 86400000);
  return day >= today - 5 && day <= today + 1;
};

/** Each kind: how to check the question, where to ask, how long to reuse the answer. */
const KINDS = {
  station: {
    path: q => code(q.code) && ['2', '4', '8'].includes(q.hours ?? '2') &&
      `/api/v1/live/station/${q.code}?hours=${q.hours ?? '2'}`,
    keep: 60, shared: true,
  },
  pnr: {
    path: q => /^\d{10}$/.test(q.pnr ?? '') && `/api/v1/pnr/${q.pnr}`,
    // A PNR is personal: reuse it only here, never in a shared cache.
    keep: 120, shared: false,
  },
  train: {
    path: q => /^\d{5}$/.test(q.no ?? '') && runDate(q.date) && `/api/v1/live/${q.no}?date=${q.date}`,
    // irctc.dev refreshes positions about once a minute.
    keep: 60, shared: true,
  },
  fare: {
    path: q => /^\d{5}$/.test(q.no ?? '') && code(q.from) && code(q.to) && q.from !== q.to &&
      ['GN', 'TQ'].includes(q.quota ?? 'GN') &&
      `/api/v1/trains/${q.no}/fare?from=${q.from}&to=${q.to}&class=all&quota=${q.quota ?? 'GN'}`,
    keep: 86400, shared: true,
  },
};

// Kept between requests while this server copy stays warm.
const saved = new Map();          // path -> { until, status, body }
const visits = new Map();         // visitor -> times of recent requests
const PER_MINUTE = 20, MAX_SAVED = 2000;

function json(status, body, keep = 0, shared = false) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': status === 200 && keep && shared ? `public, max-age=${Math.min(keep, 60)}, s-maxage=${keep}` : 'no-store',
      'X-Content-Type-Options': 'nosniff',
    },
  });
}

function tooMany(visitor, now) {
  const recent = (visits.get(visitor) ?? []).filter(t => now - t < 60000);
  recent.push(now);
  visits.set(visitor, recent);
  if (visits.size > 5000) visits.delete(visits.keys().next().value);
  return recent.length > PER_MINUTE;
}

/** What went wrong upstream, in a word the app understands. */
function reason(status) {
  if (status === 400 || status === 422) return 'bad_request';
  if (status === 402 || status === 403) return 'no_credits';
  if (status === 404) return 'not_found';
  if (status === 429) return 'busy';
  return 'unavailable';
}

export async function GET(request) {
  const url = new URL(request.url);
  const q = Object.fromEntries(url.searchParams);
  for (const k of ['code', 'from', 'to', 'quota']) if (q[k]) q[k] = q[k].trim().toUpperCase();
  if (q.pnr) q.pnr = q.pnr.replace(/\D/g, '');
  if (q.no) q.no = q.no.trim().padStart(5, '0');

  const kind = KINDS[q.kind];
  const path = kind?.path(q);
  if (!path) return json(400, { error: 'bad_request' });

  const now = Date.now();
  const visitor = request.headers.get('x-forwarded-for')?.split(',')[0].trim() || 'local';
  if (tooMany(visitor, now)) return json(429, { error: 'busy' });

  const hit = saved.get(path);
  if (hit && hit.until > now) return json(hit.status, hit.body, kind.keep, kind.shared);

  const key = (process.env.IRCTC_API_KEY ?? '').trim();
  if (!key) return json(503, { error: 'unavailable' });

  let status, body;
  try {
    const r = await fetch(UPSTREAM + path, {
      headers: { 'x-api-key': key, Accept: 'application/json', 'User-Agent': 'RailMate/1.0' },
      signal: AbortSignal.timeout(15000),
    });
    body = await r.json().catch(() => null);
    const failed = !r.ok || !body || body.success === false;
    if (failed) {
      status = r.ok ? 502 : r.status;
      body = { error: r.ok ? 'unavailable' : reason(r.status) };
    } else {
      status = 200;
      // Their answers come either as { data: ... } or as the object itself.
      body = body.data ?? body;
    }
  } catch {
    return json(504, { error: 'unavailable' });
  }

  if (status === 200) {
    saved.set(path, { until: now + kind.keep * 1000, status, body });
    if (saved.size > MAX_SAVED) saved.delete(saved.keys().next().value);
  }
  return json(status, body, kind.keep, kind.shared);
}
