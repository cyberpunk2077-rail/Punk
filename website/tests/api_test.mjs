// Checks the middle server (api/rail.js) against a pretend irctc.dev, so no
// credits are used:  node website/tests/api_test.mjs
import assert from 'node:assert/strict';

process.env.IRCTC_API_KEY = 'test-key';
process.env.RAILCORE_API_KEY = 'core-key';
const asked = [];
let reply = () => new Response(JSON.stringify({ success: true, data: { ok: 1 } }), { status: 200 });
globalThis.fetch = async (url, init) => {
  asked.push({ url, key: init.headers['x-api-key'], core: init.headers['X-RailCore-Key'] });
  return reply(url);
};
const { GET } = await import('../api/rail.js');

let ip = 0;
const get = async (query, from = `10.0.0.${++ip}`) => {
  const r = await GET(new Request(`http://x/api/rail?${query}`, { headers: { 'x-forwarded-for': from } }));
  return { status: r.status, body: await r.json(), cache: r.headers.get('cache-control') };
};

// India's date, as the server checks a run's start date by it.
const indiaDay = n => new Date(Date.now() + 5.5 * 3600000 + n * 86400000).toISOString().slice(0, 10);

// Only the four questions, with checked inputs, reach irctc.dev.
for (const bad of ['', 'kind=live&no=12951', 'kind=train&no=12951', `kind=train&no=12951&date=${indiaDay(-6)}`,
  `kind=train&no=12951&date=${indiaDay(2)}`, 'kind=train&no=12951&date=21-12-2026', `kind=train&no=1295x&date=${indiaDay(0)}`, 'kind=station&code=N1', 'kind=station&code=NDLS&hours=3',
  'kind=pnr&pnr=123', 'kind=fare&no=12951&from=NDLS', 'kind=fare&no=12951&from=NDLS&to=NDLS',
  'kind=fare&no=12951&from=NDLS&to=MMCT&quota=XX', 'kind=station&code=../../x', 'kind=coach', 'kind=coach&no=12x',
  'kind=platforms&no=../1']) {
  assert.equal((await get(bad)).status, 400, bad);
}
assert.equal(asked.length, 0, 'bad questions never reach irctc.dev');

let r = await get('kind=station&code=ndls&hours=4');
assert.equal(r.status, 200);
assert.deepEqual(r.body, { ok: 1 });
assert.equal(asked.at(-1).url, 'https://api.irctc.dev/api/v1/live/station/NDLS?hours=4');
assert.equal(asked.at(-1).key, 'test-key');
assert.match(r.cache, /public/);

r = await get('kind=pnr&pnr=226-524-8473');
assert.equal(asked.at(-1).url, 'https://api.irctc.dev/api/v1/pnr/2265248473');
assert.equal(r.cache, 'no-store', 'a PNR is never kept in a shared cache');

