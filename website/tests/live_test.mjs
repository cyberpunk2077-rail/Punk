// The website reads live answers the same way as the app (live_api_test.dart):
//   node website/tests/live_test.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const { readBoard, readFare, readPnr, rupees, seatState } = await import('../js/live.js');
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
  const { readRun, placeOnRoute, fitDelay, updatedText } = await import('../js/live.js');
  const { buildRail, estimate, parseDay } = await import('../js/rail.js');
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
}

console.log('The website reads PNR, fares, the station board and where a train is the same way as the app.');
