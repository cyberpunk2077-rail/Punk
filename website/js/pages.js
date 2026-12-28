// Draws every page except the home page. Each one shows what the screen of the
// same name shows in the app (rail_pulse/lib/screens).
import { activeDay, clock, estimate, length, nearbyOnRoute, nowIST, parseDay, passing, routePoints, today } from './rail.js';
import { KINDS as SEAT_KINDS, seatLayout } from './seats.js';
import { LiveError, OFFICIAL_PNR, fitDelay, live as liveData, liveReady, matchStops, placeOnRoute, rupees, throughLine, throughProgress, updatedText } from './live.js';
import { $, $$, LANGUAGES, addRecent, alarms, applyTheme, closeButton, draw, empty, esc, favourites, icon, isoDay, lang, link, load, loadDelays,
  loadRail, longDate, pickFrom, popup, recents, runDays, searchBox, shortDate, store, t, toast, toggleFavourite, translatePage, weekdayName } from './ui.js';

const main = $('#page'), query = new URLSearchParams(location.search), pageName = document.documentElement.dataset.page;
let rail;

// ---------- Pieces used on more than one page ----------
const COLOURS = { Rajdhani: 'C62828', Shatabdi: '1565C0', 'Jan Shatabdi': '1565C0', Gatimaan: '1565C0', 'Vande Bharat': 'E65100', Duronto: '00695C',
  Superfast: '5E35B1', Express: '0E7C66', Mail: '283593', Passenger: '546E7A', MEMU: '558B2F', DEMU: '558B2F', Suburban: '00838F',
  'Garib Rath': 'AD5700', Special: 'AD1457', 'Sampark Kranti': 'D84315', 'Double Decker': 'D84315', Heritage: '8D6E63' };

/** A colour, and its lighter form for the dark theme. */
function tone(hex) {
  if (!hex) return '';
  const [r, g, b] = [0, 2, 4].map(i => parseInt(hex.slice(i, i + 2), 16) / 255), max = Math.max(r, g, b), min = Math.min(r, g, b), d = max - min;
  const hue = !d ? 0 : max === r ? ((g - b) / d + 6) % 6 : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
  const sat = !d ? 0 : d / (1 - Math.abs(max + min - 1));
  return `style="--c:#${hex};--cd:hsl(${Math.round(hue * 60)} ${Math.round(sat * 85)}% 72%)"`;
}
const badge = type => `<span class="badge tone" ${tone(COLOURS[type])}>${esc(type)}</span>`;
const special = x => x.type === 'Vande Bharat' ? ' vb' : x.isRajdhani ? ' rj' : '';
const name = code => esc(rail.stationName(code));
const trainLink = x => link('train', { no: x.number });
const progress = (km, total) => `<span class="progress"><i style="width:${Math.min(100, km / Math.max(1, total) * 100).toFixed(1)}%"></i></span>`;
const backButton = () => `<button class="ib" type="button" data-back aria-label="Back">${icon('back', 'flip')}</button>`;
const section = (title, end = '') => `<div class="section"><h2>${title}</h2>${end}</div>`;
const next = () => icon('next', 'flip grey');

function bar(title, { sub = '', actions = '', back = true } = {}) {
  document.title = `${title} | Rail Mate`;
  return `<div class="bar"><div class="frame">${back ? backButton() : ''}<div class="ttl"><h1>${esc(title)}</h1>${sub && `<p>${esc(sub)}</p>`}</div>${actions}</div></div>`;
}
document.addEventListener('click', e => {
  if (!e.target.closest('[data-back]')) return;
  if (history.length > 1 && document.referrer.startsWith(location.origin)) history.back();
  else location.href = './';
});

function trainCard(x, { from = x.origin, to = x.end, notes = [], plain = false } = {}) {
  const shift = Math.floor(to.at / 1440) - Math.floor(from.off / 1440);
  const classes = x.classes.map(c => `<span>${esc(c)}</span>`).join('');
  const inside = `${notes.map(n => `<div class="note">${icon('near')}${esc(n)}</div>`).join('')}
    <div class="top"><b class="no">${x.number}</b><span class="name">${esc(rail.trainName(x))}</span>${badge(x.type)}</div>
    <div class="trip">
      <div><strong>${clock(from.off)}</strong><b>${from.code}</b><small>${name(from.code)}</small></div>
      <div class="way"><span>${length(to.at - from.off)}</span><div>${icon('train')}</div><span dir="ltr">${to.km - from.km} km</span></div>
      <div class="end"><strong>${clock(to.at)}${shift > 0 ? ` +${shift}` : ''}</strong><b>${to.code}</b><small>${name(to.code)}</small></div>
    </div>
    <div class="foot">${icon('repeat')}<span class="rundays">${esc(runDays(x))}</span>
      <span class="classes${x.classesUsual ? ' usual' : ''}"${x.classesUsual ? ` title="${esc(t('classes_usual'))}"` : ''}>${x.classesUsual && classes ? '≈' : ''}${classes}</span></div>`;
  return plain ? `<div class="card train${special(x)}">${inside}</div>` : `<a class="card train${special(x)}" href="${trainLink(x)}">${inside}</a>`;
}
const pickTrain = title => pickFrom(title, t('train_search'), q => rail.searchTrains(q), x =>
  `<span class="disc tone" ${tone(COLOURS[x.type])}>${icon('train')}</span><span class="txt"><b>${x.number}&ensp;${esc(rail.trainName(x))}</b>
    <small>${x.origin.code} → ${x.end.code} · ${esc(runDays(x))}</small></span>`);

/** Shows a message instead of the page when the address names nothing we know. */
function missing(title) {
  main.innerHTML = bar(title) + `<div class="frame">${empty('none', title)}<p class="mid"><a class="btn" href="./">${esc(t('nav_home'))}</a></p></div>`;
}

/** Yesterday, Today, Tomorrow, or a short date such as "19 Dec". */
const dayLabel = day => ({ [-1]: t('yesterday'), 0: t('today'), 1: t('tomorrow') })[day - today()] ?? shortDate(day);

/** Asks which day the train left its first station. Null when cancelled. */
function pickDay(x, chosen) {
  const now = today(), days = [[now - 2, 'day_before'], [now - 1, 'yesterday'], [now, 'today'], [now + 1, 'tomorrow']];
  const listed = days.some(d => d[0] === chosen);
  const option = (on, title, sub) => `${icon(on ? 'on' : 'off', on ? 'blue' : 'grey')}<span class="txt"><b>${esc(title)}</b>${sub && `<small>${esc(sub)}</small>`}</span>`;
  return popup('ask', `<h2>${esc(t('which_day', { c: rail.stationName(x.origin.code) }))}</h2>
    ${days.map(([d, key]) => `<button type="button" class="row" data-day="${d}">${option(d === chosen, t(key), longDate(d))}</button>`).join('')}
    <label class="row over">${option(!listed, t('pick_date'), listed ? '' : longDate(chosen))}${icon('calendar', 'blue')}
      <input class="cover" type="date" aria-label="${esc(t('pick_date'))}" min="${isoDay(now - 7)}" max="${isoDay(now + 60)}" value="${isoDay(chosen)}"></label>
    <div class="acts"><button type="button" class="flat" data-close>Cancel</button></div>`, (box, close) => {
    box.addEventListener('click', e => {
      const b = e.target.closest('[data-day]');
      if (b) close(+b.dataset.day);
      else if (e.target.closest('[data-close]')) close();
    });
    $('input', box).onchange = e => { const d = parseDay(e.target.value); if (d != null) close(d); };
  });
}

