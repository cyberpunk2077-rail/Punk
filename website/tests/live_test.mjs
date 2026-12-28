// The website reads live answers the same way as the app (live_api_test.dart):
//   node website/tests/live_test.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const { readBoard, readFare, readPnr, readPlatforms, readRake, rupees, seatState } = await import('../js/live.js');
const sample = name => JSON.parse(readFileSync(new URL(`./samples/${name}.json`, import.meta.url), 'utf8'));

const b = readBoard(sample('station'));
assert.equal(b.code, 'NDLS');
assert.equal(b.trains.length, 13);
const first = b.trains[0];
assert.deepEqual([first.number, first.platform, first.arrival.scheduled, first.arrival.expected, first.arrival.delay, first.arrival.state],
  ['11057', '6', '03:30', '03:40', 10, 'late']);
assert.equal(first.delay, 10, 'late in, on time out: shows the lateness');
const cancelled = b.trains.filter(t => t.cancelled);
assert.equal(cancelled.length, 1);
assert.equal(cancelled[0].platform, null);
assert.equal(b.trains[1].departure.state, 'ends');

const q = readFare(sample('fare'));
assert.deepEqual(q.classes.map(c => c.code), ['1A', '2A', '3A']);
assert.equal(q.classes[1].total, 4325);
assert.deepEqual(Object.fromEntries(q.classes[1].parts.map(p => [p.key, p.amount])),
  { fare_base: 2601, fare_reservation: 50, fare_superfast: 45, fare_dynamic: 1041, fare_catering: 400, fare_gst: 187 });
assert.equal(q.km, 1384);

const s = readPnr({ pnr: '2265248473', trainNumber: '12951', from: { code: 'MMCT', time: '17:00' }, to: { code: 'NDLS' }, chartStatus: 'chart not prepared',
  passengers: [{ number: 1, status: 'CNF', coach: 'B4', seat: '65', berth: 'LOWER BERTH', raw: 'CNF/B4/65/LB' },
    { number: 2, bookingStatus: 'WL 14', status: 'RAC 3' }, { number: 3, status: 'GNWL 22' }] });
assert.deepEqual([s.from, s.to, s.fromTime, s.chartPrepared], ['MMCT', 'NDLS', '17:00', false]);
assert.deepEqual(s.passengers.map(p => [p.status, p.state]), [['CNF', 'confirmed'], ['RAC 3', 'rac'], ['GNWL 22', 'waiting']]);
assert.equal(s.passengers[1].booking, 'WL 14');
assert.equal(readPnr({ chartStatus: 'Chart Prepared', passengers: [] }).chartPrepared, true);
for (const [status, kind] of [['CNF', 'confirmed'], ['S4/65/LB', 'confirmed'], ['RAC 12', 'rac'], ['WL 3', 'waiting'], ['PQWL 8', 'waiting'],
  ['TQWL 2', 'waiting'], ['RLWL 5', 'waiting'], ['CAN', 'cancelled']]) assert.equal(seatState(status), kind, status);
assert.deepEqual([60, 5335, 123456, 10000000].map(rupees), ['60', '5,335', '1,23,456', '1,00,00,000']);

