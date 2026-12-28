// Live data from irctc.dev through Rail Mate's middle server (api/rail.js),
// read the same way as the app (rail_pulse/lib/services/live_api_service.dart).
// Where the server is not there (plain static hosting), live pages say so and
// fall back to what works without it.

const URL_ = 'api/rail';
const OFFICIAL_PNR = 'https://www.indianrail.gov.in/enquiry/PNR/PnrEnquiry.html';
export { OFFICIAL_PNR };

export class LiveError extends Error {
  constructor(problem) { super(problem); this.problem = problem; }

  /** The text key that explains the problem. */
  get textKey() {
    return { notSetUp: 'live_not_set_up', offline: 'live_offline', busy: 'live_busy', notFound: 'live_not_found',
      badRequest: 'live_not_found' }[this.problem] ?? 'live_unavailable';
  }
}

let ready;
/**
 * Whether the middle server is there. Asking it nothing costs no credits.
 * Only a yes is remembered: after a no (server starting, signal gone) the
 * next question checks again.
 */
export function liveReady() {
  return ready ??= (async () => {
    if (sessionStorage.getItem('rm.live') === '1') return true;
    let ok = false;
    try {
      const r = await fetch(URL_, { headers: { Accept: 'application/json' }, signal: AbortSignal.timeout(10000) });
      ok = (r.headers.get('content-type') ?? '').includes('json') && (await r.json()).error === 'bad_request';
    } catch { ok = false; }
    if (ok) sessionStorage.setItem('rm.live', '1');
    else setTimeout(() => { ready = null; }, 15000);
    return ok;
  })();
}

async function ask(query) {
  if (!await liveReady()) throw new LiveError('notSetUp');
  let r, body;
  // A dropped connection is tried once more; answers from the server are not.
  for (let attempt = 0; !r; attempt++) {
    try {
      r = await fetch(`${URL_}?${new URLSearchParams(query)}`, { headers: { Accept: 'application/json' }, signal: AbortSignal.timeout(20000) });
    } catch {
      if (attempt >= 1) throw new LiveError('offline');
      await new Promise(done => setTimeout(done, 1200));
    }
  }
  try { body = await r.json(); } catch { throw new LiveError('unavailable'); }
  if (!r.ok || !body || typeof body !== 'object') {
    throw new LiveError({ bad_request: 'badRequest', not_found: 'notFound', busy: 'busy' }[body?.error] ?? 'unavailable');
  }
  return body;
}

const text = v => {
  if (v == null) return null;
  const s = String(v).trim();
  return !s || ['null', 'N.A', 'NA'].includes(s) ? null : s;
};
const int = v => typeof v === 'number' ? Math.round(v) : (Number.isFinite(parseInt(String(v ?? '').replace(/[^\d-]/g, ''))) ? parseInt(String(v).replace(/[^\d-]/g, '')) : null);

