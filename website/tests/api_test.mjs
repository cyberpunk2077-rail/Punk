// Checks the middle server (api/rail.js) against a pretend irctc.dev, so no
// credits are used:  node website/tests/api_test.mjs
import assert from 'node:assert/strict';

process.env.IRCTC_API_KEY = 'test-key';
const asked = [];
let reply = () => new Response(JSON.stringify({ success: true, data: { ok: 1 } }), { status: 200 });
globalThis.fetch = async (url, init) => { asked.push({ url, key: init.headers['x-api-key'] }); return reply(url); };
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
  'kind=fare&no=12951&from=NDLS&to=MMCT&quota=XX', 'kind=station&code=../../x']) {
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

r = await get(`kind=train&no=12626&date=${indiaDay(-1)}`);
assert.equal(r.status, 200);
assert.equal(asked.at(-1).url, `https://api.irctc.dev/api/v1/live/12626?date=${indiaDay(-1)}`);
assert.match(r.cache, /public/, 'where a train is, is the same for everyone');
await get(`kind=train&no=2626&date=${indiaDay(0)}`);
assert.equal(asked.at(-1).url, `https://api.irctc.dev/api/v1/live/02626?date=${indiaDay(0)}`);

await get('kind=fare&no=2951&from=ndls&to=mmct');
assert.equal(asked.at(-1).url, 'https://api.irctc.dev/api/v1/trains/02951/fare?from=NDLS&to=MMCT&class=all&quota=GN');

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