// Where a train is: RailCore first, made into the app's shape, with exact distances.
{
  const was = reply;
  const at = h => `${indiaDay(-1)}T${h}:00.000+05:30`;
  reply = url => url.startsWith('https://ir.railcore.tech') ? new Response(JSON.stringify({ success: true, data: {
    train_number: '12626', journey_date: indiaDay(-1), status: 'RUNNING', delay_minutes: 9,
    current_station_code: 'PSG', current_station_name: 'Passing Gate', approaching_station_code: 'NXT', approaching_station_name: 'Next Halt Road',
    distance_covered_km: 120.4, distance_from_current_station_km: 1.4, distance_to_approaching_station_km: 3.25,
    last_reported_at: at('21:05'), next_stop: { station_code: 'BIG', station_name: 'Big Junction' },
    stations: [
      { station_code: 'AAA', station_name: 'First', stop_type: 'ORIGIN', etd: at('20:19'), actual_departure: at('20:19'), has_departed: true, has_arrived: true, distance_km: 0, delay_departure_minutes: 9, platform_number: '3' },
      { station_code: 'PSG', station_name: 'Passing Gate', stop_type: 'PASSING', distance_km: 119, has_arrived: true, has_departed: true, eta: at('21:02'), actual_arrival: at('21:03'), delay_arrival_minutes: 10 },
      { station_code: 'NXT', station_name: 'Next Halt Road', stop_type: 'PASSING', distance_km: 123.65, eta: at('21:09'), delay_arrival_minutes: 9 },
      { station_code: 'NOT', station_name: 'Untimed', stop_type: 'PASSING', distance_km: 150 },
      { station_code: 'BIG', station_name: 'Big Junction', stop_type: 'HALT', eta: at('23:58'), etd: `${indiaDay(0)}T00:03:00.000+05:30`, distance_km: 200, delay_arrival_minutes: 8, delay_departure_minutes: 8 },
      { station_code: 'END', station_name: 'Last', stop_type: 'DESTINATION', eta: `${indiaDay(0)}T06:00:00.000+05:30`, distance_km: 400, delay_arrival_minutes: 0 },
    ],
  } }), { status: 200 }) : was(url);
  r = await get(`kind=train&no=12626&date=${indiaDay(-1)}`);
  assert.equal(r.status, 200);
  assert.equal(asked.at(-1).url, `https://ir.railcore.tech/v1/trains/12626/live?date=${indiaDay(-1)}`);
  assert.match(r.cache, /public/, 'where a train is, is the same for everyone');
  assert.match(r.cache, /s-maxage=120/, 'shared for two minutes to save requests');
  const b = r.body;
  assert.deepEqual([b.currentLocation, b.locationStatus, b.currentDelayMin, b.source], ['Passing Gate', 'departed from', 9, 'railcore']);
  assert.equal(b.lastUpdated, `${+indiaDay(-1).slice(8)} ${['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][+indiaDay(-1).slice(5, 7) - 1]} ${indiaDay(-1).slice(0, 4)} 21:05`);
  assert.deepEqual(b.stops.map(x => [x.stationCode, x.day, x.arrives, x.departs, x.status, x.platform]), [
    ['AAA', 1, null, '20:19', 'passed', '3'],
    ['BIG', 1, '23:58', '00:03', 'upcoming', null],
    ['END', 2, '06:00', null, 'upcoming', null],
  ], 'halts only, with the day of each time');
  assert.deepEqual(b.passing, [
    { code: 'PSG', day: 1, at: '21:03', delayMin: 10, passed: true },
    { code: 'NXT', day: 1, at: '21:09', delayMin: 9, passed: false },
  ], 'stations it runs through, with actual or expected times; untimed ones left out');
  assert.deepEqual(b.position, {
    km: 120.4, lat: null, lng: null,
    last: { code: 'PSG', name: 'Passing Gate', km: 119, stops: false, away: 1.4 },
    next: { code: 'NXT', name: 'Next Halt Road', km: 123.65, stops: false, away: 3.3 },
    nextStop: { code: 'BIG', name: 'Big Junction', km: 200, stops: true, away: 79.6 },
  });

  // RailCore out of requests: irctc.dev answers instead.
  reply = url => url.startsWith('https://ir.railcore.tech')
    ? new Response(JSON.stringify({ success: false, error: { code: 'CREDITS_EXHAUSTED' } }), { status: 402 }) : was(url);
  r = await get(`kind=train&no=2626&date=${indiaDay(0)}`);
  assert.equal(r.status, 200);
  assert.deepEqual(asked.slice(-2).map(a => a.url), [
    `https://ir.railcore.tech/v1/trains/02626/live?date=${indiaDay(0)}`,
    `https://api.irctc.dev/api/v1/live/02626?date=${indiaDay(0)}`,
  ]);
  assert.match(r.cache, /s-maxage=60/);
  reply = was;
}

await get('kind=fare&no=2951&from=ndls&to=mmct');
assert.equal(asked.at(-1).url, 'https://api.irctc.dev/api/v1/trains/02951/fare?from=NDLS&to=MMCT&class=all&quota=GN');

