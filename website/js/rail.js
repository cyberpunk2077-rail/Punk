// The app's train search and live estimate, for the website. Same data, same
// rules, same order of results as rail_pulse/lib/data/rail_repository.dart and
// services/live_estimator.dart; tests/same_as_app.mjs checks that they agree.
//
// Days are whole numbers counted from 1 January 1970. Stop times are minutes
// from midnight of the day the train left its first station (1500 = 01:00 on
// day 2). Clock times are Indian time wherever the visitor is.

import { sort } from './dartsort.js';

const DAY = 1440, NEARBY_KM = 25, NEARBY_MIN_TRAINS = 30, SEARCH_LIMIT = 80;

export const nowIST = () => Date.now() / 60000 + 330; // minutes
export const today = () => Math.floor(nowIST() / DAY);
/** 1 = Monday … 7 = Sunday */
export const weekday = day => (day + 3) % 7 + 1;
export const isoDay = day => new Date(day * 864e5).toISOString().slice(0, 10);
export const parseDay = text => {
  if (!/^\d{4}-\d\d-\d\d$/.test(text ?? '')) return null;
  const ms = Date.parse(text + 'T00:00:00Z');
  return Number.isNaN(ms) ? null : ms / 864e5;
};
export const clock = m => {
  m = ((m % DAY) + DAY) % DAY;
  return `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(Math.floor(m % 60)).padStart(2, '0')}`;
};
export const length = m => {
  const h = Math.floor(m / 60), r = m % 60;
  return !h ? `${r}m` : r ? `${h}h ${r}m` : `${h}h`;
};
/** Train numbers have five digits; 1011 means 01011. */
export const padNumber = n => /^\d{1,4}$/.test(n = (n ?? '').trim()) ? n.padStart(5, '0') : n;

// Letters that keyboards type in more than one way, and marks to ignore.
const SAME = { 0x958: 'क', 0x959: 'ख', 0x95A: 'ग', 0x95B: 'ज', 0x95C: 'ड', 0x95D: 'ढ', 0x95E: 'फ', 0x95F: 'य', 0x901: '\u0902',
  0x9DC: '\u09A1', 0x9DD: '\u09A2', 0x9DF: '\u09AF', 0x981: '\u0982',
  0xA59: '\u0A16', 0xA5A: '\u0A17', 0xA5B: '\u0A1C', 0xA5E: '\u0A2B', 0xA70: '\u0A02',
  0xB5C: '\u0B21', 0xB5D: '\u0B22', 0xB01: '\u0B02',
  0x64A: '\u06CC', 0x649: '\u06CC', 0x643: '\u06A9', 0x647: '\u06C1', 0x629: '\u06C1' };
const IGNORED = new Set([0x93C, 0x9BC, 0xA3C, 0xABC, 0xB3C, 0xC3C, 0xCBC, 0x200C, 0x200D,
  0x64B, 0x64C, 0x64D, 0x64E, 0x64F, 0x650, 0x651, 0x652, 0x670]);
export function normal(text) {
  text = (text ?? '').trim().toLowerCase();
  if (/^[\x00-\x7f]*$/.test(text)) return text;
  let out = '';
  for (const ch of text) {
    const c = ch.codePointAt(0);
    if (!IGNORED.has(c)) out += SAME[c] ?? ch;
  }
  return out;
}

class Train {
  constructor(row, types, codes) {
    [this.number, this.name] = row;
    this.type = types[row[2]];
    /** Weekdays it leaves its first station: '' = daily, null = not known. */
    this.days = row[3];
    this.flat = row[4];
    [this.classes = [], this.classesUsual = 0, this.perWeek = 0, this.source = '', this.heritage = 0, this.about = ''] = row.slice(5);
    this.codes = codes;
  }
  /** Made when first needed: most pages show only a few trains. */
  get stops() {
    if (this._stops) return this._stops;
    const f = this.flat, out = [];
    for (let i = 0; i < f.length; i += 4) {
      const arr = f[i + 1] < 0 ? null : f[i + 1], dep = f[i + 2] < 0 ? null : f[i + 2];
      const at = arr ?? dep, off = dep ?? arr;
      out.push({ code: this.codes[f[i]], arr, dep, km: f[i + 3], at, off, day: Math.floor(at / DAY) + 1, halt: off - at });
    }
    return this._stops = out;
  }
  get origin() { return this.stops[0]; }
  get end() { return this.stops.at(-1); }
  get km() { return this.flat.at(-1); }
  get minutes() { return this.end.at - this.origin.off; }
  get isRajdhani() { return this.type === 'Rajdhani' || this.name.toLowerCase().includes('rajdhani'); }
  runsOn(day) { return !this.days || this.days.includes(weekday(day)); }
}

