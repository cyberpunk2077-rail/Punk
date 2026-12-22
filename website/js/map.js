// The live map, as in rail_pulse/lib/screens/train_map_screen.dart: the train's
// real track, its stops and where it should be now. Map pictures come from
// Esri and OpenRailwayMap; the map itself is Leaflet (js/leaflet).
import { activeDay, clock, estimate, nowIST, parseDay } from './rail.js';
import { $, $$, empty, esc, icon, link, load } from './ui.js';

// Stations whose code changed: the track may be listed under the other one.
const OTHER = { ALD: 'PRYJ', PRYJ: 'ALD', MGS: 'DDU', DDU: 'MGS', BCT: 'MMCT', MMCT: 'BCT', JHS: 'VGLJ', VGLJ: 'JHS', HBJ: 'RKMP', RKMP: 'HBJ' };
const ESRI = 'https://server.arcgisonline.com/ArcGIS/rest/services/';
const RAIL = 'Rail layer &copy; <a href="https://www.openrailwaymap.org/">OpenRailwayMap</a> (CC BY-SA), &copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>';

function leaflet() {
  document.head.append(Object.assign(document.createElement('link'), { rel: 'stylesheet', href: 'js/leaflet/leaflet.css' }));
  return new Promise((done, fail) => document.head.append(
    Object.assign(document.createElement('script'), { src: 'js/leaflet/leaflet.js', onload: () => done(window.L), onerror: fail })));
}

/** The track between two stops as [[lat, lng], …], or a straight line. */
function segment(tracks, a, b) {
  const find = (x, y) => {
    const flat = x !== y && tracks[x < y ? `${x}>${y}` : `${y}>${x}`];
    if (!flat || flat.length < 4) return null;
    const line = [];
    for (let i = 0; i < flat.length; i += 2) line.push([flat[i], flat[i + 1]]);
    return x < y ? line : line.reverse();
  };
  return find(a.code, b.code) ?? find(OTHER[a.code] ?? a.code, OTHER[b.code] ?? b.code) ?? [a.at, b.at];
}

/** Cuts a line at `part` of its length: [passed, upcoming]. */
function cut(line, part) {
  const lengths = line.slice(1).map((p, i) => Math.hypot(p[0] - line[i][0], p[1] - line[i][1]));
  let left = lengths.reduce((a, b) => a + b, 0) * part;
  for (let i = 0; i < lengths.length; i++) {
    if (left <= lengths[i]) {
      const f = lengths[i] ? left / lengths[i] : 0, a = line[i], b = line[i + 1];
      const mid = [a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f];
      return [[...line.slice(0, i + 1), mid], [mid, ...line.slice(i + 1)]];
    }
    left -= lengths[i];
  }
  return [line, [line.at(-1)]];
}

