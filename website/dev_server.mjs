// Runs the website and the middle server together on this computer, the way
// Vercel will. The key is read from website/.env.local (IRCTC_API_KEY=...),
// a file that is never copied into dist or published.
//
//   node website/dev_server.mjs            then open http://localhost:8090
import { createServer } from 'node:http';
import { readFileSync, existsSync, statSync } from 'node:fs';
import { extname, join, normalize, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const DIST = join(HERE, 'dist');
const PORT = Number(process.env.PORT || 8090);

const envFile = join(HERE, '.env.local');
if (existsSync(envFile)) {
  for (const line of readFileSync(envFile, 'utf8').split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z_]+)\s*=\s*(.*?)\s*$/);
    if (m && !process.env[m[1]]) process.env[m[1]] = m[2].replace(/^["']|["']$/g, '');
  }
}
console.log(process.env.IRCTC_API_KEY ? 'Key found in .env.local.' : 'No key: add IRCTC_API_KEY=... to website/.env.local');

const { GET } = await import('./api/rail.js');
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.json': 'application/json',
  '.png': 'image/png', '.svg': 'image/svg+xml', '.webp': 'image/webp', '.woff2': 'font/woff2', '.apk': 'application/vnd.android.package-archive' };

createServer(async (req, res) => {
  const url = new URL(req.url, `http://localhost:${PORT}`);
  if (url.pathname === '/api/rail') {
    // The app running in Chrome (`flutter run -d chrome`) is on another
    // localhost port; only this computer's own pages may call from elsewhere.
    const origin = req.headers.origin ?? '';
    const local = /^http:\/\/(localhost|127\.0\.0\.1):\d+$/.test(origin) ? { 'Access-Control-Allow-Origin': origin, Vary: 'Origin' } : {};
    if (req.method === 'OPTIONS') { res.writeHead(204, { ...local, 'Access-Control-Allow-Methods': 'GET' }); return res.end(); }
    const began = Date.now();
    const answer = await GET(new Request(url, { headers: { 'x-forwarded-for': req.socket.remoteAddress ?? 'local' } }));
    const body = await answer.text();
    // One line per request, to see what failed. No key, and no full PNR.
    const asked = [...url.searchParams].map(([k, v]) => `${k}=${k === 'pnr' ? '*******' + v.slice(-3) : v}`).join(' ');
    const why = answer.status === 200 ? 'ok' : (body.match(/"error":"(\w+)"/)?.[1] ?? '');
    console.log(`${new Date().toLocaleTimeString('en-IN', { hour12: false })}  ${asked || '(empty)'}  ->  ${answer.status} ${why}  ${Date.now() - began} ms`);
    res.writeHead(answer.status, { ...Object.fromEntries(answer.headers), ...local });
    return res.end(body);
  }
  let file = normalize(join(DIST, decodeURIComponent(url.pathname)));
  if (!file.startsWith(DIST)) { res.writeHead(403); return res.end(); }
  if (existsSync(file) && statSync(file).isDirectory()) file = join(file, 'index.html');
  if (!existsSync(file)) { res.writeHead(404); return res.end('Not found'); }
  res.writeHead(200, { 'Content-Type': TYPES[extname(file)] ?? 'application/octet-stream' });
  res.end(readFileSync(file));
}).listen(PORT, '127.0.0.1', () => console.log(`Rail Mate on http://localhost:${PORT}`));
