// Asks the website the questions the app answered in app-answers.json and
// reports every difference. To refresh the app's answers after a data change:
//   cd rail_pulse && flutter test tool/website_answers.dart
//   python website/build_site.py && node website/tests/same_as_app.mjs
import { readFileSync } from 'node:fs';
import { activeDay, buildRail, estimate, isoDay, parseDay, passing } from '../js/rail.js';

const read = f => JSON.parse(readFileSync(new URL(f, import.meta.url), 'utf8'));
const app = read('app-answers.json'), rail = buildRail(read('../dist/data/rail.json'));
const via = read('../dist/data/passing_stops.json');
const hash = s => { let h = 0x811c9dc5; for (let i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 0x01000193) >>> 0; return h; };
const now = parseDay(app.now.slice(0, 10)) * 1440 + +app.now.slice(11, 13) * 60 + +app.now.slice(14);
let bad = 0;
function same(what, ours, theirs) {
  const list = v => Array.isArray(v) ? v : [v];
  const [a, b] = [list(ours), list(theirs)], wrong = [];
  for (let i = 0; i < Math.max(a.length, b.length); i++) if (a[i] !== b[i]) wrong.push(`website ${a[i]} | app ${b[i]}`);
  if (wrong.length) { bad++; console.log(`DIFFERENT ${what}: ${wrong.length} of ${b.length}\n   ${wrong.slice(0, 3).join('\n   ')}`); }
  else return true;
}

same('trains', rail.trains.map(t => hash([t.number, t.name, t.type, t.days == null ? 'null' : [...t.days].join(','), t.perWeek || null,
  t.classes.join(','), !!t.classesUsual, t.source || null, !!t.heritage, t.about || null,
  ...t.stops.map(s => `${s.code} ${s.arr} ${s.dep} ${s.km}`)].map(String).join('|'))), app.trains);
same('stations', hash(rail.stations.map(s => `${s.code}|${s.name}|${s.state}|${s.lat != null}`).join('\n')), app.stations);
for (const q of app.between) {
  const [a, b] = [rail.station(q.from), rail.station(q.to)], day = q.date && parseDay(q.date), what = `${q.from}-${q.to} ${q.date} nearby ${q.near}`;
  same('direct ' + what, rail.between(a, b, day, q.near).map(c => `${c.train.number} ${c.from.code} ${c.to.code} ${c.from.off} ${c.to.at}`), q.direct);
  same('changes ' + what, rail.connecting(a, b, day, q.near).map(j => `${j.total} ${j.wait} ${j.km} ${j.legs.map(l => `${l.train.number}:${l.from.code}-${l.to.code}`).join(' ')}`), q.chains);
}
for (const [c, list] of Object.entries(app.nearby)) same('nearby ' + c, rail.nearby(rail.station(c)).map(n => `${n.station.code} ${n.km}`), list);
for (const [c, list] of Object.entries(app.timetable)) same('timetable ' + c, rail.timetable(rail.station(c)).map(r => `${r.train.number} ${r.stop.arr} ${r.stop.dep}`).sort(), list);
same('live positions', rail.trains.filter((_, i) => i % 7 === 0).map((t, i) => {
  const d = activeDay(t, now), late = i * 7 % 3 === 0 ? 0 : 25, p = estimate(t, d, now, late);
  return `${t.number} ${isoDay(d)} ${late} ${p.state} ${p.last} ${p.next} ${p.wait} ${p.km.toFixed(1)} ${p.part.toFixed(3)}`;
}), app.live);
same('passing stations', rail.trains.filter((_, i) => i % 11 === 0).map(t => `${t.number} ${t.stops.slice(1).map((s, k) =>
  passing(via, t.stops[k].code, s.code).map(p => p.code + (p.tag ?? '')).join(',')).join(';')}`), app.passing);
same('gps', app.gps.map(g => { const [n, lat, lng] = g.split(' '), t = rail.train(n), f = rail.locate(t, activeDay(t, now), +lat, +lng, now);
  return `${n} ${lat} ${lng} ${f.at} ${f.away.toFixed(1)} ${f.delay}`; }), app.gps);
same('heritage', rail.trains.filter(t => t.heritage).map(t => t.number), app.heritage);
same('exceptions', rail.data.exceptions.map(e => `${e.train} ${e.kind} ${e.detail} ${!!e.demo}`), app.exceptions);
for (const lang of ['en', 'hi']) {
  if (lang === 'hi') {
    rail.setNames(read('../dist/data/names/hi.json'));
    same('hindi names', hash([...rail.stations.map(rail.stationTitle), ...rail.trains.map(rail.trainName)].join('\n')), app.hindi);
  }
  for (const [q, list] of Object.entries(app.search[lang].trains)) same(`train search "${q}"`, rail.searchTrains(q).map(t => t.number), list);
  for (const [q, list] of Object.entries(app.search[lang].stations)) same(`station search "${q}"`, rail.searchStations(q).map(s => s.code), list);
}
console.log(bad ? `${bad} questions answered differently` : 'The website and the app give the same answers.');
process.exit(bad ? 1 : 0);