/** Where a train should be `now` if it left its first station on `start`. */
export function estimate(t, start, now, delay = 0) {
  const m = now - start * DAY - delay, s = t.stops, end = s.length - 1;
  const pos = (state, last, next, part, km) =>
    ({ state, last, next, part, km, delay, wait: next == null ? null : Math.max(0, Math.ceil(s[next].at - m)) });
  if (m < s[0].off) return pos('notStarted', 0, end > 0 ? 1 : null, 0, 0);
  if (m >= s[end].at) return pos('arrived', end, null, 1, s[end].km);
  for (let i = 0; i < end; i++) {
    const a = s[i], b = s[i + 1];
    if (m >= a.at && m < a.off) return pos('atStation', i, i + 1, 0, a.km);
    if (m >= a.off && m < b.at) {
      const f = (m - a.off) / (b.at - a.off);
      return pos('running', i, i + 1, f, a.km + f * (b.km - a.km));
    }
  }
  return pos('arrived', end, null, 1, s[end].km);
}

/** The start day to show first: the run on its way now, else today. */
export function activeDay(t, now) {
  const day = Math.floor(now / DAY), span = Math.floor(t.end.at / DAY) + 1;
  for (let back = 0; back <= span; back++) {
    const d = day - back;
    if (!t.runsOn(d)) continue;
    const { state } = estimate(t, d, now);
    if (state === 'arrived') continue;
    if (state === 'notStarted' && back === 0)
      for (let b = 1; b <= span; b++)
        if (t.runsOn(day - b) && estimate(t, day - b, now).state !== 'arrived') return day - b;
    return d;
  }
  return day;
}

const TAGS = ['Cabin', 'Hut', 'Yard', 'Block', 'Halt'];