// ---------- Where a train is now (as live_run_test.dart) ----------
{
  const { readRun, placeOnRoute, matchStops, fitDelay, updatedText } = await import('../js/live.js');
  const { buildRail, estimate, nearbyOnRoute, parseDay, routePoints } = await import('../js/rail.js');
  const rail = buildRail(JSON.parse(readFileSync(new URL('../dist/data/rail.json', import.meta.url), 'utf8')));
  const english = c => rail.station(c)?.name ?? c;

  const run = readRun(sample('live_running').data);
  assert.deepEqual([run.trainNumber, run.delay, run.currentLocation, run.notStarted, run.finished, run.standing],
    ['12626', 197, 'Barbatpur', false, false, false]);
  assert.equal(updatedText(run, 22, 12), '11:25');
  assert.equal(updatedText(run, 23, 12), '22 Dec 11:25');
  const kerala = rail.train('12626'), place = placeOnRoute(run, kerala, english);
  assert.deepEqual([place.state, kerala.stops[place.halt].code, place.between], ['left', 'ET', 'Barbatpur']);
  const day = parseDay('2026-12-21');
  for (const now of [parseDay('2026-12-22') * 1440 + 11 * 60 + 25, parseDay('2026-12-22') * 1440 + 11 * 60 + 27]) {
    const delay = fitDelay(run, place, kerala, now - day * 1440), p = estimate(kerala, day, now, delay);
    assert.equal(p.state, 'running');
    assert.equal(kerala.stops[p.last].code, 'ET');
    assert.ok(Math.abs(delay - 197) < 120);
  }

  const yet = readRun(sample('live_train').data), rajdhani = rail.train('12951'), start = parseDay('2026-12-22');
  assert.equal(yet.notStarted, true);
  const at = placeOnRoute(yet, rajdhani, english);
  assert.equal(at.state, 'notStarted');
  const early = start * 1440 + 11 * 60 + 27, lateStart = start * 1440 + 17 * 60 + 40;
  assert.equal(fitDelay(yet, at, rajdhani, early - start * 1440), 0);
  assert.equal(estimate(rajdhani, start, lateStart, fitDelay(yet, at, rajdhani, lateStart - start * 1440)).state, 'notStarted');

  const named = readRun({ trainNumber: '12626', currentLocation: 'Bhopal Jn', locationStatus: 'arrived at', currentDelayMin: 30,
    stops: [['New Delhi', 'passed'], ['Mathura Jn', 'passed'], ['Agra Cantt', 'passed'], ['Gwalior', 'passed'], ['V Lakshmibai Jhansi Jhs', 'passed'],
      ['Bina Jn', 'passed'], ['Bhopal Jn', 'current'], ['Itarsi Jn', 'upcoming']].map(([stationName, status]) => ({ stationName, status })) });
  const bpl = placeOnRoute(named, kerala, english);
  assert.deepEqual([bpl.state, kerala.stops[bpl.halt].code, bpl.between], ['atHalt', 'BPL', null]);

  // RailCore's runs (from the server): matched by code, placed by the exact km.
  {
    const s = kerala.stops, a = s[2], b = s[3], mid = (a.km + b.km) / 2;
    const rc = readRun({ trainNumber: '12626', currentLocation: 'Somewhere', locationStatus: 'departed from', currentDelayMin: 30,
      stops: [...s.slice(0, 3).map(x => ({ stationName: 'Renamed ' + x.code, stationCode: x.code.toLowerCase(), status: 'passed', platform: '2' })),
        { stationName: 'Renamed', stationCode: b.code, status: 'upcoming' }],
      position: { km: mid, last: { code: 'XX', name: 'Gate', km: mid - 2, away: 2 }, next: { code: b.code, name: 'B', km: b.km, stops: true, away: b.km - mid }, nextStop: { code: b.code, name: 'B', stops: true, away: b.km - mid } } });
    assert.deepEqual([rc.stops[0].code, rc.stops[0].platform, rc.position.km, rc.position.last.away, rc.position.next.stops], [s[0].code, '2', mid, 2, true]);
    const ms = matchStops(rc, kerala, () => 'no name matches');
    assert.deepEqual([...ms.keys()], [0, 1, 2, 3], 'by code, whatever the names');
    const pl = placeOnRoute(rc, kerala, () => 'no name matches');
    assert.deepEqual([pl.state, pl.halt], ['left', 2]);
    // Halfway between the two halts at the middle of their timetable times.
    const halfway = a.off + (b.at - a.off) / 2, now = halfway + 25;
    assert.equal(fitDelay(rc, pl, kerala, now), 25);
    assert.equal(readRun({ stops: [] }).position, null);
  }

  // Not started yet: the delay comes from the stops' forecast.
  const late = readRun({ trainNumber: '12626', locationStatus: 'yet to start', currentDelayMin: null,
    stops: [{ stationName: 'New Delhi', day: 1, departs: '23:30', delayMin: 200, status: 'upcoming' }] });
  assert.equal(fitDelay(late, placeOnRoute(late, kerala, english), kerala, 20 * 60 + 22), 200);

  // Each stop's live times, as minutes from the first day, matched to the timetable (as stop_times_test.dart).
  assert.deepEqual([run.stops[1].day, run.stops[1].arrivesAbs, run.stops[0].departsAbs], [2, 1440 + 51, 23 * 60 + 7]);
  const m = matchStops(run, kerala, english);
  assert.ok(m.size > kerala.stops.length * .8);
  assert.equal(m.get(0).name, 'New Delhi');
  assert.deepEqual([...m.keys()], [...m.keys()].sort((a, b) => a - b));

  // Every station on the line, halts at the timetable's km, the rest in order between.
  const via = JSON.parse(readFileSync(new URL('../dist/data/passing_stops.json', import.meta.url), 'utf8'));
  const points = routePoints(kerala, via, c => rail.station(c));
  assert.equal(points.filter(q => q.stops).length, kerala.stops.length);
  assert.ok(points.length > kerala.stops.length);
  points.forEach((q, i) => i && assert.ok(q.km >= points[i - 1].km));
  const a = kerala.stops[3], b = kerala.stops[4], n = nearbyOnRoute(points, (a.km + b.km) / 2);
  assert.equal(n.nextStop.code, b.code);
  assert.ok(n.last.km <= (a.km + b.km) / 2 && n.next.km - n.km <= n.nextStop.km - n.km);
}