// ---------- Trains between two stations ----------
function trains() {
  const from = rail.station(query.get('from')), to = rail.station(query.get('to'));
  if (!from || !to || from === to) return missing(t(from && to ? 'same_station' : 'no_stations'));
  const near = store.get('nearby', true);
  let day = query.get('date') === 'any' ? null : parseDay(query.get('date')) ?? today();
  let sort = 'leaves', onlyFrom = null, onlyTo = null, all = [], round = 0;

  const address = (a, b) => link('trains', { from: a.code, to: b.code, date: day == null ? 'any' : isoDay(day) });
  main.innerHTML = `<div class="bar"><div class="frame">${backButton()}<div class="ttl"><h1>${from.code}${icon('arrow', 'flip')}${to.code}</h1></div>
      <button class="ib" type="button" id="reverse" aria-label="${esc(t('return_journey'))}" title="${esc(t('return_journey'))}">${icon('swap')}</button></div></div>
    <div class="frame"><p class="soft route">${name(from.code)} → ${name(to.code)}</p><div id="days"></div><div id="list"></div><div id="more"></div></div>`;
  document.title = `${rail.stationTitle(from)} → ${rail.stationTitle(to)} | Rail Mate`;
  $('#reverse').onclick = () => location.replace(address(to, from));

  function search() {
    history.replaceState(null, '', address(from, to));
    all = rail.between(from, to, day, near);
    days(); list();
    // Journeys with a change take longer to work out: show direct trains first.
    const mine = ++round;
    $('#more').innerHTML = '';
    setTimeout(() => { if (mine === round) changes(); }, 30);
  }

  function days() {
    const now = today(), other = day != null && day !== now && day !== now + 1;
    const chip = (key, value, on) => `<button type="button" class="opt" data-k="${key}" data-day="${value}" aria-pressed="${on}">${esc(t(key))}</button>`;
    draw($('#days'), `<div class="opts">${chip('today', now, day === now)}${chip('tomorrow', now + 1, day === now + 1)}${chip('any_day', 'any', day == null)}
      <label class="opt over${other ? ' on' : ''}">${icon('calendar')}${esc(other ? longDate(day) : t('pick_date'))}
        <input class="cover" type="date" data-k="date" aria-label="${esc(t('pick_date'))}" min="${isoDay(now)}" max="${isoDay(now + 120)}" value="${other ? isoDay(day) : ''}"></label></div>`);
    $$('#days [data-day]').forEach(b => b.onclick = () => { day = b.dataset.day === 'any' ? null : +b.dataset.day; search(); });
    $('#days input').onchange = e => { const d = parseDay(e.target.value); if (d != null) { day = d; search(); } };
  }

  function notesFor(c) {
    const note = (key, stop, picked) => stop.code === picked.code ? [] : [t(key, {
      c: rail.stationName(stop.code), b: rail.stationTitle(picked), km: rail.nearby(picked).find(n => n.station.code === stop.code)?.km ?? '?' })];
    return [...note('from_near', c.from, from), ...note('to_near', c.to, to)];
  }

  function list() {
    // The stations the results use, the picked one first.
    const used = (side, picked) => { const s = new Set(all.map(c => c[side].code)); return [...(s.delete(picked.code) ? [picked.code] : []), ...s]; };
    const fromCodes = used('from', from), toCodes = used('to', to);
    if (!fromCodes.includes(onlyFrom)) onlyFrom = null;
    if (!toCodes.includes(onlyTo)) onlyTo = null;
    const found = all.filter(c => (!onlyFrom || c.from.code === onlyFrom) && (!onlyTo || c.to.code === onlyTo));
    if (sort === 'fast') found.sort((a, b) => a.minutes - b.minutes);
    if (sort === 'arrives') found.sort((a, b) => a.to.at % 1440 - b.to.at % 1440);

    const n = found.length, now = today(), away = found.filter(c => c.from.code !== from.code || c.to.code !== to.code).length;
    const count = (day == null ? t('n_any', { n }) : day === now ? t('n_today', { n }) : day === now + 1 ? t('n_tomorrow', { n }) : t('n_on', { n, date: longDate(day) }))
      + (away ? ` · ${t('n_nearby', { n: away })}` : '');
    const chips = (key, codes, chosen) => codes.length < 2 ? '' : `<div class="chips" data-side="${key}"><b>${esc(t(key))}:</b>${[null, ...codes].map(c =>
      `<button type="button" class="chip" data-k="${key}${c ?? ''}" data-code="${c ?? ''}" aria-pressed="${c === chosen}">${c ? name(c) : esc(t('st_all'))}</button>`).join('')}</div>`;
    const sorts = [['leaves', 'leaves_first'], ['arrives', 'arrives_first'], ['fast', 'fastest_first']];
    const scrolled = $$('#list .chips').map(e => e.scrollLeft);
    draw($('#list'), chips('from', fromCodes, onlyFrom) + chips('to', toCodes, onlyTo)
      + section(esc(count), `<label class="flat over">${icon('sort')}${esc(t('sort'))}<select class="cover" data-k="sort" aria-label="${esc(t('sort'))}">
        ${sorts.map(([v, key]) => `<option value="${v}"${v === sort ? ' selected' : ''}>${esc(t(key))}</option>`).join('')}</select></label>`)
      + (day != null && found.some(c => c.train.days == null) ? `<p class="small soft gap">${esc(t('days_note'))}</p>` : '')
      + (n ? `<div class="cards">${found.map(c => trainCard(c.train, { from: c.from, to: c.to, notes: notesFor(c) })).join('')}</div>` : empty('none', t('no_direct'), t('no_direct_msg'))));
    $$('#list .chips').forEach((e, i) => e.scrollLeft = scrolled[i] ?? 0);
    $('#list select').onchange = e => { sort = e.target.value; list(); };
    $$('#list [data-code]').forEach(b => b.onclick = () => {
      if (b.closest('[data-side]').dataset.side === 'from') onlyFrom = b.dataset.code || null; else onlyTo = b.dataset.code || null;
      list();
    });
  }

  function changes() {
    const found = rail.connecting(from, to, day, near);
    if (found.length) $('#more').innerHTML = `<div class="split" role="separator">${icon('train')}</div>` + section('Connecting trains (up to 3 changes)', `<b class="small blue">${found.length} · fastest first</b>`)
      + `<div class="cards">${found.map(journey).join('')}</div>`;
  }
  function journey(j) {
    const leaves = j.legs[0].from.off % 1440, arrives = leaves + j.total, shift = Math.floor(arrives / 1440), n = j.legs.length - 1;
    return `<div class="card journey"><div class="sum"><span class="tag">${n} ${n === 1 ? 'change' : 'changes'}</span><b>Total ${length(j.total)} · Wait ${length(j.wait)}</b><small>${j.km} km</small></div>
      <p class="small soft">${clock(leaves)} → ${clock(arrives)}${shift ? ` +${shift}` : ''}</p><hr>
      ${j.legs.map((l, i) => `${i ? `<div class="transfer">${icon('change')}<b>Change at ${name(l.from.code)} (${l.from.code})</b><span>${length(l.wait)} wait</span></div>` : ''}
        <a class="leg${l.train.type === 'Vande Bharat' ? ' vb' : ''}" href="${trainLink(l.train)}">
          <span class="top"><b class="no">${l.train.number}</b><span class="name">${esc(rail.trainName(l.train))}</span>${badge(l.train.type)}</span>
          <span class="times"><b>${clock(l.from.off)} ${l.from.code}</b>${icon('arrow', 'flip')}<b>${clock(l.to.at)} ${l.to.code}</b>
            <small>${length(l.to.at - l.from.off)} · ${l.to.km - l.from.km} km</small></span></a>`).join('')}</div>`;
  }
  search();
}

// ---------- One train: where it is now ----------
const delayText = d => d === 0 ? t('on_time') : t(d > 0 ? 'late' : 'early', { t: length(Math.abs(d)) });

/** "BARBATPUR" -> "Barbatpur" */
const titleCase = s => s.toLowerCase().replace(/(^|\s)\S/g, a => a.toUpperCase());

/** Where the train is, in words: a headline and what comes next. [place]: from live data. */
function statusText(x, p, place = null) {
  const last = x.stops[p.last], after = x.stops[p.next], c = code => rail.stationName(code);
  // Live data named a station the train does not stop at: say that instead.
  if (place?.state === 'left' && place.between && p.state === 'running' && after) {
    return [t('run_left', { c: titleCase(place.between) }), t('st_reaching', { c: c(after.code), t: length(p.wait) })];
  }
  switch (p.state) {
    case 'notStarted': return [t('st_yet'), t('st_departs', { c: c(x.origin.code), time: clock(x.origin.off + p.delay) })];
    case 'atStation': return [t('st_at', { c: c(last.code) }), after ? t('st_next', { c: c(after.code), t: length(p.wait) }) : ''];
    case 'running': return [t('st_between', { a: last.code, b: after.code }), t('st_reaching', { c: c(after.code), t: length(p.wait) })];
    default: return [t('st_reached', { c: c(x.end.code) }), t('st_done')];
  }
}

