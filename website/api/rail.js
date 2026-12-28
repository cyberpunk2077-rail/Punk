// Rail Mate's middle server: the only way the app and the website reach
// irctc.dev and RailCore. The keys stay here, in the IRCTC_API_KEY and
// RAILCORE_API_KEY settings, never in the app or the pages.
//
//   GET /api/rail?kind=station&code=NDLS&hours=2   live arrivals and departures
//   GET /api/rail?kind=pnr&pnr=1234567890          PNR status
//   GET /api/rail?kind=fare&no=12951&from=NDLS&to=MMCT&quota=GN   fares
//   GET /api/rail?kind=train&no=12626&date=2026-12-21   where that run is now (RailCore,
//                                                       else irctc.dev)
//   GET /api/rail?kind=coach&no=12626              coach order from the engine (RailCore)
//   GET /api/rail?kind=platforms&no=12626          booked platform at each stop, and the booked
//                                                  time of each station it runs through (RailCore)
//
// Answers are reused for a short while to save credits, and each visitor may
// ask only so often. Errors come back as { error: <reason> } with reasons the
// app can show in its own words: bad_request, busy, no_credits, not_found,
// unavailable.

/** Where each kind is asked, and how that service wants its key. */
const SOURCES = {
  irctc: { base: 'https://api.irctc.dev', key: 'IRCTC_API_KEY', header: 'x-api-key' },
  railcore: { base: 'https://ir.railcore.tech', key: 'RAILCORE_API_KEY', header: 'X-RailCore-Key' },
};
const WEEK = 7 * 86400;
const text = v => (typeof v === 'string' && v.trim()) || undefined;

/** RailCore's coach list, cut down to what the pages draw. */
function rake(d) {
  const coaches = (Array.isArray(d.coach_position) ? d.coach_position : [])
    .filter(c => c && text(c.coach_name))
    .sort((a, b) => (a.position_from_engine ?? a.sequence ?? 0) - (b.position_from_engine ?? b.sequence ?? 0))
    .map(c => ({ name: text(c.coach_name), cls: text(c.class_code), type: text(c.coach_type) ?? 'OTHER' }));
  if (!coaches.length) return null;
  return {
    coaches,
    reversals: (Array.isArray(d.reversal_stations) ? d.reversal_stations : []).map(r => text(r?.station_code)).filter(Boolean),
    // LHB, ICF or TRAINSET: newer coaches have more berths.
    ...(text(d.rake_type) ? { rake: text(d.rake_type) } : {}),
  };
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const hm = iso => /T(\d{2}:\d{2})/.exec(iso ?? '')?.[1] ?? null;
const num = v => (typeof v === 'number' && Number.isFinite(v) ? v : null);
const tenth = v => (v == null ? null : Math.round(v * 10) / 10);

/**
 * RailCore's live run in the shape the app already reads from irctc.dev
 * (stops with HH:mm times, a status line, the delay), plus `position`: where
 * the train is on the line, with exact distances to the stations around it.
 */
function railcoreRun(d) {
  const all = Array.isArray(d.stations) ? d.stations.filter(x => x && text(x.station_code)) : [];
  if (!all.length) return null;
  // Day of the run each time falls on, from the run's own start date (India time).
  const start = Date.parse(`${d.journey_date}T00:00:00+05:30`);
  const dayOf = iso => (iso && start ? Math.floor((Date.parse(iso) - start) / 86400000) + 1 : null);
  const halts = all.filter(x => x.stop_type !== 'PASSING');
  const stops = halts.map(x => {
    const arr = x.actual_arrival ?? x.eta, dep = x.actual_departure ?? x.etd;
    return {
      stationName: text(x.station_name) ?? x.station_code,
      stationCode: x.station_code,
      day: dayOf(arr ?? dep) ?? num(x.day),
      arrives: x.stop_type === 'ORIGIN' ? null : hm(arr),
      departs: x.stop_type === 'DESTINATION' ? null : hm(dep),
      delayMin: num(x.delay_departure_minutes) ?? num(x.delay_arrival_minutes),
      status: x.has_departed || (x.stop_type === 'DESTINATION' && x.has_arrived) ? 'passed' : x.has_arrived ? 'current' : 'upcoming',
      distanceKm: num(x.distance_km),
      platform: text(x.platform_number) ?? null,
    };
  });

  const byCode = code => all.find(x => x.station_code === code);
  const point = (code, name) => {
    const x = code && byCode(code);
    return x ? { code, name: text(name) ?? text(x.station_name) ?? code, km: num(x.distance_km), stops: x.stop_type !== 'PASSING' } : null;
  };
  const current = point(d.current_station_code, d.current_station_name);
  const status = d.status ?? '';
  const atHalt = status === 'AT_STATION' && current?.stops;
  const km = num(d.distance_covered_km);
  const nextStop = point(d.next_stop?.station_code ?? d.next_station_code, d.next_stop?.station_name);

  const when = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}:\d{2})/.exec(d.last_reported_at ?? '');
  return {
    trainNumber: text(d.train_number) ?? '',
    trainName: text(d.train_name),
    currentLocation: current?.name ?? null,
    locationStatus: {
      NOT_STARTED: 'yet to start', COMPLETED: 'reached destination', CANCELLED: 'cancelled',
    }[status] ?? (atHalt ? 'arrived at' : 'departed from'),
    currentDelayMin: num(d.delay_minutes),
    lastUpdated: when ? `${+when[3]} ${MONTHS[+when[2] - 1]} ${when[1]} ${when[4]}` : null,
    source: 'railcore',
    stops,
    // Stations it runs through without stopping: the actual time once it has
    // been timed there, else the expected one.
    passing: all.filter(x => x.stop_type === 'PASSING').map(x => {
      const at = x.actual_arrival ?? x.eta ?? x.actual_departure ?? x.etd;
      return {
        code: x.station_code, day: dayOf(at) ?? num(x.day), at: hm(at),
        delayMin: num(x.delay_arrival_minutes) ?? num(x.delay_departure_minutes),
        passed: !!(x.has_arrived || x.has_departed),
      };
    }).filter(x => x.at),
    position: status === 'RUNNING' || status === 'AT_STATION' ? {
      km,
      lat: num(d.latitude), lng: num(d.longitude),
      // The station the train is at, or the last one it passed.
      last: current && { ...current, away: tenth(num(d.distance_from_current_station_km) ?? (km != null && current.km != null ? Math.max(0, km - current.km) : null)) },
      // The next station on the line, halt or not.
      next: (n => n && { ...n, away: tenth(num(d.distance_to_approaching_station_km) ?? (km != null && n.km != null ? Math.max(0, n.km - km) : null)) })(point(d.approaching_station_code, d.approaching_station_name)),
      // The next station it halts at.
      nextStop: nextStop && { ...nextStop, away: tenth(km != null && nextStop.km != null ? Math.max(0, nextStop.km - km) : null) },
    } : null,
  };
}