export async function map(rail, main, query) {
  const x = rail.train(query.get('no'));
  if (!x) { location.replace('./'); return; }
  const day = parseDay(query.get('day')) ?? activeDay(x, nowIST()), delay = parseInt(query.get('delay')) || 0;
  const places = x.stops.map((s, i) => ({ i, code: s.code, s: rail.station(s.code) }))
    .filter(p => p.s?.lat != null).map(p => ({ i: p.i, code: p.code, at: [p.s.lat, p.s.lng] }));
  document.title = `${x.number} · Live Map | Rail Mate`;
  const head = `<div class="bar"><div class="frame full"><button class="ib" type="button" data-back aria-label="Back">${icon('back', 'flip')}</button>
    <div class="ttl"><h1>${x.number} · Live Map</h1></div></div></div>`;
  if (places.length < 2) {
    main.innerHTML = head + empty('maplive', 'Map unavailable', 'Not enough stations on this route have GPS coordinates yet.');
    return;
  }

  const layers = [['standard', 'Rail Tracks', 'trainline'], ['maxspeed', 'Max Speed', 'speed'], ['signals', 'Signals', 'signal'], ['', 'Base Map', 'maplive']];
  main.innerHTML = `${head}<div class="mapbox"><div id="mapview"></div>
    <div class="chips maptop"><button type="button" class="chip" id="satellite" aria-pressed="false">${icon('satellite')}Satellite</button>
      ${layers.map(([v, text, i]) => `<button type="button" class="chip" data-layer="${v}" aria-pressed="${v === 'standard'}">${icon(i)}${text}</button>`).join('')}</div>
    <div class="mapside"><button type="button" class="fab" id="centre" aria-label="Center on train" title="Center on train">${icon('locate')}</button>
      <button type="button" class="fab" id="whole" aria-label="Fit full route" title="Fit full route">${icon('fit')}</button></div>
    <div class="card mapcard" id="card"></div></div>`;
  document.body.classList.add('mapping');

  const [L, tracks, border] = await Promise.all([leaflet(), load('tracks').catch(() => ({})), load('india_boundary').catch(() => [])]);
  const view = L.map('mapview', { zoomControl: false, minZoom: 4, maxZoom: 18, zoomSnap: .25 });
  view.attributionControl.setPosition('topright').setPrefix('');
  const done = x.type === 'Vande Bharat' ? '#e65100' : '#c2410c', ahead = '#7b1fa2';

  let ground, rails, satellite = false, layer = 'standard';
  const outline = L.layerGroup().addTo(view);
  function tiles() {
    ground?.remove();
    if (rails) rails.remove();
    ground = L.tileLayer(`${ESRI}${satellite ? 'World_Imagery' : 'World_Terrain_Base'}/MapServer/tile/{z}/{y}/{x}`,
      { maxZoom: 18, maxNativeZoom: satellite ? 18 : 13, attribution: '&copy; Esri', zIndex: 1 }).addTo(view);
    rails = layer && L.tileLayer(`https://tiles.openrailwaymap.org/${layer}/{z}/{x}/{y}.png`, { maxZoom: 18, opacity: .9, attribution: RAIL, zIndex: 2 }).addTo(view);
    outline.clearLayers();
    for (const ring of border) {
      const line = [];
      for (let i = 0; i < ring.length; i += 2) line.push([ring[i], ring[i + 1]]);
      L.polygon(line, { color: satellite ? '#fff' : '#263238', weight: 2, fillColor: '#1565c0', fillOpacity: satellite ? 0 : .04, interactive: false }).addTo(outline).bringToBack();
    }
  }

  const segments = places.slice(1).map((b, k) => segment(tracks, places[k], b)), real = segments.filter(s => s.length > 2).length;
  const whole = () => view.fitBounds(L.latLngBounds(places.map(p => p.at)), { paddingTopLeft: [40, 80], paddingBottomRight: [40, 140] });
  whole();
  tiles();
  $('#satellite').onclick = e => { satellite = !satellite; e.currentTarget.setAttribute('aria-pressed', satellite); tiles(); };
  $$('[data-layer]').forEach(b => b.onclick = () => {
    layer = b.dataset.layer;
    $$('[data-layer]').forEach(o => o.setAttribute('aria-pressed', o === b));
    tiles();
  });

  const drawn = L.layerGroup().addTo(view);
  let trainAt, chosen = null;
  const centre = () => view.setView(trainAt, view.getZoom() < 8 ? 9 : view.getZoom());

  function show() {
    const p = estimate(x, day, nowIST(), delay), gone = [], still = [];
    trainAt = p.state === 'notStarted' ? places[0].at : places.at(-1).at;
    segments.forEach((line, k) => {
      const a = places[k].i, b = places[k + 1].i;
      if (p.state === 'notStarted') still.push(line);
      else if (p.state === 'arrived' || b <= p.last) gone.push(line);
      else if (a <= p.last) {
        // The train is on this piece, or waits at a station inside it.
        const [before, after] = cut(line, Math.min(1, (p.last - a + p.part) / (b - a)));
        trainAt = after[0]; gone.push(before); still.push(after);
      } else still.push(line);
    });
    drawn.clearLayers();
    L.polyline(still, { color: ahead, weight: 4.2, opacity: .85, interactive: false }).addTo(drawn);
    L.polyline(gone, { color: done, weight: 5.2, interactive: false }).addTo(drawn);
    for (const q of places) {
      const passed = q.i <= p.last && p.state !== 'notStarted', end = q.i === 0 || q.i === x.stops.length - 1;
      L.circleMarker(q.at, { radius: end ? 8.5 : 6, weight: end ? 3 : 2.2, color: passed ? '#fff' : ahead, fillColor: passed ? done : '#fff', fillOpacity: 1, bubblingMouseEvents: false })
        .on('click', () => { chosen = x.stops[q.i]; card(p); }).addTo(drawn);
    }
    L.marker(trainAt, { icon: L.divIcon({ className: 'onmap', html: `<span style="--m:${done}">${icon('train')}</span>`, iconSize: [44, 44] }), zIndexOffset: 1000, title: x.number })
      .on('click', centre).addTo(drawn);
    card(p);
  }

  function card(p) {
    const c = code => rail.stationName(code), s = chosen, last = x.stops[p.last];
    const headline = {
      notStarted: () => `Starts at ${c(x.origin.code)}`, arrived: () => `Arrived at ${c(x.end.code)}`,
      atStation: () => `At ${c(last.code)}`, running: () => `Between ${c(last.code)} & ${c(x.stops[p.next].code)}`,
    }[p.state]();
    $('#card').innerHTML = `${s ? `<div class="line"><a class="sname" href="${link('station', { code: s.code })}">${esc(c(s.code))} (${s.code})</a>
        <button class="ib" type="button" id="unpick" aria-label="Close">${icon('close')}</button></div>
      <p class="small soft">Arr ${s.arr == null ? 'Start' : clock(s.at)}&ensp;·&ensp;Dep ${s.dep == null ? 'End' : clock(s.off)}&ensp;·&ensp;${s.km} km${s.halt > 0 ? `&ensp;·&ensp;${s.halt}m halt` : ''}</p><hr>` : ''}
      <div class="line"><i class="spot" style="background:${done}"></i><b class="grow">${esc(headline)}</b>
        <span class="tag ${delay > 0 ? 'redtag' : 'greentag'}">${delay === 0 ? 'On time' : delay > 0 ? `+${delay}m late` : `${-delay}m early`}</span></div>
      <p class="tiny soft">Survey of India boundary · ${real ? `Real track (${real}/${segments.length})` : 'Estimated position'}</p>`;
    if (s) $('#unpick').onclick = () => { chosen = null; card(p); };
  }

  view.on('click', () => { if (chosen) { chosen = null; show(); } });
  $('#centre').onclick = centre;
  $('#whole').onclick = whole;
  show();
  setInterval(show, 30000);
}