// ---------- PNR ----------
/** confirmed, rac, waiting, cancelled or other. */
export function seatState(status) {
  const s = (status ?? '').toUpperCase();
  if (s.startsWith('CAN') || s.includes('CANCEL')) return 'cancelled';
  if (s.startsWith('RAC')) return 'rac';
  if (/^(GN|PQ|RL|TQ|RS|NO|CK)?WL|WAIT/.test(s)) return 'waiting';
  if (s.startsWith('CNF') || s.includes('CONFIRM') || /^[A-Z]{1,2}\d+\//.test(s)) return 'confirmed';
  return 'other';
}

function passenger(j, index) {
  const parts = text(j.raw)?.split('/') ?? [];
  const current = text(j.currentStatus) ?? text(j.status) ?? (parts.length ? parts[0] : null);
  const p = {
    number: int(j.number) ?? index + 1,
    booking: text(j.bookingStatus),
    current,
    coach: text(j.coach) ?? (parts.length > 1 ? text(parts[1]) : null),
    seat: text(j.seat ?? j.berthNumber ?? j.seatNumber) ?? (parts.length > 2 ? text(parts[2]) : null),
    berth: text(j.berth ?? j.berthType) ?? (parts.length > 3 ? text(parts[3]) : null),
  };
  p.status = p.current ?? p.booking;
  p.state = seatState(p.status);
  return p;
}

export function readPnr(j) {
  const code = v => v && typeof v === 'object' ? text(v.code) : text(v);
  const chart = (text(j.chartStatus) ?? '').toLowerCase();
  const list = j.passengers ?? j.passengerList ?? [];
  return {
    pnr: text(j.pnr) ?? '',
    trainNumber: text(j.trainNumber ?? j.trainNo),
    trainName: text(j.trainName),
    from: code(j.from ?? j.boardingStation),
    to: code(j.to ?? j.destinationStation),
    fromTime: j.from && typeof j.from === 'object' ? text(j.from.time) : null,
    journeyDate: text(j.journeyDate ?? j.dateOfJourney ?? j.doj),
    travelClass: text(j.class ?? j.journeyClass),
    quota: text(j.quota),
    chartPrepared: j.chartPrepared === true || (chart.includes('prepared') && !chart.includes('not')),
    passengers: list.filter(p => p && typeof p === 'object').map(passenger),
  };
}

// ---------- Live station board ----------
function boardTime(v) {
  if (!v || typeof v !== 'object') return { scheduled: null, expected: null, delay: 0, state: 'unknown' };
  const status = (text(v.status) ?? '').toUpperCase(), delay = int(v.delayMinutes) ?? 0;
  return {
    scheduled: text(v.scheduled),
    expected: text(v.actualOrEstimated)?.replaceAll('*', '') ?? null,
    delay,
    state: { SOURCE: 'starts', DESTINATION: 'ends', CANCELLED: 'cancelled', DELAYED: 'late' }[status]
      ?? (status === 'ON_TIME' ? (delay > 0 ? 'late' : 'onTime') : delay > 0 ? 'late' : 'unknown'),
  };
}

function boardTrain(j) {
  const pf = j.platform, pfText = pf && typeof pf === 'object' ? text(pf.number) : text(pf);
  const arrival = boardTime(j.arrival), departure = boardTime(j.departure);
  const cancelled = j.cancelled === true || (pfText ?? '').toLowerCase().includes('cancel')
    || arrival.state === 'cancelled' || departure.state === 'cancelled';
  const no = text(j.trainNo ?? j.trainNumber) ?? '';
  const t = {
    number: /^\d{1,4}$/.test(no) ? no.padStart(5, '0') : no,
    name: text(j.trainName) ?? '',
    route: text(j.route),
    platform: cancelled || pfText == null || !/\d/.test(pfText) ? null : pfText,
    platformSure: !!(pf && typeof pf === 'object' && pf.isProvisional === false),
    cancelled, arrival, departure,
  };
  // A train can reach the station late and still leave on time: show the later one.
  t.worst = departure.state === 'ends' || departure.scheduled == null ? arrival
    : arrival.state === 'starts' || arrival.scheduled == null ? departure
    : arrival.delay > departure.delay ? arrival : departure;
  t.delay = t.worst.delay;
  return t;
}

export const readBoard = j => ({
  code: text(j.stationCode) ?? '',
  name: text(j.stationName),
  hours: int(j.hours) ?? 2,
  trains: (j.trains ?? []).filter(t => t && typeof t === 'object').map(boardTrain),
});

// ---------- Fares ----------
const PARTS = [['baseFare', 'fare_base'], ['reservationCharge', 'fare_reservation'], ['superfastCharge', 'fare_superfast'],
  ['dynamicFare', 'fare_dynamic'], ['cateringCharge', 'fare_catering'], ['gst', 'fare_gst']];
export const CLASS_ORDER = ['1A', 'EC', 'EV', '2A', 'FC', '3A', '3E', 'CC', 'SL', '2S'];

export function readFare(j) {
  const rank = c => CLASS_ORDER.includes(c.code) ? CLASS_ORDER.indexOf(c.code) : CLASS_ORDER.length;
  const classes = (j.fares ?? j.classes ?? []).filter(c => c && typeof c === 'object').map(c => {
    const b = c.breakup && typeof c.breakup === 'object' ? c.breakup : {};
    return {
      code: text(c.class ?? c.classCode) ?? '',
      name: text(c.className),
      total: int(c.totalFare ?? c.total ?? c.fare) ?? 0,
      parts: PARTS.filter(([k]) => (int(b[k]) ?? 0) > 0).map(([k, key]) => ({ key, amount: int(b[k]) })),
    };
  }).filter(c => c.code && c.total > 0);
  // A stable sort, as in the app.
  classes.sort((a, b) => rank(a) - rank(b));
  return { from: text(j.from), to: text(j.to), km: int(j.distanceKm), classes };
}

/** 5335 -> "5,335"; 123456 -> "1,23,456" (Indian grouping). */
export const rupees = n => {
  const s = String(n);
  if (s.length <= 3) return s;
  const last = s.slice(-3), rest = s.slice(0, -3);
  return `${rest.replace(/\B(?=(\d{2})+(?!\d))/g, ',')},${last}`;
};

// ---------- Where a train is now ----------
/** One run of a train, as the app's TrainRun (rail_pulse/lib/services/live_run.dart). */
export function readRun(j) {
  const state = v => ({ passed: 'passed', current: 'current' })[(text(v) ?? '').toLowerCase()] ?? 'upcoming';
  const stops = (Array.isArray(j.stops) ? j.stops : []).filter(s => s && typeof s === 'object')
    .map(s => {
      const day = int(s.day), arrives = text(s.arrives), departs = text(s.departs);
      // As minutes from midnight of the run's first day, like the timetable's.
      const abs = hm => { const m = /^(\d{1,2}):(\d{2})/.exec(hm ?? ''); return m && day != null ? (day - 1) * 1440 + +m[1] * 60 + +m[2] : null; };
      return { name: text(s.stationName) ?? '', code: text(s.stationCode)?.toUpperCase() ?? null, platform: text(s.platform) ?? null,
        arrives, departs, delay: int(s.delayMin), state: state(s.status), day, arrivesAbs: abs(arrives), departsAbs: abs(departs) };
    });
  // RailCore's runs: exactly where the train is, and how far from the stations around it.
  const km = v => (typeof v === 'number' && Number.isFinite(v) ? v : null);
  const point = v => v && text(v.code) ? { code: text(v.code), name: text(v.name) ?? text(v.code), km: km(v.km), stops: v.stops === true, away: km(v.away) } : null;
  const at = j.position && typeof j.position === 'object' ? j.position : null;
  const position = at && { km: km(at.km), last: point(at.last), next: point(at.next), nextStop: point(at.nextStop) };
  const status = (text(j.locationStatus) ?? '').toLowerCase();
  // Stations it runs through: the actual time once timed there, else the expected one.
  const passing = new Map((Array.isArray(j.passing) ? j.passing : []).filter(x => x && text(x.code))
    .map(x => [text(x.code).toUpperCase(), { abs: minutesOfRun(int(x.day), text(x.at)), delay: int(x.delayMin), passed: x.passed === true }]));
  return {
    trainNumber: text(j.trainNumber) ?? '',
    currentLocation: text(j.currentLocation),
    locationStatus: status,
    delay: int(j.currentDelayMin),
    lastUpdated: text(j.lastUpdated),
    stops,
    position,
    passing,
    notStarted: /yet|not started/.test(status) || stops.every(s => s.state === 'upcoming'),
    finished: /reached|destination|terminated|completed/.test(status) || (stops.length > 0 && stops.every(s => s.state === 'passed')),
    standing: !status.includes('depart') && (status.includes('arriv') || status.startsWith('at') || status.includes(' at')),
  };
}

/** "11:25" when the update is from today (day and month given), else "21 Dec 23:40". */
export function updatedText(run, day, month) {
  const m = /(\d{1,2})\s+([A-Za-z]{3})[A-Za-z]*\s+\d{4}\s+(\d{1,2}:\d{2})/.exec(run.lastUpdated ?? '');
  if (!m) return run.lastUpdated;
  const months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
  return +m[1] === day && months.indexOf(m[2].toLowerCase()) + 1 === month ? m[3] : `${m[1]} ${m[2]} ${m[3]}`;
}

const SAME = { junction: 'jn', jn: 'jn', jct: 'jn', cantt: 'cantt', cant: 'cantt', cantonment: 'cantt', terminus: 'trm', term: 'trm',
  terminal: 'trm', trm: 'trm', road: 'rd', rd: 'rd', halt: 'hlt', hlt: 'hlt' };
const COMMON = new Set(['jn', 'cantt', 'trm', 'rd', 'hlt', 'city', 'new', 'old', 'town', 'nagar', 'east', 'west', 'north', 'south', 'central', 'main', 'stn', 'station']);
const tokens = name => (name ?? '').toLowerCase().replace(/\(.*?\)/g, ' ').replace(/[^a-z0-9 ]/g, ' ').split(/\s+/).filter(Boolean).map(w => SAME[w] ?? w);
function score(a, b) {
  if (!a.length || !b.length) return 0;
  if (a.join(' ') === b.join(' ')) return 1000;
  let n = 0;
  for (const x of a) {
    if (COMMON.has(x) || x.length < 3) continue;
    for (const y of b) {
      if (COMMON.has(y) || y.length < 3) continue;
      if (x === y) n += 10 * x.length;
      else if (x.length >= 4 && y.length >= 4 && (x.startsWith(y) || y.startsWith(x))) n += 5 * Math.min(x.length, y.length);
    }
  }
  return n;
}

/**
 * Where the run puts the train on our timetable [t]: { state: notStarted |
 * atHalt | left | finished, halt: index into t.stops, between: a station it
 * does not stop at }, or null. [nameOf] gives a code's English name.
 */
/** The run's stops matched to the train's, in order, by name: our stop index -> the run's entry. */
export function matchStops(run, t, nameOf) {
  const ours = t.stops.map(s => tokens(nameOf(s.code))), found = new Map();
  let from = 0;
  for (const stop of run.stops) {
    // By code when the run has one, else by name.
    let best = stop.code ? t.stops.findIndex((s, i) => i >= from && s.code === stop.code) : -1;
    if (best < 0) {
      const want = tokens(stop.name);
      let top = 0;
      for (let i = from; i < ours.length; i++) { const n = score(want, ours[i]); if (n > top) { best = i; top = n; } }
    }
    if (best < 0) continue;
    from = best + 1;
    found.set(best, stop);
  }
  return found;
}

export function placeOnRoute(run, t, nameOf) {
  if (run.finished) return { state: 'finished', halt: t.stops.length - 1, between: null };
  if (run.notStarted) return { state: 'notStarted', halt: 0, between: null };
  const ours = t.stops.map(s => tokens(nameOf(s.code)));
  let last = null;
  for (const [i, stop] of matchStops(run, t, nameOf)) {
    if (stop.state === 'upcoming') break;
    last = i;
  }
  if (last == null) return null;
  const here = run.currentLocation, hereIsHalt = here != null && score(tokens(here), ours[last]) > 0;
  if (last === t.stops.length - 1) return { state: 'finished', halt: last, between: null };
  if (hereIsHalt && run.standing) return { state: 'atHalt', halt: last, between: null };
  return { state: 'left', halt: last, between: here != null && !hereIsHalt ? here : null };
}

/** The delay that puts the timetable estimate where the run says, near the run's own delay. [m]: minutes since the start day began. */
export function fitDelay(run, place, t, m) {
  // Before a run starts there is no delay for it, only the forecast at each stop.
  let want = run.delay ?? run.stops.find(x => x.delay != null)?.delay ?? 0;
  const s = t.stops;
  if (!place) return Math.max(-60, Math.min(1440, want));
  // On the way with an exact distance: the delay that puts the timetable there now.
  const km = run.position?.km;
  if (km != null && place.state === 'left' && place.halt + 1 < s.length) {
    const a = s[place.halt], b = s[place.halt + 1], part = b.km > a.km ? Math.min(1, Math.max(0, (km - a.km) / (b.km - a.km))) : 0;
    want = Math.round(m - (a.off + part * (b.at - a.off)));
  }
  let lo = -1e5, hi = 1e5; // the delay must be in (lo, hi]
  const k = place.halt;
  if (place.state === 'notStarted') lo = Math.floor(m - s[0].off);
  else if (place.state === 'atHalt') { lo = Math.floor(m - s[k].off); hi = Math.floor(m - s[k].at); }
  else if (place.state === 'left') { lo = Math.floor(m - s[k + 1].at); hi = Math.floor(m - s[k].off); }
  else hi = Math.floor(m - s[s.length - 1].at);
  let d = want;
  if (d <= lo) d = lo + 1;
  if (d > hi) d = hi;
  return Math.max(-60, Math.min(1440, d));
}

/** What a coach is, for its colour; the same groups as the app. */
export function coachKind(c) {
  if (c.type === 'LOCOMOTIVE' || c.cls === 'LOCO') return 'engine';
  if (c.type === 'PANTRY' || c.cls === 'PC') return 'pantry';
  if (c.type === 'UNRESERVED' || c.cls === 'GS' || c.cls === '2S') return 'general';
  if (['1A', '2A', '3A', '3E', 'FC'].includes(c.cls)) return 'ac';
  if (['CC', 'EC', 'EV'].includes(c.cls)) return 'chair';
  return c.cls === 'SL' ? 'sleeper' : 'other';
}

/** The server's coach list: { coaches: [{ name, cls, type, kind }], reversals: [code] }. */
export function readRake(j) {
  const coaches = (Array.isArray(j?.coaches) ? j.coaches : [])
    .filter(c => c && typeof c.name === 'string' && c.name.trim())
    .map(c => ({ name: c.name.trim(), cls: typeof c.cls === 'string' ? c.cls : null, type: c.type ?? 'OTHER' }))
    .map(c => ({ ...c, kind: coachKind(c) }));
  return { coaches, reversals: (Array.isArray(j?.reversals) ? j.reversals : []).filter(r => typeof r === 'string' && r),
    // The newer coaches (LHB, or a self-propelled set) have more berths.
    lhb: j?.rake === 'LHB' || j?.rake === 'TRAINSET' };
}

/** Booked platform at each stop, by station code. */
/** "HH:mm" on day n of a run, as minutes from midnight of its first day; null when unknown. */
export function minutesOfRun(day, hm) {
  const m = /^(\d{1,2}):(\d{2})/.exec(hm ?? '');
  return m && day != null ? (day - 1) * 1440 + +m[1] * 60 + +m[2] : null;
}

/**
 * RailCore's line from the timetable answer: every station in order, with
 * the booked time where the train runs through. Null when it has none.
 */
export function readLine(j) {
  const km = v => (typeof v === 'number' && Number.isFinite(v) ? v : null);
  const line = (Array.isArray(j?.line) ? j.line : []).filter(x => x && text(x.code)).map(x => {
    const code = text(x.code).toUpperCase();
    return x.stops === true ? { code, stops: true, km: km(x.km) }
      : { code, name: text(x.name) ?? code, km: km(x.km), abs: minutesOfRun(int(x.day), text(x.at)), stops: false };
  });
  return line.some(x => !x.stops) ? line : null;
}

/**
 * The stations [line] runs through between two halts, in order. Null when
 * the line does not have both halts in that order: use our own list then.
 */
export function throughLine(line, from, to) {
  if (!line) return null;
  const a = line.findIndex(x => x.code === from && x.stops);
  const b = a < 0 ? -1 : line.findIndex((x, i) => i > a && x.code === to && x.stops);
  return b < 0 ? null : line.slice(a + 1, b).filter(x => !x.stops);
}

/**
 * How far a train at [km] is through each of [points] (sorted by km) between
 * halts at [fromKm] and [toKm]: 0.5 is at the station, 1 well past it. Also
 * which point the train marker belongs to (null when it is not among them).
 */
export function throughProgress(points, fromKm, toKm, km) {
  const ks = points.map(q => q.km);
  const parts = ks.map((k, i) => {
    if (k == null || km == null) return 0;
    const before = ks[i - 1] ?? fromKm, after = ks[i + 1] ?? toKm;
    if (km >= k) return after > k ? 0.5 + 0.5 * Math.min(1, (km - k) / (after - k)) : 1;
    return k > before ? 0.5 - 0.5 * Math.min(1, (k - km) / (k - before)) : 0;
  });
  let marker = null, best = Infinity;
  if (km != null && km > fromKm && km < toKm) ks.forEach((k, i) => { if (k != null && Math.abs(km - k) < best) { best = Math.abs(km - k); marker = i; } });
  return { parts, marker };
}

export function readPlatforms(j) {
  return Object.fromEntries(Object.entries(j?.stops ?? {}).filter(([, v]) => typeof v === 'string' && v));
}

// Coach order and platforms barely change and cost a RailCore request each:
// asked once per train while the page is open. A failure is asked again later.
const asked = new Map();
const once = (key, get) => {
  if (!asked.has(key)) asked.set(key, get().catch(e => {
    if (!(e instanceof LiveError && e.problem === 'notFound')) asked.delete(key);
    throw e;
  }));
  return asked.get(key);
};

export const live = {
  train: async (no, date) => readRun(await ask({ kind: 'train', no, date })),
  coach: no => once(`coach ${no}`, async () => readRake(await ask({ kind: 'coach', no }))),
  // One answer for both: booked platforms, and the stations it runs through.
  platforms: async no => readPlatforms(await once(`pf ${no}`, () => ask({ kind: 'platforms', no }))),
  line: async no => readLine(await once(`pf ${no}`, () => ask({ kind: 'platforms', no }))),
  pnr: async pnr => readPnr(await ask({ kind: 'pnr', pnr })),
  station: async (code, hours) => readBoard(await ask({ kind: 'station', code, hours })),
  fare: async (no, from, to, tatkal = false) => readFare(await ask({ kind: 'fare', no, from, to, quota: tatkal ? 'TQ' : 'GN' })),
};