/**
 * RailCore's timetable with the stations the train runs through, cut down to
 * the booked platform at each stop, and the line in order: every station's
 * code, name and distance, with the booked time at those it runs through.
 */
function platforms(d) {
  const stops = {}, line = [];
  for (const s of Array.isArray(d.stops) ? d.stops : []) {
    const code = text(s?.station_code);
    if (!code) continue;
    const pf = text(s.platform_number), through = s.stop_type === 'PASSING';
    if (pf && !through) stops[code] = pf;
    const at = /^\d{2}:\d{2}$/.test(s.arrival_time ?? '') ? s.arrival_time : /^\d{2}:\d{2}$/.test(s.departure_time ?? '') ? s.departure_time : null;
    line.push(through
      ? { code, name: text(s.station_name) ?? code, km: num(s.distance_km), day: num(s.day), at }
      : { code, km: num(s.distance_km), stops: true });
  }
  if (!line.some(x => !x.stops)) return Object.keys(stops).length ? { stops } : null;
  return { stops, line };
}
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
    // RailCore gives the train's exact place on the line. Each request costs
    // one of a monthly allowance, so answers are shared for two minutes.
    source: 'railcore',
    path: q => /^\d{5}$/.test(q.no ?? '') && runDate(q.date) && `/v1/trains/${q.no}/live?date=${q.date}`,
    pick: railcoreRun,
    keep: 120, shared: true,
    // When RailCore cannot answer (no key, no requests left, down), irctc.dev.
    fallback: {
      path: q => `/api/v1/live/${q.no}?date=${q.date}`,
      // irctc.dev refreshes positions about once a minute.
      keep: 60,
    },
  },
  fare: {
    path: q => /^\d{5}$/.test(q.no ?? '') && code(q.from) && code(q.to) && q.from !== q.to &&
      ['GN', 'TQ'].includes(q.quota ?? 'GN') &&
      `/api/v1/trains/${q.no}/fare?from=${q.from}&to=${q.to}&class=all&quota=${q.quota ?? 'GN'}`,
    keep: 86400, shared: true,
  },
  // RailCore allows keeping timetable data for up to 30 days; a week is plenty.
  coach: {
    source: 'railcore',
    path: q => /^\d{5}$/.test(q.no ?? '') && `/v1/trains/${q.no}/coach-position`,
    pick: rake,
    keep: WEEK, shared: true,
  },
  platforms: {
    source: 'railcore',
    path: q => /^\d{5}$/.test(q.no ?? '') && `/v1/trains/${q.no}/schedule?include_intermediate=true`,
    pick: platforms,
    keep: WEEK, shared: true,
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

  let { status, body } = await upstream(SOURCES[kind.source ?? 'irctc'], path, kind.pick);
  let keep = kind.keep;
  // A bad question stays bad; anything else is asked of the other service.
  if (status !== 200 && status !== 400 && kind.fallback) {
    const alt = kind.fallback;
    ({ status, body } = await upstream(SOURCES[alt.source ?? 'irctc'], alt.path(q), alt.pick));
    keep = alt.keep;
  }

  if (status === 200) {
    saved.set(path, { until: now + keep * 1000, status, body });
    if (saved.size > MAX_SAVED) saved.delete(saved.keys().next().value);
  }
  return json(status, body, keep, kind.shared);
}

/** Asks one service; the answer as { status, body } in the app's words. */
async function upstream(source, path, pick) {
  const key = (process.env[source.key] ?? '').trim();
  if (!key) return { status: 503, body: { error: 'unavailable' } };
  try {
    const r = await fetch(source.base + path, {
      headers: { [source.header]: key, Accept: 'application/json', 'User-Agent': 'RailMate/1.0' },
      signal: AbortSignal.timeout(15000),
    });
    let body = await r.json().catch(() => null);
    if (!r.ok || !body || body.success === false) {
      return { status: r.ok ? 502 : r.status, body: { error: r.ok ? 'unavailable' : reason(r.status) } };
    }
    // Their answers come either as { data: ... } or as the object itself.
    body = body.data ?? body;
    if (pick) {
      body = pick(body);
      if (!body) return { status: 404, body: { error: 'not_found' } };
    }
    return { status: 200, body };
  } catch {
    return { status: 504, body: { error: 'unavailable' } };
  }
}