// Coach order and platforms, the same groups as the app (test/coach_test.dart).
const rk = readRake({ coaches: [{ name: 'ENG', cls: 'LOCO', type: 'LOCOMOTIVE' }, { name: 'GEN', cls: 'GS', type: 'UNRESERVED' },
  { name: 'S1', cls: 'SL', type: 'RESERVED' }, { name: 'PC', cls: 'PC', type: 'PANTRY' }, { name: 'B1', cls: '3A', type: 'RESERVED' },
  { name: 'C1', cls: 'CC', type: 'RESERVED' }, { name: 'SLRD', cls: 'SLR', type: 'LUGGAGE_BRAKE' }, { name: '' }, 'x'], reversals: ['NDLS', 3] });
assert.deepEqual(rk.coaches.map(c => c.kind), ['engine', 'general', 'sleeper', 'pantry', 'ac', 'chair', 'other']);
assert.deepEqual(rk.reversals, ['NDLS']);
assert.deepEqual(readRake(null), { coaches: [], reversals: [], lhb: false });
assert.deepEqual(readPlatforms({ stops: { NDLS: '3', MTJ: '', AGC: 1 } }), { NDLS: '3' });

// Seat layouts: the same rules as the app (coach_screen_test.dart).
{
  const { seatLayout } = await import('../js/seats.js');
  const sl = seatLayout('SL');
  assert.deepEqual([sl.count, sl.berths, sl.blocks.length], [72, true, 9]);
  assert.deepEqual(sl.blocks[0].main.map(x => x.k), ['LB', 'MB', 'UB', 'LB', 'MB', 'UB']);
  assert.deepEqual(sl.blocks[0].side.map(x => `${x.n}${x.k}`), ['7SL', '8SU']);
  assert.equal(seatLayout('SL', true).count, 80);
  assert.equal(seatLayout('3A', true).count, 72);
  assert.deepEqual(seatLayout('2A').blocks[0].main.map(x => x.k), ['LB', 'UB', 'LB', 'UB']);
  assert.deepEqual([seatLayout('1A').count, seatLayout('1A').blocks.at(-1).main.length], [18, 2]);
  const cc = seatLayout('CC', true);
  assert.deepEqual([cc.count, cc.berths, [...cc.blocks[0].main, ...cc.blocks[0].side].map(x => x.k).join('')], [78, false, 'WMAAW']);
  for (const none of ['GS', 'PC', 'LOCO', 'SLR', null]) assert.equal(seatLayout(none), null);
  const all = sl.blocks.flatMap(b => [...b.main, ...b.side]).map(x => x.n);
  assert.deepEqual(all, Array.from({ length: 72 }, (_, i) => i + 1));
  assert.equal(readRake({ coaches: [], rake: 'LHB' }).lhb, true);
}

// RailCore's line: the stations a train runs through, with booked times,
// and the live times of a run there.
{
  const { readLine, readRun, throughLine, throughProgress } = await import('../js/live.js');
  const line = readLine({ line: [
    { code: 'AAA', km: 0, stops: true },
    { code: 'PSG', name: 'Passing Gate', km: 4.5, day: 1, at: '23:50' },
    { code: 'LBN', name: 'Laban', km: 9, day: 2, at: '00:05' },
    { code: 'BBB', km: 12, stops: true },
  ] });
  assert.deepEqual(line.map(q => [q.code, q.abs ?? null, q.stops]), [['AAA', null, true], ['PSG', 1430, false], ['LBN', 1445, false], ['BBB', null, true]]);
  assert.deepEqual(throughLine(line, 'AAA', 'BBB').map(q => q.code), ['PSG', 'LBN']);
  assert.equal(throughLine(line, 'BBB', 'AAA'), null, 'halts in the wrong order: use our own list');
  assert.equal(throughLine(null, 'AAA', 'BBB'), null);
  assert.equal(readLine({ line: [{ code: 'AAA', stops: true }] }), null, 'no stations run through');
  const pr = throughProgress(throughLine(line, 'AAA', 'BBB'), 0, 12, 6);
  assert.deepEqual(pr.parts, [0.5 + 0.5 * (1.5 / 4.5), 0.5 - 0.5 * (3 / 4.5)]);
  assert.equal(pr.marker, 0, 'the marker goes by the nearer station');
  assert.equal(throughProgress(throughLine(line, 'AAA', 'BBB'), 0, 12, 20).marker, null, 'not in this stretch');
  const run = readRun({ stops: [], passing: [{ code: 'lbn', day: 2, at: '00:12', delayMin: 7, passed: false }, { code: 'PSG', day: 1, at: '23:58', passed: true }] });
  assert.deepEqual(run.passing.get('LBN'), { abs: 1452, delay: 7, passed: false });
  assert.equal(run.passing.get('PSG').passed, true);
  assert.equal(readRun({ stops: [] }).passing.size, 0);
}

console.log('The website reads PNR, fares, the station board and where a train is the same way as the app.');