export function buildRail(data) {
  const stations = data.stations.map(([code, name, state = '', lat = null, lng = null]) =>
    ({ code, name, state, lat, lng, calls: [], long: 0, key: code.toLowerCase(), nameKey: normal(name), stateKey: state.toLowerCase() }));
  const codes = stations.map(s => s.code);
  const byCode = new Map(stations.map(s => [s.code, s]));
  const byNumber = new Map();
  const trains = data.trains.map(row => {
    const t = new Train(row, data.types, codes), f = t.flat, long = t.km >= 200;
    byNumber.set(t.number, t);
    for (let i = 0; i < f.length; i += 4) {
      const s = stations[f[i]];
      s.calls.push([t, i / 4]);
      if (long) s.long++;
    }
    return t;
  });
  const busiest = sort([...stations], (a, b) => b.calls.length - a.calls.length);

  const resolve = code => data.aliases[(code ?? '').trim().toUpperCase()] ?? (code ?? '').trim().toUpperCase();
  const station = code => byCode.get(resolve(code));
  const train = number => byNumber.get(padNumber(number));

  // ---------- Names in the chosen language ----------
  let local = null;
  function setNames(names) {
    local = names && {
      s: names.s, t: names.t,
      sKeys: stations.map(s => normal(names.s[s.code])), tKeys: null,
    };
  }
  const stationTitle = s => local?.s[s.code] ?? s.name;
  const stationName = code => { const s = station(code); return s ? stationTitle(s) : code; };
  const trainName = t => local?.t[t.number] ?? t.name;

  // ---------- Search ----------
  function searchStations(query, limit = SEARCH_LIMIT) {
    const q = normal(query);
    if (!q) return busiest.slice(0, limit);
    const alias = data.aliases[q.toUpperCase()]?.toLowerCase();
    const exact = [], starts = [], contains = [];
    stations.forEach((s, i) => {
      const loc = local?.sKeys[i] ?? '';
      if (s.key === q || s.key === alias || loc === q) exact.push(s);
      else if (s.key.startsWith(q) || s.nameKey.startsWith(q) || loc.startsWith(q)) starts.push(s);
      else if (s.nameKey.includes(q) || loc.includes(q) || s.stateKey.includes(q)) contains.push(s);
    });
    const busy = (a, b) => b.calls.length - a.calls.length;
    return [...exact, ...sort(starts, busy), ...sort(contains, busy)].slice(0, limit);
  }

  function searchTrains(query, limit = SEARCH_LIMIT) {
    const q = normal(query);
    if (!q) return trains.slice(0, limit);
    const numeric = /^\d+$/.test(q), byNo = [], byName = [];
    if (local) local.tKeys ??= trains.map(t => normal(local.t[t.number]));
    for (let i = 0; i < trains.length; i++) {
      const t = trains[i];
      if (t.number.startsWith(q) || (t.number[0] === '0' && t.number.replace(/^0+/, '').startsWith(q))) {
        byNo.push(t);
        if (numeric && byNo.length >= limit) break;
      } else if (!numeric && ((t.nameKey ??= normal(t.name)).includes(q) || local?.tKeys[i].includes(q))) byName.push(t);
    }
    const out = new Set([...byNo, ...byName]);
    // Indic letters are about one sound each, so two already narrow it down.
    if (out.size < limit && q.length >= (/[^\x00-\x7f]/.test(q) ? 2 : 3) && !numeric)
      for (const s of searchStations(q, 3)) for (const [t] of s.calls) out.add(t);
    return [...out].slice(0, limit);
  }

  // ---------- Nearby stations ----------
  function distance(a, b) {
    const r = Math.PI / 180;
    const h = Math.sin((b.lat - a.lat) * r / 2) ** 2 + Math.cos(a.lat * r) * Math.cos(b.lat * r) * Math.sin((b.lng - a.lng) * r / 2) ** 2;
    return 12742 * Math.asin(Math.sqrt(h));
  }
  /** Main stations of the same city: [{station, km}], nearest first. */
  function nearby(s) {
    if (!s || s.lat == null) return [];
    return s.near ??= stations
      .filter(o => o !== s && o.lat != null && o.long >= NEARBY_MIN_TRAINS)
      .map(o => ({ station: o, km: distance(s, o) }))
      .filter(o => o.km <= NEARBY_KM)
      .sort((a, b) => a.km - b.km)
      .map(o => ({ station: o.station, km: Math.round(o.km) }));
  }
  /** The picked stations with their neighbours; none is at both ends. */
  function ends(from, to) {
    let a = [from, ...nearby(from).map(n => n.station)], b = [to, ...nearby(to).map(n => n.station)];
    a = a.filter(s => s === from || !b.includes(s));
    b = b.filter(s => s === to || !a.includes(s));
    return [a, b];
  }

  // ---------- Trains between stations (day = null: any day) ----------
  const runsFrom = (t, stop, day) => t.runsOn(day - Math.floor(stop.off / DAY));

  function between(from, to, day, near) {
    let [a, b] = [[from], [to]];
    if (near && !(from.lat != null && to.lat != null && distance(from, to) <= NEARBY_KM)) [a, b] = ends(from, to);
    const seen = new Set(), out = [];
    for (const f of a) for (const [t, i] of f.calls) {
      if (seen.has(t)) continue;
      const stop = t.stops[i];
      if (day != null && !runsFrom(t, stop, day)) continue;
      for (const e of b) {
        const j = t.stops.findIndex(s => s.code === e.code);
        if (j > i) { seen.add(t); out.push({ train: t, from: stop, to: t.stops[j], minutes: t.stops[j].at - stop.off }); break; }
      }
    }
    return sort(out, (x, y) => x.from.off % DAY - y.from.off % DAY);
  }

  /** Journeys with one to `maxChanges` changes, quickest first. */
  function connecting(from, to, day, near, { maxChanges = 3, limit = 15, minWait = 30, maxWait = 360 } = {}) {
    if (from === to) return [];
    const [a, b] = near ? ends(from, to) : [[from], [to]];
    const goal = new Set(b.map(s => s.code));
    const maxKm = from.lat != null && to.lat != null
      ? Math.min(4500, Math.max(300, Math.round(distance(from, to) * 2.2))) : 4500;
    const busy = code => byCode.get(code).calls.length;
    const busiestFirst = t => (x, y) => busy(t.stops[y].code) - busy(t.stops[x].code);

    // Paths still to follow, shortest total time on top.
    const heap = [];
    const swap = (i, j) => { [heap[i], heap[j]] = [heap[j], heap[i]]; };
    const push = p => {
      let i = heap.push(p) - 1;
      while (i > 0) {
        const up = (i - 1) >> 1;
        if (heap[up].total <= heap[i].total) break;
        swap(i, up); i = up;
      }
    };
    const pop = () => {
      const top = heap[0], last = heap.pop();
      if (heap.length) {
        heap[0] = last;
        for (let i = 0; ;) {
          const l = i * 2 + 1, r = l + 1;
          let best = i;
          if (l < heap.length && heap[l].total < heap[best].total) best = l;
          if (r < heap.length && heap[r].total < heap[best].total) best = r;
          if (best === i) break;
          swap(i, best); i = best;
        }
      }
      return top;
    };

    for (const f of a) for (const [t, i] of f.calls) {
      const stop = t.stops[i];
      if (stop.dep == null || (day != null && !runsFrom(t, stop, day))) continue;
      const ahead = t.stops.slice(i + 1);
      if (ahead.some(s => goal.has(s.code))) continue; // a direct train
      const hubs = [];
      for (let j = i + 1; j < t.stops.length; j++) {
        const km = t.stops[j].km - stop.km;
        if (km > 0 && km <= maxKm && (busy(t.stops[j].code) >= 8 || j === t.stops.length - 1)) hubs.push(j);
      }
      for (const j of sort(hubs, busiestFirst(t)).slice(0, 12)) {
        const hub = t.stops[j], minutes = hub.at - stop.off;
        if (minutes > 0) push({ at: hub.code, clock: hub.at % DAY, total: minutes, wait: 0, km: hub.km - stop.km,
          legs: [{ train: t, from: stop, to: hub, wait: 0 }], visited: new Set([f.code, hub.code]) });
      }
    }

    const found = [], signatures = new Set(), visits = new Map(), pool = limit * 2;
    const quickest = (x, y) => x.total - y.total;
    let worst = Infinity;
    for (let n = 0; heap.length && n < 1800;) {
      const cur = pop();
      if (found.length >= pool && cur.total >= worst) break;
      const changes = cur.legs.length;
      if (changes > maxChanges) continue;
      const key = cur.at + changes, count = visits.get(key) ?? 0;
      if (count >= 3) continue;
      visits.set(key, count + 1);
      n++;

      const next = [];
      for (const [t, i] of byCode.get(cur.at).calls) {
        if (cur.legs.some(l => l.train === t)) continue;
        const stop = t.stops[i];
        if (stop.dep == null) continue;
        const wait = (stop.off % DAY - cur.clock + DAY) % DAY;
        if (wait < minWait || wait > maxWait) continue;
        if (day != null && !runsFrom(t, stop, day + Math.floor((cur.legs[0].from.off % DAY + cur.total + wait) / DAY))) continue;
        next.push([t, i, wait]);
      }
      for (const [t, i, wait] of sort(next, (x, y) => x[2] - y[2]).slice(0, 40)) {
        const board = t.stops[i];
        for (let j = i + 1; j < t.stops.length; j++) {
          const off = t.stops[j];
          if (!goal.has(off.code)) continue;
          const minutes = off.at - board.off, km = cur.km + off.km - board.km, total = cur.total + wait + minutes;
          if (minutes <= 0 || off.km < board.km || km > maxKm) break;
          if (found.length >= pool && total >= worst) break;
          const legs = [...cur.legs, { train: t, from: board, to: off, wait }];
          const signature = legs.map(l => l.train.number).join('>');
          if (!signatures.has(signature)) {
            signatures.add(signature);
            found.push({ legs, total, wait: cur.wait + wait, km });
            if (found.length >= pool) { sort(found, quickest); worst = found[pool - 1].total; }
          }
          break;
        }
        if (changes >= maxChanges) continue;
        const hubs = [];
        for (let j = i + 1; j < t.stops.length; j++) {
          const hub = t.stops[j], km = hub.km - board.km;
          if (cur.visited.has(hub.code) || goal.has(hub.code) || km <= 0 || cur.km + km > maxKm) continue;
          if (busy(hub.code) >= 20) hubs.push(j);
        }
        for (const j of sort(hubs, busiestFirst(t)).slice(0, 6)) {
          const hub = t.stops[j], minutes = hub.at - board.off, total = cur.total + wait + minutes;
          if (minutes <= 0 || (found.length >= pool && total >= worst)) continue;
          push({ at: hub.code, clock: hub.at % DAY, total, wait: cur.wait + wait, km: cur.km + hub.km - board.km,
            legs: [...cur.legs, { train: t, from: board, to: hub, wait }], visited: new Set([...cur.visited, hub.code]) });
        }
      }
    }
    return sort(found, quickest).slice(0, limit);
  }

  /** Every train calling at a station, by clock time: [{train, stop}]. */
  const timetable = s => sort(
    s.calls.map(([t, i]) => ({ train: t, stop: t.stops[i] })),
    (x, y) => x.stop.at % DAY - y.stop.at % DAY);

  // ---------- On a train ----------
  /** Snaps a GPS position onto the route and works out the delay. */
  function locate(t, start, lat, lng, now) {
    const stops = t.stops, fixed = stops.map((s, i) => [i, station(s.code)]).filter(([, s]) => s?.lat != null);
    const kx = 111.32 * Math.cos(lat * Math.PI / 180), ky = 110.57;
    let best = null;
    for (let k = 0; k + 1 < fixed.length; k++) {
      const [ia, a] = fixed[k], [ib, b] = fixed[k + 1];
      const ax = (a.lng - lng) * kx, ay = (a.lat - lat) * ky, dx = (b.lng - lng) * kx - ax, dy = (b.lat - lat) * ky - ay;
      const len = dx * dx + dy * dy, part = len === 0 ? 0 : Math.min(1, Math.max(0, -(ax * dx + ay * dy) / len));
      const away = Math.hypot(ax + part * dx, ay + part * dy);
      if (best && away >= best.away) continue;
      const km = stops[ia].km + part * (stops[ib].km - stops[ia].km);
      let at = ia;
      while (at + 1 < ib && stops[at + 1].km <= km) at++;
      best = { away, at, delay: Math.round(now - start * DAY - minuteAt(stops, km)) };
    }
    return best;
  }
  function minuteAt(s, km) {
    if (km <= 0) return s[0].off;
    for (let i = 0; i + 1 < s.length; i++) if (km <= s[i + 1].km)
      return s[i].off + (km - s[i].km) / Math.max(1, s[i + 1].km - s[i].km) * (s[i + 1].at - s[i].off);
    return s.at(-1).at;
  }

  return { data, stations, trains, station, train, setNames, stationTitle, stationName, trainName, searchStations, searchTrains,
    nearby, between, connecting, timetable, locate, get localNames() { return !!local; } };
}