async function train() {
  const x = rail.train(query.get('no'));
  if (!x) return missing(t('no_trains'));
  addRecent(x.number);
  const feed = await loadDelays();
  let day = parseDay(query.get('day')) ?? activeDay(x, nowIST());
  let delay = query.has('delay') ? parseInt(query.get('delay')) || 0 : feed.late(x.number) ?? 0;
  let via = null, fix = null, byGps = false, locating = false;
  // Live running status from irctc.dev, through Rail Mate's server.
  let run = null, place = null, runNote = null, runBusy = false, byHand = false, runStops = new Map(), points = null;
  // Coach order and booked platforms, from RailCore through the same server.
  let rake = null, pfs = {};
  // RailCore's line: the stations it runs through, with booked times.
  let line = null;
  const liveRun = () => byHand ? null : run, livePlace = () => byHand ? null : place;
  const open = new Set(); // pieces of the route showing the stations passed
  const position = () => estimate(x, day, nowIST(), delay);
  const thisRun = page => link(page, { no: x.number, day: isoDay(day), delay: delay || null });
  // Kept in the address, so coming back from the map or alarm shows the same run.
  const remember = () => history.replaceState(null, '', thisRun('train'));

  main.innerHTML = `<div class="bar blue"><div class="frame full"><div class="line">${backButton()}<h1><b>${x.number}</b>&ensp;${esc(rail.trainName(x))}</h1>
      <a class="ib" id="fare" hidden aria-label="${esc(t('fares'))}" title="${esc(t('fares'))}" href="${link('fare', { no: x.number })}">${icon('rupee')}</a><a class="ib" id="map" aria-label="Locate train on map" title="Locate train on map">${icon('maplive')}</a><button class="ib" type="button" id="save"></button></div>
    <div class="btns"><button type="button" class="hb first" id="day"></button>
      <a class="hb" id="alarm">${icon('alarm')}<span>${esc(t('alarm'))}</span></a>
      <button type="button" class="hb" id="coachbtn">${icon('train')}<span>${esc(t('coaches'))}</span></button>
      <button type="button" class="hb" id="share">${icon('share')}<span>${esc(t('share'))}</span></button></div></div></div>
    <div class="frame full panes"><div class="side"><div id="now"></div><p class="small soft est">${esc(t('estimate_note'))}</p></div>
      <div class="mainside">${section(esc(t('route')))}<ol class="card stops" id="stops"></ol><p class="small soft est2">${esc(t('estimate_note'))}</p></div></div>`;
  document.title = `${x.number} ${rail.trainName(x)} | Rail Mate`;
  liveReady().then(ok => { if (ok) $('#fare').hidden = false; });

  const saveButton = () => {
    const on = favourites().includes(x.number), b = $('#save');
    b.innerHTML = icon(on ? 'saved' : 'save');
    b.title = t(on ? 'unsave_train' : 'save_train');
    b.setAttribute('aria-label', b.title);
  };
  const banner = (cls, i, text) => `<div class="banner ${cls}">${icon(i)}<span>${esc(text)}</span></div>`;

  /** Asks where this run is now, for a run on the move or about to start. */
  async function loadRun() {
    if (runBusy || !await liveReady()) return;
    const now = nowIST(), m = now - day * 1440, daysAgo = today() - day;
    if (daysAgo < 0 || daysAgo > 4 || x.stops[0].off - m > 180 || m - (x.end.at + delay) > 360 || run?.finished) return;
    const asked = day;
    runBusy = true;
    try {
      const r = await liveData.train(x.number, isoDay(day));
      if (asked !== day) return;
      run = r; runNote = null;
      place = placeOnRoute(r, x, c => rail.station(c)?.name ?? c);
      runStops = matchStops(r, x, c => rail.station(c)?.name ?? c);
      if (!byHand) { delay = fitDelay(r, place, x, nowIST() - day * 1440); fix = null; byGps = false; remember(); alarms.moveTo(x.number, day, delay); }
      show();
    } catch (e) {
      if (asked !== day || !(e instanceof LiveError)) return;
      runNote = e.problem === 'notFound' ? 'run_none' : e.textKey;
      show();
    } finally { runBusy = false; }
  }

  async function loadExtras() {
    if (!await liveReady()) return;
    liveData.coach(x.number).then(r => { if (r.coaches.length) { rake = r; show(); } }, () => {});
    liveData.platforms(x.number).then(p => { pfs = p; show(); }, () => {});
    liveData.line(x.number).then(l => { if (l) { line = l; show(); } }, () => {});
  }

  /** The coaches in a row from the engine; [sel] is the chosen one, and each can be tapped. */
  function coachStrip(r, sel) {
    const count = r.coaches.filter(c => c.kind !== 'engine' && c.type !== 'POWER_CAR').length;
    const box = (c, i) => {
      const engine = c.kind === 'engine', label = engine ? t('coach_engine') : c.name;
      const cls = !engine && c.cls && c.cls !== c.name ? c.cls : null;
      return `<button type="button" class="coach k-${c.kind}${i === sel ? ' sel' : ''}" data-i="${i}" data-k="coach_${i}" aria-pressed="${i === sel}" title="${esc([label, cls].filter(Boolean).join(' · '))}">${engine ? icon('train') : ''}<b>${esc(label)}</b>${cls && cls !== 'GS' ? `<small>${esc(cls)}</small>` : ''}</button>`;
    };
    return `<div class="card coaches" id="coaches"><p class="ctitle">${icon('train')}<b>${esc(t('coach_position'))}</b><span>${count}</span></p>
      <div class="rake" dir="ltr">${r.coaches.map(box).join('<i></i>')}</div>
      ${r.reversals.length ? `<p class="small rev">${esc(t('coach_reverse', { st: r.reversals.map(c => rail.stationName(c)).join(', ') }))}</p>` : ''}
      <p class="small soft">${esc(t('coach_note'))}</p></div>`;
  }

  /** Where the seats or berths are in coach [c], bay by bay or row by row. */
  function seatMap(c, lhb) {
    const lay = seatLayout(c.cls, lhb);
    const head = `<p class="smtitle"><b>${esc(c.name)}</b>${c.cls && c.cls !== c.name ? `<span>${esc(c.cls)}</span>` : ''}${lay ? `<em>${esc(t(lay.berths ? 'n_berths' : 'n_seats', { n: lay.count }))}</em>` : ''}</p>`;
    if (!lay) return `<div class="card seatmap" id="seatmap" data-k="seat_map_${esc(c.name)}">${head}<p>${esc(t(c.kind === 'general' ? 'coach_general' : 'coach_no_seats'))}</p></div>`;
    const kinds = Object.keys(SEAT_KINDS).filter(k => lay.blocks.some(b => [...b.main, ...b.side].some(s => s.k === k)));
    const chip = s => `<span class="seat s-${s.k}" title="${s.n} · ${esc(t(SEAT_KINDS[s.k]))}"><b>${s.n}</b><small>${s.k}</small></span>`;
    const half = b => lay.berths && b.main.length > 3 ? Math.ceil(b.main.length / 2) : b.main.length;
    const rows = b => { const h = half(b), out = []; for (let i = 0; i < b.main.length; i += h) out.push(b.main.slice(i, i + h)); return out; };
    return `<div class="card seatmap" id="seatmap" data-k="seat_map_${esc(c.name)}">${head}
      <p class="legend">${kinds.map(k => `<span><i class="s-${k}"></i>${esc(t(SEAT_KINDS[k]))}</span>`).join('')}</p>
      <div class="bays${lay.berths ? ' berths' : ''}" dir="ltr">${lay.blocks.map(b => `<div class="bay"><div class="main">${rows(b).map(r => `<div>${r.map(chip).join('')}</div>`).join('')}</div><i class="aisle"></i><div class="side">${b.side.map(chip).join('')}</div></div>`).join('')}</div>
      <p class="small soft">${esc(t('seat_typical'))}</p></div>`;
  }

  /** How far a moving train is from the stations around it. */
  function distances(p) {
    let n;
    const at = liveRun()?.position;
    if (at?.km != null) {
      // Exact, from the live run.
      const pt = (q, side) => q && q.away != null ? { ...q, km: at.km + side * q.away } : null;
      n = { last: pt(at.last, -1), next: pt(at.next, 1), nextStop: pt(at.nextStop, 1), km: at.km };
    } else {
      if (p.state !== 'running') return '';
      points ??= via ? routePoints(x, via, c => rail.station(c)) : null;
      if (!points) return '';
      n = nearbyOnRoute(points, p.km);
    }
    const km = v => v < 1 ? '<1' : `~${Math.round(v)}`;
    // Small stations' names often come in capitals: show them like the rest.
    const nice = s => /[a-z]/.test(s) ? s : titleCase(s);
    // The site's name for a station it knows (in the chosen language), else the live run's.
    const plain = q => rail.station(q.code) ? rail.stationName(q.code) : q.name ?? q.code;
    const named = q => q.stops ? plain(q) : `${nice(plain(q))} (${t('non_stop')})`;
    const line = (k, i, text, strong) => `<p class="dist${strong ? ' strong' : ''}" data-k="${k}">${icon(i)}<span>${esc(text)}</span></p>`;
    return `<div class="dists">${n.last && n.km - n.last.km >= .05 ? line('dist_past', 'history', t('dist_past', { km: km(n.km - n.last.km), st: named(n.last) })) : ''}
      ${n.next && n.next.code !== n.nextStop?.code ? line('dist_to', 'near', t('dist_to', { km: km(n.next.km - n.km), st: named(n.next) })) : ''}
      ${n.nextStop ? line('dist_stop', 'place', t('dist_stop', { km: km(n.nextStop.km - n.km), st: plain(n.nextStop) }), true) : ''}</div>`;
  }

  function statusLabel() {
    const r = liveRun();
    if (!r) return t(fix ? 'gps_estimate' : 'tt_estimate');
    const [, mo, d] = isoDay(today()).split('-').map(Number), upd = updatedText(r, d, mo);
    return [t('run_live'), ...(upd ? [t('updated_at', { t: upd })] : [])].join(' · ');
  }

  function show() {
    const p = position(), [headline, sub] = statusText(x, p, livePlace());
    const km = liveRun()?.position?.km ?? p.km; // exact from the live run when it has it
    // Booked platforms, with the live run's expected ones on top.
    for (const s of liveRun()?.stops ?? []) if (s.code && s.platform) pfs = { ...pfs, [s.code]: s.platform };
    $('#day').innerHTML = `<span>${esc(dayLabel(day))}</span>${icon('drop')}`;
    $('#map').href = thisRun('map');
    $('#alarm').href = thisRun('alarm');
    const notices = rail.data.exceptions.filter(e => rail.train(e.train) === x && today() + e.dayOffset === day);
    draw($('#now'), (feed.cancelled(x.number) ? banner('bad', 'cancel', 'Cancelled in live delay feed.') : '')
      + (x.runsOn(day) ? '' : banner('bad', 'busy', t('not_run', { day: weekdayName(day) })))
      + notices.map(e => banner('warn', 'warn', `${t(KINDS[e.kind][0])}: ${e.detail}${e.demo ? `  ${t('demo_tag')}` : ''}`)).join('')
      + `<div class="status"><div class="line"><span>${icon(liveRun() ? 'sensors' : fix ? 'gps' : 'clock')}${esc(statusLabel())}</span><b class="pillbox">${esc(delayText(delay))}</b></div>
          <h2>${esc(headline)}</h2><p>${esc(sub)}</p>${distances(p)}${progress(km, x.km)}
          <div class="line"><span>${x.origin.code}</span><span dir="ltr">${Math.round(km)} / ${x.km} km</span><span>${x.end.code}</span></div>
          ${fix ? `<p class="small">${esc(t('matched', { km: fix.away.toFixed(1) }))}</p>` : ''}</div>
        ${runNote && !byHand ? `<p class="small soft runnote">${icon('cloudoff')}<span>${esc(t(runNote))}</span></p>` : ''}
        <div class="card late"><span class="stepper"><b>${esc(t('delay'))}</b>
            <button class="ib" type="button" data-k="less" data-late="-5" aria-label="5 minutes less">${icon('minus')}</button><b class="min">${delay >= 0 ? '+' : ''}${delay} min</b>
            <button class="ib" type="button" data-k="plus" data-late="5" aria-label="5 minutes more">${icon('plus')}</button>${byGps ? '<span class="chip">GPS</span>' : liveRun() ? `<span class="chip">${esc(t('live_board'))}</span>` : ''}</span>
          <button class="btn tonal" type="button" data-k="gps" id="gps"${locating ? ' disabled' : ''}>${icon('gps')}${esc(t('on_train'))}</button></div>
        <a class="btn tonal full" data-k="map" href="${thisRun('map')}">${icon('map')}Locate train on map</a>`);
    $$('[data-late]').forEach(b => b.onclick = () => { delay += +b.dataset.late; byGps = false; byHand = true; changed(); });
    $('#gps').onclick = locate;
    draw($('#stops'), x.stops.map((s, i) => stopRow(s, i, p)).join(''));
    $$('[data-open]').forEach(b => b.onclick = () => { const i = +b.dataset.open; if (!open.delete(i)) open.add(i); show(); });
  }

  function stopRow(s, i, p) {
    const after = x.stops[i + 1], timed = after ? throughLine(line, s.code, after.code) : null;
    const through = after ? timed ?? passing(via, s.code, after.code) : [], n = through.length, wide = open.has(i) && n > 0;
    const passed = i < p.last || (i === p.last && p.state !== 'notStarted'), at = p.last === i && p.state === 'atStation';
    const moving = p.state === 'running' && p.last === i, done = i < p.last || p.state === 'arrived';
    const rs = liveRun() ? runStops.get(i) : null; // the run's entry here: actual or expected times
    const track = part => `<span class="track"><i style="height:${(part * 100).toFixed(1)}%"></i></span>`;
    const engine = part => `<span class="engine" style="--at:${(part * 100).toFixed(1)}%">${icon('train')}</span>`;
    const passedBy = (q, k) => {
      const part = (k + 1) / (n + 1), local = done ? 1 : moving ? p.part * n - k : -1, on = local >= 0 && local < 1;
      return `<li class="${local >= 0 ? 'gone' : ''}">${track(Math.min(1, Math.max(0, local)))}<span class="dot"></span>${on ? engine(local) : ''}
        <div class="time"><b>${clock(s.off + Math.round((after.at - s.off) * part) + p.delay)}</b><small>---</small></div>
        <div><b>${esc(q.name)}</b>${on ? '<span class="live">LIVE</span>' : ''}${q.tag ? `<span class="kind">${q.tag}</span>` : ''}
          <small><bdi dir="ltr">${s.km + Math.round((after.km - s.km) * part)} km · ${esc(q.code)}</bdi></small></div></li>`;
    };
    // Our name (in the chosen language), unless it is only in capitals and RailCore spells it properly.
    const viaName = q => { const ours = rail.station(q.code) ? rail.stationName(q.code) : null; return ours && !(/[A-Z]/.test(ours) && !/[a-z]/.test(ours) && q.name) ? ours : q.name ?? q.code; };
    // RailCore's stations: booked times and live ones, like a stop's, and the train placed by its km.
    const kmNow = liveRun()?.position?.km;
    const prog = timed && moving && kmNow != null ? throughProgress(through, s.km, after.km, kmNow) : null;
    const timedBy = (q, k) => {
      const run = liveRun()?.passing?.get(q.code);
      const local = done ? 1 : prog ? prog.parts[k] : moving ? Math.min(1, p.part * n - k) : run?.passed ? 1 : -1;
      const gone = run?.passed || local >= 0.5 || done, on = prog ? prog.marker === k : !prog && moving && local >= 0 && local < 1;
      const times = (k2, cls) => q.abs == null ? `<div class="time${cls}"><b>--:--</b></div>`
        : `<div class="time${cls}"><b>${clock(q.abs)}</b>${liveTime(q.abs, run?.abs, p, k2)}</div>`;
      return `<li class="timed${gone ? ' gone' : ''}" data-k="via_${esc(q.code)}">${track(Math.min(1, Math.max(0, local)))}<span class="dot"></span>${on ? engine(Math.min(1, Math.max(0, local))) : ''}
        ${times('arr', '')}
        <div><b>${esc(viaName(q))}</b>${on ? '<span class="live">LIVE</span>' : ''}
          <small><bdi dir="ltr">${q.km ?? ''}${q.km != null ? ' km · ' : ''}${esc(q.code)}</bdi></small></div>
        ${times('dep', ' dep')}</li>`;
    };
    return `<li class="${passed ? 'gone' : ''}${at ? ' at' : ''}"${i === p.last ? ' id="current"' : ''}><div class="head${wide ? ' wide' : ''}">
        ${after ? track(done || (moving && wide) ? 1 : moving ? p.part : 0) : ''}<span class="dot">${at ? icon('train') : ''}</span>${moving && !wide ? engine(p.part) : ''}
        <div class="stop${n ? '' : ' last'}"><div class="time"><b>${s.arr == null ? esc(t('start')) : clock(s.at)}</b>${s.arr == null ? '' : liveTime(s.at, rs?.arrivesAbs, p, 'arr')}</div>
          <div><a class="sname" href="${link('station', { code: s.code })}">${name(s.code)}</a>
            <p class="facts"><b>${s.code}</b><span dir="ltr">${s.km} km</span><span>${esc(t('day_n', { n: s.day }))}</span>${pfs[s.code] ? `<span class="pf">${esc(t('pf', { n: pfs[s.code] }))}</span>` : ''}${s.halt > 0 ? `<span>${esc(t('halt', { n: s.halt }))}</span>` : ''}</p></div>
          <div class="time dep">${s.dep == null ? `<b class="soft">${esc(t('ends'))}</b>` : `<b>${clock(s.off)}</b>${liveTime(s.off, rs?.departsAbs, p, 'dep')}`}</div></div>
        ${n ? `<button type="button" class="via" data-k="via${i}" data-open="${i}" aria-expanded="${wide}">${icon(wide ? 'up' : 'down')}${n} non-stopping ${n === 1 ? 'station' : 'stations'}</button>` : ''}</div>
      ${wide ? `<ol class="band">${through.map(timed ? timedBy : passedBy).join('')}</ol><div class="tail">${track(done ? 1 : 0)}</div>` : ''}</li>`;
  }

  /** The live time under a booked one: the run's own, else the timetable moved by the delay. Red when late. */
  function liveTime(booked, fromRun, p, k) {
    let at;
    if (fromRun != null) { at = fromRun; while (at - booked > 720) at -= 1440; while (booked - at > 720) at += 1440; }
    else if (p.delay) at = booked + p.delay;
    else return '';
    return `<small class="${at > booked ? 'bad' : 'good'} lt" data-k="live_${k}">${clock(at)}</small>`;
  }

  function changed() { remember(); alarms.moveTo(x.number, day, delay); show(); }
  function locate() {
    if (!navigator.geolocation) return toast(t('loc_off'));
    locating = true; show();
    navigator.geolocation.getCurrentPosition(({ coords }) => {
      locating = false;
      const f = rail.locate(x, day, coords.latitude, coords.longitude, nowIST());
      if (f && f.away <= 25) { fix = f; delay = f.delay; byGps = true; byHand = true; return changed(); }
      toast(f ? t('gps_far', { km: Math.round(f.away) }) : t('gps_nomatch'));
      show();
    }, e => { locating = false; toast(t(e.code === 1 ? 'loc_denied' : 'loc_off')); show(); }, { enableHighAccuracy: true, timeout: 20000 });
  }

  $('#day').onclick = async () => {
    const d = await pickDay(x, day);
    if (d == null || d === day) return;
    // The delay and GPS fix belonged to the other run.
    day = d; delay = 0; fix = null; byGps = false;
    run = null; place = null; runNote = null; byHand = false; runStops = new Map();
    remember(); show(); loadRun();
  };
  $('#save').onclick = () => { toggleFavourite(x.number); saveButton(); };
  // Coaches: the order from the engine, tap one for its seats; the train's facts below.
  $('#coachbtn').onclick = async () => {
    if (!rake && await liveReady()) rake = await liveData.coach(x.number).then(r => r.coaches.length ? r : null, () => null);
    const first = rake ? rake.coaches.findIndex(c => seatLayout(c.cls, rake.lhb)) : -1;
    let sel = first < 0 ? null : first;
    const coaches = () => !rake ? `<p data-k="coach_none">${esc(t('coach_none'))}</p>`
      : `${coachStrip(rake, sel)}<p class="small soft">${esc(t('coach_tap'))}</p>${sel == null ? '' : seatMap(rake.coaches[sel], rake.lhb)}`;
    const facts = [['timer', length(x.minutes)], ['ruler', `${x.km} km`], ...(x.minutes > 0 ? [['speed', t('avg_speed', { n: Math.round(x.km / (x.minutes / 60)) })]] : []), ['pin', t('n_stops', { n: x.stops.length })]];
    popup('sheet', `<div class="sheethead"><h2>${esc(`${x.number} ${t('coaches')}`)}</h2>${closeButton()}</div>
      <div class="coachbox">${coaches()}</div>
      ${section(esc(t('about_train')))}${trainCard(x, { plain: true })}
      <div class="infos">${facts.map(([i, text]) => `<span class="chip">${icon(i)}${esc(text)}</span>`).join('')}</div>
      ${x.classesUsual ? `<p class="small soft">${esc(t('classes_usual'))}</p>` : ''}${x.source ? `<p class="small soft">${esc(t(x.source === 'wikipedia' ? 'info_wiki' : 'info_open'))}</p>` : ''}
      ${x.about ? `${section(esc(t('about')))}<p>${esc(x.about)}</p>` : ''}`, (box, close) => {
      $('[data-close]', box).onclick = () => close();
      const wire = () => $$('[data-i]', box).forEach(b => b.onclick = () => {
        sel = +b.dataset.i;
        const strip = $('.rake', box), left = strip.scrollLeft;
        $('.coachbox', box).innerHTML = coaches();
        $('.rake', box).scrollLeft = left;
        wire();
      });
      wire();
    });
  };
  $('#share').onclick = async () => {
    const [headline, sub] = statusText(x, position(), livePlace());
    const text = [`${x.number} ${rail.trainName(x)}`, `${rail.stationName(x.origin.code)} → ${rail.stationName(x.end.code)}`, `${t('journey_started')}: ${longDate(day)}`,
      `${headline}${sub ? ` · ${sub}` : ''} (${delayText(delay)})`, `${t(liveRun() ? 'run_live' : fix ? 'gps_estimate' : 'tt_estimate')} · Rail Mate`].join('\n');
    if (navigator.share) try { return await navigator.share({ text }); } catch (e) { if (e.name === 'AbortError') return; }
    try { await navigator.clipboard.writeText(text); toast(t('copied')); } catch { toast(text); }
  };

  saveButton();
  show();
  via = await load('passing_stops').catch(() => null);
  show();
  const p = position();
  if (p.state !== 'notStarted' && p.last >= 2) {
    // As in the app: bring the stop the train has just left into view.
    const top = $('#current').getBoundingClientRect().top + scrollY - innerHeight * .3;
    scrollTo({ top, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth' });
  }
  setInterval(show, 30000);
  loadRun();
  loadExtras();
  setInterval(loadRun, 120000);
}

// ---------- Live: trains on the move ----------
function live() {
  const featured = new Set(['Rajdhani', 'Shatabdi', 'Duronto', 'Gatimaan', 'Heritage', 'Garib Rath']);
  const rank = { running: 0, atStation: 1, notStarted: 2, arrived: 3 };
  main.innerHTML = bar(t('live_title'), { back: false }) + `<div class="frame">${searchBox(t('live_hint'))}<p class="count" id="count"></p><div class="cards" id="list"></div></div>`;
  const input = $('.find input');
  input.value = query.get('q') ?? '';
  function show() {
    const q = input.value.trim(), now = nowIST();
    const source = q ? rail.searchTrains(q, 40)
      : [...new Set([...[...favourites(), ...recents()].map(rail.train).filter(Boolean), ...rail.trains.filter(x => featured.has(x.type))])].slice(0, 40);
    const list = source.map(x => [x, estimate(x, activeDay(x, now), now)]).sort((a, b) => rank[a[1].state] - rank[b[1].state]);
    $('#count').textContent = q ? t('n_matching', { n: list.length }) : t('live_featured', { n: rail.trains.length });
    draw($('#list'), list.map(([x, p]) => {
      const last = x.stops[p.last], after = x.stops[p.next], c = code => rail.stationName(code);
      const text = {
        running: () => `${last.code} → ${after.code} · ${t('st_reaching', { c: c(after.code), t: length(p.wait) })}`,
        atStation: () => t('st_at', { c: c(last.code) }),
        notStarted: () => t('st_starts', { c: c(x.origin.code), time: clock(x.origin.off) }),
        arrived: () => t('st_reached', { c: c(x.end.code) }),
      }[p.state]();
      return `<a class="card tile" data-k="${x.number}" href="${trainLink(x)}"><span class="pulse${rank[p.state] < 2 ? ' on' : ''}">${icon('train')}</span>
        <span class="txt"><span class="one"><b>${x.number}</b>${esc(rail.trainName(x))}</span><small>${esc(text)}</small>${progress(p.km, x.km)}</span>${next()}</a>`;
    }).join('') || empty('trainline', t('no_trains')));
  }
  input.oninput = () => { history.replaceState(null, '', link('live', { q: input.value.trim() })); show(); };
  show();
  setInterval(show, 30000);
}

// ---------- Stations ----------
function stations() {
  main.innerHTML = bar(t('station_tt')) + `<div class="frame">${searchBox(t('station_hint'))}<p class="count" id="count"></p><div class="cards" id="list"></div></div>`;
  const input = $('.find input');
  input.value = query.get('q') ?? '';
  const show = () => {
    const q = input.value.trim();
    $('#count').textContent = q ? '' : t('busiest', { n: rail.stations.length });
    $('#list').innerHTML = rail.searchStations(q).map(s => `<a class="card tile" href="${link('station', { code: s.code })}"><span class="disc code">${esc(s.code)}</span>
      <span class="txt"><b>${esc(rail.stationTitle(s))}</b><small>${esc([s.state, t('n_trains', { n: s.calls.length })].filter(Boolean).join(' · '))}</small></span>${next()}</a>`).join('')
      || empty('none', t('no_stations'));
  };
  input.oninput = () => { history.replaceState(null, '', link('stations', { q: input.value.trim() })); show(); };
  show();
}

function station() {
  const s = rail.station(query.get('code'));
  if (!s) return missing(t('no_stations'));
  const all = rail.timetable(s);
  let hours = query.get('hours') === 'all' ? null : +query.get('hours') || 8;
  let showLive = false, stopLive = null;
  main.innerHTML = bar(rail.stationTitle(s), { sub: [s.code, s.state].filter(Boolean).join(' · ') }) + `<div class="frame"><div id="mode"></div><div id="hours"></div><div id="list"></div></div>`;
  const row = ({ train: x, stop: c }) => {
    const toward = c.dep == null ? t('from_c', { c: rail.stationName(x.origin.code) }) : t('to_c', { c: rail.stationName(x.end.code) });
    return `<a class="row" data-k="${x.number}" href="${trainLink(x)}"><span class="time"><b>${c.arr == null ? '--' : clock(c.at)}</b><small>${c.dep == null ? '--' : clock(c.off)}</small></span>
      <span class="txt"><span class="one"><b class="blue">${x.number}</b>${esc(rail.trainName(x))}</span><small>${esc(toward)} · ${esc(runDays(x))}</small></span>
      ${c.arr == null || c.dep == null ? `<small class="role">${esc(t(c.arr == null ? 'starts' : 'ends'))}</small>` : ''}</a>`;
  };
  const show = () => {
    const now = Math.floor(nowIST() % 1440), wait = r => (r.stop.at % 1440 - now + 1440) % 1440;
    const rows = hours == null ? all : all.filter(r => wait(r) <= hours * 60).sort((a, b) => wait(a) - wait(b));
    draw($('#hours'), `<div class="seg">${(showLive ? [2, 4, 8] : [2, 4, 8, null]).map(h =>
      `<button type="button" data-k="h${h}" data-h="${h ?? 'all'}" aria-pressed="${h === hours}">${esc(h ? t('hours', { n: h }) : t('all_day'))}</button>`).join('')}</div>`);
    $$('[data-h]').forEach(b => b.onclick = () => {
      hours = b.dataset.h === 'all' ? null : +b.dataset.h;
      history.replaceState(null, '', link('station', { code: s.code, hours: b.dataset.h, live: showLive ? null : 'no' }));
      show();
    });
    stopLive?.(); stopLive = null;
    if (showLive) { $('#list').innerHTML = ''; stopLive = liveBoard($('#list'), s.code, hours ?? 8); return; }
    draw($('#list'), rows.length ? `<div class="table">${rows.map(row).join('')}</div>` : empty('clock', t('no_window'), hours == null ? '' : t('longer_window')));
  };
  show();
  setInterval(() => { if (!showLive) show(); }, 60000);
  // Live arrivals and departures first, when the live data server is there.
  liveReady().then(ok => {
    if (!ok) return;
    const mode = () => {
      draw($('#mode'), `<div class="seg">${[[true, 'sensors', 'live_board'], [false, 'clock', 'timetable']].map(([on, i, key]) =>
        `<button type="button" data-k="m${on}" data-live="${on}" aria-pressed="${on === showLive}">${icon(i)}${esc(t(key))}</button>`).join('')}</div>`);
      $$('[data-live]').forEach(b => b.onclick = () => {
        showLive = b.dataset.live === 'true';
        if (showLive && hours == null) hours = 8;
        history.replaceState(null, '', link('station', { code: s.code, hours: hours ?? 'all', live: showLive ? null : 'no' }));
        mode(); show();
      });
    };
    showLive = query.get('live') !== 'no';
    if (showLive && hours == null) hours = 8;
    mode(); show();
  });
}

// ---------- Live data: PNR status, fares and the station board ----------
// The same screens as the app's (pnr_screen.dart, fare_screen.dart,
// live_board.dart), from the middle server.
const SEAT = { confirmed: '2E7D32', rac: 'E65100', waiting: 'C62828', cancelled: '616161', other: '455A64' };
const lateColour = (min, cancelled) => cancelled ? '616161' : min <= 0 ? '2E7D32' : min < 30 ? 'E65100' : 'C62828';
const tag = (text, hex, i = '') => `<span class="tag tone" ${tone(hex)}>${i && icon(i)}${esc(text)}</span>`;
const spinner = () => '<div class="loading short" role="status" aria-label="Loading"><i></i></div>';
const officialLink = (cls = 'btn tonal') =>
  `<a class="${cls}" href="${OFFICIAL_PNR}" target="_blank" rel="noopener">${icon('open')}${esc(t('official_page'))}</a>`;

/** Why live data could not be shown, with Reload and, if given, another way. */
function problem(e, other = '') {
  const why = e instanceof LiveError ? e : new LiveError('unavailable');
  return `<div class="empty problem">${icon(why.problem === 'offline' ? 'wifioff' : 'cloudoff')}<h2>${esc(t(why.textKey))}</h2>
    <div class="acts">${why.problem === 'notSetUp' ? '' : `<button class="btn" type="button" data-retry>${icon('refresh')}${esc(t('reload'))}</button>`}${other}</div></div>`;
}

function pnr() {
  main.innerHTML = bar(t('check_pnr'), { actions: `<a class="ib" href="${OFFICIAL_PNR}" target="_blank" rel="noopener" title="${esc(t('official_page'))}" aria-label="${esc(t('official_page'))}">${icon('open')}</a>` })
    + `<div class="frame narrow"><form class="card pad pnrform" id="form" novalidate>
        <label class="find">${icon('ticket')}<input id="pnr" inputmode="numeric" autocomplete="off" maxlength="12" placeholder="${esc(t('pnr_hint'))}" aria-label="${esc(t('pnr_hint'))}"></label>
        <button class="btn">${esc(t('pnr_check'))}</button><p class="err" id="err" role="alert"></p></form>
      <div id="recent"></div><div id="result"></div></div>`;
  const input = $('#pnr');
  const recentList = () => {
    const list = store.get('pnrs', []);
    draw($('#recent'), list.length ? section(esc(t('recent')), `<button type="button" class="flat" id="clear">${esc(t('clear'))}</button>`)
      + `<div class="chips wrap">${list.map(p => `<button type="button" class="chip" data-pnr="${p}">${icon('history')}${p}</button>`).join('')}</div>` : '');
    $$('[data-pnr]').forEach(b => b.onclick = () => check(b.dataset.pnr));
    if ($('#clear')) $('#clear').onclick = () => { store.set('pnrs', []); recentList(); };
  };
  async function check(value = input.value) {
    const digits = String(value).replace(/\D/g, '');
    input.value = digits;
    $('#err').textContent = '';
    if (digits.length !== 10) { $('#err').textContent = t('pnr_invalid'); input.focus(); return; }
    history.replaceState(null, '', link('pnr', { pnr: digits }));
    $('#result').innerHTML = spinner();
    try {
      const s = await liveData.pnr(digits);
      store.set('pnrs', [digits, ...store.get('pnrs', []).filter(p => p !== digits)].slice(0, 5));
      recentList();
      $('#result').innerHTML = pnrResult(s);
    } catch (e) {
      $('#result').innerHTML = problem(e, officialLink());
      const again = $('#result [data-retry]');
      if (again) again.onclick = () => check(digits);
    }
  }
  $('#form').onsubmit = e => { e.preventDefault(); input.blur(); check(); };
  recentList();
  if (query.get('pnr')) check(query.get('pnr'));
  else input.focus();
}

function pnrResult(s) {
  const x = s.trainNumber ? rail.train(s.trainNumber.padStart(5, '0')) : null;
  const place = code => !code ? '—' : rail.station(code) ? `${name(code)} (${esc(code)})` : esc(code);
  const words = { confirmed: 'seat_confirmed', rac: 'seat_rac', waiting: 'seat_waiting', cancelled: 'seat_cancelled' };
  const head = `<div class="tops"><b class="blue">${esc(s.trainNumber ?? '—')}</b> ${esc(x ? rail.trainName(x) : s.trainName ?? '')}</div>
    <p class="leg2">${icon('pin', 'blue')}<span>${place(s.from)}</span>${s.fromTime ? `<b>${esc(s.fromTime)}</b>` : ''}</p>
    <p class="leg2">${icon('place', 'blue')}<span>${place(s.to)}</span></p>
    <div class="tags">${s.journeyDate ? tag(s.journeyDate, '546E7A', 'eventday') : ''}${s.travelClass ? tag(s.travelClass, '546E7A') : ''}${s.quota ? tag(s.quota, '546E7A') : ''}
      ${tag(t(s.chartPrepared ? 'chart_prepared' : 'chart_not_prepared'), s.chartPrepared ? '2E7D32' : 'E65100', s.chartPrepared ? 'chartok' : 'hourglass')}</div>
    <p class="small soft">PNR ${esc(s.pnr)}</p>`;
  const card = x ? `<a class="card pad pnrhead" href="${trainLink(x)}">${head}</a>` : `<div class="card pad pnrhead">${head}</div>`;
  const people = s.passengers.map(p => {
    const where = [p.coach && t('coach_c', { c: p.coach }), p.seat && t('seat_s', { s: p.seat }), p.berth].filter(Boolean).join(' · ');
    return `<div class="card person tone" ${tone(SEAT[p.state])}><span class="num">${p.number}</span>
      <span class="txt"><small>${esc(t('passenger_n', { n: p.number }))}</small><b>${esc(where || '—')}</b>
        ${p.booking && p.booking !== p.current ? `<small>${esc(t('booked_as', { s: p.booking }))}</small>` : ''}</span>
      <span class="state"><b>${esc(p.status ?? '—')}</b>${words[p.state] ? `<small>${esc(t(words[p.state]))}</small>` : ''}</span></div>`;
  }).join('');
  return card + (people || empty('none', t('live_not_found')));
}

function fare() {
  const x = rail.train(query.get('no'));
  if (!x) return missing(t('no_trains'));
  const stops = x.stops, codes = stops.map(s => s.code);
  let from = Math.max(0, codes.indexOf(query.get('from')));
  let to = codes.indexOf(query.get('to'), from + 1);
  if (to < 0) to = stops.length - 1;
  let tatkal = query.get('quota') === 'TQ', round = 0;
  const open = new Set();
  main.innerHTML = bar(t('fares'), { sub: `${x.number} ${rail.trainName(x)}` }) + `<div class="frame narrow"><div class="card pad fareform">
      <label class="pick"><small>${esc(t('from'))}</small><select id="from"></select></label>
      <label class="pick"><small>${esc(t('to'))}</small><select id="to"></select></label>
      <div class="seg" id="quota"><button type="button" data-q="GN">${esc(t('fare_general'))}</button><button type="button" data-q="TQ">${esc(t('fare_tatkal'))}</button></div></div>
    <div id="result"></div></div>`;
  const options = (range, chosen) => range.map(i => `<option value="${i}"${i === chosen ? ' selected' : ''}>${name(codes[i])} (${codes[i]})</option>`).join('');
  async function show() {
    $('#from').innerHTML = options([...Array(stops.length - 1).keys()], from);
    $('#to').innerHTML = options([...Array(stops.length).keys()].filter(i => i > from), to);
    $$('#quota [data-q]').forEach(b => b.setAttribute('aria-pressed', (b.dataset.q === 'TQ') === tatkal));
    history.replaceState(null, '', link('fare', { no: x.number, from: codes[from], to: codes[to], quota: tatkal ? 'TQ' : null }));
    const mine = ++round;
    open.clear();
    $('#result').innerHTML = spinner();
    try {
      const q = await liveData.fare(x.number, codes[from], codes[to], tatkal);
      if (mine !== round) return;
      if (!q.classes.length) { $('#result').innerHTML = empty('none', t('fare_none')); return; }
      const card = c => `<div class="card fare${open.has(c.code) ? ' open' : ''}"><button type="button" class="farehead" data-c="${esc(c.code)}"${c.parts.length ? '' : ' disabled'} aria-expanded="${open.has(c.code)}">
          <span class="code">${esc(c.code)}</span><span class="txt"><b>${esc(c.name ?? c.code)}</b></span><strong>₹${rupees(c.total)}</strong>${c.parts.length ? icon('expand', 'grey turn') : ''}</button>
        <div class="parts">${c.parts.map(p => `<p><span>${esc(t(p.key))}</span><b>₹${rupees(p.amount)}</b></p>`).join('')}<p class="ptotal"><span>${esc(t('fare_total'))}</span><b>₹${rupees(c.total)}</b></p></div></div>`;
      const paint = () => {
        $('#result').innerHTML = section(esc(q.km ? `${t('fares')} · ${q.km} km` : t('fares'))) + q.classes.map(card).join('')
          + `<p class="small soft gap">${esc(t('fare_note'))}</p>`;
        $$('[data-c]').forEach(b => b.onclick = () => { open.has(b.dataset.c) ? open.delete(b.dataset.c) : open.add(b.dataset.c); paint(); $(`[data-c="${b.dataset.c}"]`).focus(); });
      };
      paint();
    } catch (e) {
      if (mine !== round) return;
      $('#result').innerHTML = problem(e);
      const again = $('#result [data-retry]');
      if (again) again.onclick = show;
    }
  }
  $('#from').onchange = e => { from = +e.target.value; if (to <= from) to = stops.length - 1; show(); };
  $('#to').onchange = e => { to = +e.target.value; show(); };
  $$('#quota [data-q]').forEach(b => b.onclick = () => { tatkal = b.dataset.q === 'TQ'; show(); });
  show();
}

/** A station's live arrivals and departures, refreshed every minute. */
function liveBoard(box, code, hours) {
  let board = null, error = null, updated = null, timer, round = 0;
  const row = b => {
    const x = rail.train(b.number);
    const starts = b.arrival.state === 'starts' || (!b.arrival.scheduled && b.departure.scheduled), ends = b.departure.state === 'ends';
    const top = starts ? b.departure : b.arrival, second = starts || ends ? null : b.departure;
    const route = (b.route ?? '').split('-').filter(Boolean);
    const where = ends ? (route.length ? t('from_c', { c: rail.stationName(route[0]) }) : '') : (route.length > 1 ? t('to_c', { c: rail.stationName(route.at(-1)) }) : '');
    const label = b.cancelled ? t('cancelled') : b.delay > 0 ? t('late', { t: length(b.delay) }) : t('on_time');
    const expected = !b.cancelled && b.delay > 0 && b.worst.expected && b.worst.expected !== b.worst.scheduled ? b.worst.expected : null;
    const colour = lateColour(b.delay, b.cancelled);
    return `<${x ? `a href="${trainLink(x)}"` : 'div'} class="row" data-k="${esc(b.number)}"><span class="time"><b>${esc(top.scheduled ?? '--')}</b>${second ? `<small>${esc(second.scheduled ?? '--')}</small>` : ''}</span>
      <span class="txt"><span class="one${b.cancelled ? ' struck' : ''}"><b class="blue">${esc(b.number)}</b>${esc(x ? rail.trainName(x) : b.name)}</span>
        <small>${esc([where, starts && t('starts'), ends && t('ends')].filter(Boolean).join(' · '))}</small></span>
      <span class="lv">${b.platform ? `<b>${esc(t('pf', { n: b.platform }))}</b>` : ''}${tag(label, colour)}${expected ? `<small class="tone" ${tone(colour)}>${esc(t('expected_at', { t: expected }))}</small>` : ''}</span></${x ? 'a' : 'div'}>`;
  };
  const order = list => {
    const from = Math.floor(nowIST() % 1440) - 60;
    const minutes = b => { const [h, m] = (b.arrival.scheduled ?? b.departure.scheduled ?? '0:0').split(':').map(Number); return (((h * 60 + m) - from) % 1440 + 1440) % 1440; };
    return [...list].sort((a, b) => minutes(a) - minutes(b));
  };
  const paint = () => {
    if (!board) {
      box.innerHTML = error ? problem(error) : spinner();
      const again = $('[data-retry]', box);
      if (again) again.onclick = load;
      return;
    }
    const ok = !error;
    draw(box, `<div class="liveline">${icon(ok ? 'sensors' : 'cloudoff', ok ? 'good' : 'bad')}<span>${esc(ok ? t('updated_at', { t: clock(updated) }) : t(error.textKey ?? 'live_unavailable'))}</span>
        <button type="button" class="ib" data-k="reload" id="reload" aria-label="${esc(t('reload'))}" title="${esc(t('reload'))}">${icon('refresh')}</button></div>`
      + (board.trains.length ? `<div class="table">${order(board.trains).map(row).join('')}</div>` : empty('clock', t('no_window')))
      + (board.trains.some(b => b.platform && !b.platformSure) ? `<p class="small soft gap">${esc(t('pf_note'))}</p>` : ''));
    $('#reload', box).onclick = load;
  };
  async function load() {
    const mine = ++round;
    if (!board) { error = null; paint(); }
    try {
      const b = await liveData.station(code, hours);
      if (mine !== round) return;
      board = b; error = null; updated = Math.floor(nowIST() % 1440);
    } catch (e) {
      if (mine !== round) return;
      error = e;
    }
    paint();
  }
  load();
  timer = setInterval(load, 60000);
  return () => { round++; clearInterval(timer); };
}

// ---------- Station alarm ----------
function alarm() {
  let x = rail.train(query.get('no')), day = parseDay(query.get('day')) ?? (x ? activeDay(x, nowIST()) : today()), delay = parseInt(query.get('delay')) || 0;
  let before = 15, stop = null;
  const arrival = s => day * 1440 + s.at + delay, ahead = () => x.stops.slice(1).filter(s => arrival(s) > nowIST()), dayOf = m => Math.floor(m / 1440);
  main.innerHTML = bar(t('station_alarm')) + `<div class="frame narrow"><div class="card" id="form"></div><p class="small soft est2">${esc(t('alarm_note_web'))}</p><div id="mine"></div></div>`;
  const line = (id, i, label, value) => `<button type="button" class="row" id="${id}" data-k="${id}">${icon(i, 'blue')}<span class="txt"><small>${esc(label)}</small><b>${esc(value)}</b></span>${icon('more', 'grey')}</button>`;

  async function chooseTrain() {
    const chosen = await pickTrain(t('which_train'));
    if (!chosen) return;
    x = chosen; day = activeDay(x, nowIST()); delay = 0; stop = null;
    show();
  }
  async function chooseDay() {
    const d = await pickDay(x, day);
    if (d == null) return;
    if (d !== day) delay = 0; // a delay belongs to one run only
    day = d;
    if (stop && arrival(stop) <= nowIST()) stop = null;
    show();
  }
  async function chooseStop() {
    const list = ahead();
    const chosen = await popup('sheet tall', `<div class="sheethead"><h2>${esc(t('which_station'))}</h2>${closeButton()}</div><div class="rows">${list.map((s, i) =>
      `<button type="button" class="row${s === stop ? ' chosen' : ''}" data-i="${i}">${icon('placeline')}<span class="txt"><b>${name(s.code)}</b><small>${s.code} · ${esc(longDate(dayOf(arrival(s))))}</small></span><b>${clock(arrival(s))}</b></button>`).join('')}</div>`,
    (box, close) => box.addEventListener('click', e => {
      const b = e.target.closest('[data-i]');
      if (b) close(list[b.dataset.i]); else if (e.target.closest('[data-close]')) close();
    }));
    if (chosen) { stop = chosen; show(); }
  }
  function set() {
    if (!stop) return chooseStop(); // shows the ring time first
    const done = alarms.add({ id: Date.now(), train: x.number, station: stop.code, day, arrives: day * 1440 + stop.at, before, delay,
      title: t('alarm_title', { c: rail.stationName(stop.code) }), body: t('alarm_body', { train: `${x.number} ${rail.trainName(x)}` }) });
    toast(done ? t('alarm_set') : t('alarm_past', { n: before }));
    show();
  }
  function show() {
    if (!x) {
      draw($('#form'), `<button type="button" class="row" id="train" data-k="train">${icon('train', 'blue')}<span class="txt"><b>${esc(t('which_train'))}</b><small>${esc(t('find_train_sub'))}</small></span>${next()}</button>`);
    } else {
      const over = !ahead().length, runs = x.runsOn(day);
      draw($('#form'), line('train', 'train', x.number, rail.trainName(x)) + line('day', 'event', t('journey_started'), longDate(day))
        + (over || !runs ? `<p class="bad pad">${esc(runs ? t('alarm_over') : t('not_run', { day: weekdayName(day) }))}</p>`
          : `${line('stop', 'place', t('alarm_station'), stop ? rail.stationName(stop.code) : t('which_station'))}<hr><div class="pad">
            <label class="ringin">${icon('alarm', 'blue')}<b id="ringtext"></b><input type="range" min="5" max="60" step="5" value="${before}" data-k="range" id="range"></label>
            <p class="rings" id="rings"></p><button type="button" class="btn full" id="set" data-k="set">${icon('alarmadd')}${esc(t('set_alarm'))}</button></div>`));
      $('#day').onclick = chooseDay;
      if ($('#set')) {
        const times = () => {
          $('#ringtext').textContent = t('ring_before', { n: before });
          $('#rings').textContent = stop ? t('alarm_rings', { time: clock(arrival(stop) - before), date: longDate(dayOf(arrival(stop) - before)) }) : '';
        };
        times();
        $('#stop').onclick = chooseStop;
        $('#set').onclick = set;
        $('#range').oninput = e => { before = +e.target.value; times(); };
      }
    }
    $('#train').onclick = chooseTrain;
    mine();
  }
  function mine() {
    const list = alarms.upcoming();
    draw($('#mine'), !list.length ? '' : section(esc(t('your_alarms'))) + `<div class="card lines">${list.map(a => {
      const at = alarms.ringAt(a), x = rail.train(a.train);
      return `<div class="row">${icon('alarmon')}<span class="txt"><b>${clock(at)} · ${name(a.station)}</b><small>${esc(longDate(dayOf(at)))}<br>${esc(a.train)} ${x ? esc(rail.trainName(x)) : ''}</small></span>
        <button class="ib" type="button" data-k="bin${a.id}" data-bin="${a.id}" aria-label="${esc(t('delete_alarm'))}">${icon('bin')}</button></div>`;
    }).join('')}</div>`);
    $$('[data-bin]').forEach(b => b.onclick = () => { alarms.remove(+b.dataset.bin); mine(); });
  }
  show();
  setInterval(mine, 5000);
}

// ---------- Cancelled, rescheduled and diverted trains ----------
const KINDS = { Cancelled: ['exc_cancelled', 'cancelled'], Rescheduled: ['exc_rescheduled', 'rescheduled'],
  Diverted: ['exc_diverted', 'diverted'], 'Short Terminated': ['exc_short', 'short'] };
function exceptions() {
  const all = rail.data.exceptions, kinds = Object.keys(KINDS), of = k => all.filter(e => e.kind === k).sort((a, b) => a.dayOffset - b.dayOffset);
  let kind = kinds.includes(query.get('kind')) ? query.get('kind') : kinds[0];
  main.innerHTML = bar(t('exceptions')) + `<div class="frame"><div class="under" id="tabs"></div><div id="list"></div></div>`;
  const row = e => {
    const x = rail.train(e.train);
    return `<a class="card tile" ${x ? `href="${trainLink(x)}"` : ''}><span class="disc red">${icon(KINDS[kind][1])}</span>
      <span class="txt"><b>${esc(e.train)}&ensp;${x ? esc(rail.trainName(x)) : ''}</b><small><b>${esc(longDate(today() + e.dayOffset))}</b><br>${esc(e.detail)}</small></span></a>`;
  };
  const show = () => {
    draw($('#tabs'), kinds.map(k => `<button type="button" data-k="${k}" data-kind="${k}" aria-pressed="${k === kind}">${esc(t(KINDS[k][0]))} (${of(k).length})</button>`).join(''));
    $$('[data-kind]').forEach(b => b.onclick = () => { kind = b.dataset.kind; history.replaceState(null, '', link('exceptions', { kind })); show(); });
    const list = of(kind);
    $('#list').innerHTML = !list.length ? empty('ok', t('nothing'))
      : `${list.some(e => e.demo) ? `<p class="small bad gap">${esc(t('demo_note'))}</p>` : ''}<div class="cards single">${list.map(row).join('')}</div>`;
  };
  show();
}

// ---------- Heritage trains ----------
function heritage() {
  main.innerHTML = bar(t('heritage')) + `<div class="frame"><div class="cards">${rail.trains.filter(x => x.heritage).map(x => `<a class="card hill" href="${trainLink(x)}">
    <div class="view">${icon('hill')}<b>${x.number}</b><h2>${esc(rail.trainName(x))}</h2></div>
    <div class="pad"><b class="tone" ${tone('6D4C41')}>${name(x.origin.code)} → ${name(x.end.code)}</b>
      <p class="small soft">${clock(x.origin.off)} – ${clock(x.end.at)} · ${length(x.minutes)} · ${x.km} km</p>${x.about ? `<p>${esc(x.about)}</p>` : ''}</div></a>`).join('')}</div></div>`;
}

// ---------- More ----------
function more() {
  const words = key => `<span class="txt"><b>${esc(t(key))}</b><small>${esc(t(key + '_sub'))}</small></span>`;
  const row = (i, key, page) => `<a class="row" href="${page}.html">${icon(i)}${words(key)}${next()}</a>`;
  main.innerHTML = bar(t('more'), { back: false }) + `<div class="frame"><div class="card lines">
      <button type="button" class="row" id="find">${icon('route')}${words('route_schedule')}${next()}</button>
      <a class="row" href="pnr.html" id="pnrrow">${icon('ticket')}${words('check_pnr')}${next()}</a>
      ${row('alarm', 'station_alarm', 'alarm')}${row('building', 'all_stations', 'stations')}${row('report', 'exceptions', 'exceptions')}${row('hill', 'heritage', 'heritage')}
      <label class="row">${icon('near')}${words('nearby_toggle')}<input type="checkbox" role="switch" class="switch" id="near"${store.get('nearby', true) ? ' checked' : ''}></label></div>
    ${section(esc(t('appearance')))}<div class="card pad"><h3>${esc(t('theme'))}</h3>
      <div class="seg">${[['system', 'auto'], ['light', 'sun'], ['dark', 'moon']].map(([m, i]) => `<button type="button" data-mode="${m}">${icon(i)}${esc(t(m))}</button>`).join('')}</div>
      <p class="small">${esc(t('system_note'))}</p><hr>
      <button type="button" class="row bare" id="lang">${icon('translate')}<span class="txt"><b>${esc(t('language'))}</b><small>${LANGUAGES.find(l => l[0] === lang)[1]}</small></span>${next()}</button></div>
    ${section(esc(t('about')))}<div class="card pad"><div class="mark"><img src="img/logo.svg" alt="" width="36" height="36"><b>Rail Mate</b></div><p>${esc(t('about_app'))}</p></div></div>`;

  $('#find').onclick = async () => {
    try { rail ??= await loadRail(); } catch { return failed(); }
    const x = await pickTrain(t('search_route'));
    if (x) location.href = trainLink(x);
  };
  $('#near').onchange = e => store.set('nearby', e.target.checked);
  // Without the live data server, straight to the official page.
  liveReady().then(ok => { if (!ok) Object.assign($('#pnrrow'), { href: OFFICIAL_PNR, target: '_blank', rel: 'noopener' }); });
  const themes = () => $$('[data-mode]').forEach(b => b.setAttribute('aria-pressed', b.dataset.mode === store.get('look', 'light')));
  $$('[data-mode]').forEach(b => b.onclick = () => { store.set('look', b.dataset.mode); applyTheme(); themes(); });
  themes();
  $('#lang').onclick = async () => {
    const chosen = await popup('sheet tall', `<div class="sheethead"><h2>${esc(t('choose_language'))}</h2>${closeButton()}</div><div class="rows">${LANGUAGES.map(([code, own, english]) =>
      `<button type="button" class="row" data-lang="${code}" lang="${code}">${icon(code === lang ? 'on' : 'off', code === lang ? 'blue' : 'grey')}<span class="txt"><b>${own}</b><small lang="en">${english}</small></span></button>`).join('')}</div>`,
    (box, close) => box.addEventListener('click', e => {
      const b = e.target.closest('[data-lang]');
      if (b) close(b.dataset.lang); else if (e.target.closest('[data-close]')) close();
    }));
    if (chosen && chosen !== lang) { store.set('lang', chosen); location.reload(); }
  };
}

// ---------- Start ----------
function failed() {
  const title = t('load_error');
  main.innerHTML = `<div class="frame">${empty('cancelled', title === 'load_error' ? 'Could not load train data.' : title)}<p class="mid"><button class="btn" type="button" id="again">Try again</button></p></div>`;
  $('#again').onclick = () => location.reload();
}
translatePage();
const tab = { live: 1 }[pageName];
if (tab) $$('.site nav a')[tab].setAttribute('aria-current', 'page');
// Back and forward may show a page kept from before a language or theme change.
addEventListener('pageshow', e => { if (e.persisted) { applyTheme(); if (store.get('lang', lang) !== lang) location.reload(); } });

const pages = { trains, train, live, stations, station, alarm, exceptions, heritage, pnr, fare, map: async () => (await import('./map.js')).map(rail, main, query) };
try {
  if (pageName === 'more') more();
  else { rail = await loadRail(); await pages[pageName](); }
} catch (e) { console.error(e); failed(); }