// Coach order and platforms come from RailCore, with its own key, cut down
// to what the pages show. Made-up answers in RailCore's shape.
const was = reply;
reply = url => new Response(JSON.stringify({ success: true, data: url.endsWith('/coach-position') ? {
  train_name: 'Test Express', formation: 'ENG-GEN-S1-B1',
  reversal_stations: [{ station_code: 'ERS', station_name: 'Ernakulam' }],
  coach_position: [
    { sequence: 3, coach_name: 'S1', class_code: 'SL', class_name: 'Sleeper', coach_type: 'RESERVED', position_from_engine: 3 },
    { sequence: 1, coach_name: 'ENG', class_code: 'LOCO', coach_type: 'LOCOMOTIVE', position_from_engine: 1, is_locomotive: true },
    { sequence: 2, coach_name: 'GEN', class_code: 'GS', coach_type: 'UNRESERVED', position_from_engine: 2 },
    { sequence: 4, coach_name: 'B1', class_code: '3A', coach_type: 'RESERVED', position_from_engine: 4 },
  ],
} : {
  stops: [
    { station_code: 'NDLS', platform_number: '3', stop_type: 'ORIGIN' },
    { station_code: 'MTJ', platform_number: '1', stop_type: 'HALT' },
    { station_code: 'XYZ', stop_type: 'HALT' },
    { station_code: 'PAS', station_name: 'Passing Gate', platform_number: '2', stop_type: 'PASSING', arrival_time: '20:31', departure_time: '20:31', day: 1, distance_km: 12.4 },
  ],
} }), { status: 200 });
r = await get('kind=coach&no=2626');
assert.equal(asked.at(-1).url, 'https://ir.railcore.tech/v1/trains/02626/coach-position');
assert.deepEqual([asked.at(-1).core, asked.at(-1).key], ['core-key', undefined], 'each service gets only its own key');
assert.deepEqual(r.body, {
  coaches: [
    { name: 'ENG', cls: 'LOCO', type: 'LOCOMOTIVE' }, { name: 'GEN', cls: 'GS', type: 'UNRESERVED' },
    { name: 'S1', cls: 'SL', type: 'RESERVED' }, { name: 'B1', cls: '3A', type: 'RESERVED' },
  ],
  reversals: ['ERS'],
});
assert.match(r.cache, /s-maxage=604800/, 'kept a week, inside RailCore\'s 30 days');
r = await get('kind=platforms&no=12626');
assert.equal(asked.at(-1).url, 'https://ir.railcore.tech/v1/trains/12626/schedule?include_intermediate=true');
assert.deepEqual(r.body.stops, { NDLS: '3', MTJ: '1' }, 'halts with a platform only');
assert.deepEqual(r.body.line, [
  { code: 'NDLS', km: null, stops: true }, { code: 'MTJ', km: null, stops: true }, { code: 'XYZ', km: null, stops: true },
  { code: 'PAS', name: 'Passing Gate', km: 12.4, day: 1, at: '20:31' },
], 'the line in order, with booked times where it runs through');
reply = () => new Response(JSON.stringify({ success: true, data: { coach_position: [] } }), { status: 200 });
r = await get('kind=coach&no=11111');
assert.deepEqual([r.status, r.body], [404, { error: 'not_found' }], 'an empty coach list is "not found"');
reply = () => new Response(JSON.stringify({ success: false, error: { code: 'CREDITS_EXHAUSTED' } }), { status: 402 });
r = await get('kind=coach&no=11112');
assert.deepEqual([r.status, r.body], [402, { error: 'no_credits' }]);
reply = was;

// The same question again is answered from memory.
const before = asked.length;
await get('kind=station&code=NDLS&hours=4');
assert.equal(asked.length, before, 'reused, no new call');

// irctc.dev failures turn into short reasons; the key never leaks.
for (const [status, why] of [[402, 'no_credits'], [429, 'busy'], [404, 'not_found'], [500, 'unavailable']]) {
  reply = () => new Response(JSON.stringify({ success: false, error: 'detail test-key' }), { status });
  r = await get(`kind=pnr&pnr=${1000000000 + status}`);
  assert.equal(r.status, status);
  assert.deepEqual(r.body, { error: why });
}
reply = () => { throw new Error('offline'); };
r = await get('kind=pnr&pnr=1999999999');
assert.deepEqual([r.status, r.body], [504, { error: 'unavailable' }]);

// One visitor asking too often is slowed down.
reply = () => new Response(JSON.stringify({ success: true, data: {} }), { status: 200 });
const codes = [];
for (let i = 0; i < 25; i++) codes.push((await get(`kind=pnr&pnr=${3000000000 + i}`, '9.9.9.9')).status);
assert.equal(codes.filter(c => c === 429).length, 5);

// No key set: a clear "unavailable", no call.
process.env.IRCTC_API_KEY = '';
const n = asked.length;
r = await get('kind=pnr&pnr=4000000000');
assert.deepEqual([r.status, r.body, asked.length], [503, { error: 'unavailable' }, n]);

console.log('The middle server checks inputs, saves credits and keeps the key secret.');