/** Stations a train passes without stopping between two stops: [{code, name, tag}]. */
/** Every station on train [t]'s line in order: { code, km, stops }. Halts carry the
 *  timetable's km; the stations in between are placed by position when known. */
export function routePoints(t, via, stationOf) {
  const out = [], s = t.stops;
  const far = (a, b) => {
    const r = Math.PI / 180, h = Math.sin((b.lat - a.lat) * r / 2) ** 2 + Math.cos(a.lat * r) * Math.cos(b.lat * r) * Math.sin((b.lng - a.lng) * r / 2) ** 2;
    return 2 * 6371 * Math.asin(Math.sqrt(h));
  };
  const placed = x => x && x.lat != null && x.lng != null;
  s.forEach((stop, i) => {
    out.push({ code: stop.code, km: stop.km, stops: true });
    const next = s[i + 1];
    if (!next) return;
    const through = passing(via, stop.code, next.code), a = stationOf(stop.code), b = stationOf(next.code), span = next.km - stop.km;
    let prev = stop.km;
    through.forEach((q, k) => {
      let part = (k + 1) / (through.length + 1);
      const at = stationOf(q.code);
      if (placed(a) && placed(b) && placed(at)) { const da = far(a, at), db = far(at, b); if (da + db > 0) part = da / (da + db); }
      const km = Math.min(stop.km + span, Math.max(prev, stop.km + span * part));
      out.push({ code: q.code, name: q.name, km, stops: false });
      prev = km;
    });
  });
  return out;
}

/** The last station passed, the next station and the next halt for a train [km] along. */
export function nearbyOnRoute(points, km) {
  let last = null, next = null, nextStop = null;
  for (const p of points) {
    if (p.km <= km) last = p;
    else { next ??= p; if (p.stops) { nextStop = p; break; } }
  }
  return { last, next, nextStop, km };
}

export function passing(data, a, b) {
  const list = data && (data.corridors[a < b ? `${a}>${b}` : `${b}>${a}`] ?? []).map(i => {
    const [code, name] = data.stations[i], up = name.toUpperCase();
    return { code, name, tag: TAGS.find(t => up.includes(t.toUpperCase())) };
  });
  return !list || a === b ? [] : a < b ? list : list.reverse();
}
