// Shared by every page: data loading, the app's texts in 12 languages, dates,
// icons, pop-ups, saved choices and the station alarm.
import { ICONS } from './icons.js';
import { buildRail, isoDay, nowIST, padNumber } from './rail.js';

const BUILD = '{{BUILD}}', DELAYS_URL = '{{DELAYS_URL}}';

export const $ = (s, el = document) => el.querySelector(s);
export const $$ = (s, el = document) => [...el.querySelectorAll(s)];
export const esc = s => String(s).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);
export const icon = (name, cls = '') => `<i class="mi ${cls}" aria-hidden="true">${ICONS[name]}</i>`;
export const link = (page, query = {}) => {
  const q = new URLSearchParams(Object.entries(query).filter(([, v]) => v != null && v !== '')).toString();
  return `${page}.html${q && '?' + q}`;
};

// ---------- Saved on this device ----------
export const store = {
  get(key, otherwise) {
    try { return JSON.parse(localStorage.getItem('rm.' + key)) ?? otherwise; } catch { return otherwise; }
  },
  set(key, value) { try { localStorage.setItem('rm.' + key, JSON.stringify(value)); } catch { /* private window: not kept */ } },
};
export const recents = () => store.get('recents', []);
export const addRecent = n => store.set('recents', [n, ...recents().filter(x => x !== n)].slice(0, 8));
export const favourites = () => store.get('favourites', []);
export const toggleFavourite = n => {
  const f = favourites();
  store.set('favourites', f.includes(n) ? f.filter(x => x !== n) : [n, ...f]);
};

// ---------- Data ----------
const files = {};
export const load = name => files[name] ??= fetch(`data/${name}.json?v=${BUILD}`)
  .then(r => { if (!r.ok) throw Error(r.status); return r.json(); })
  .catch(e => { delete files[name]; throw e; });

let ready;
/** The whole timetable, with names in the chosen language. */
export const loadRail = () => ready ??= Promise.all([load('rail'), lang === 'en' ? null : load(`names/${lang}`).catch(() => null)])
  .then(([data, names]) => { const rail = buildRail(data); rail.setNames(names); return rail; })
  .catch(e => { ready = null; throw e; });

/** Live delays, when the site has a feed: {late(no), cancelled(no)}. */
export async function loadDelays() {
  const late = {}, cancelled = new Set();
  if (DELAYS_URL) try {
    const { trains = {} } = await (await fetch(DELAYS_URL, { signal: AbortSignal.timeout(10000) })).json();
    for (const [n, v] of Object.entries(trains)) {
      if (v?.c) cancelled.add(padNumber(n));
      else if (v?.d > 0 && v.d <= 720) late[padNumber(n)] = Math.trunc(v.d);
    }
  } catch { /* offline: the timetable is still right */ }
  return { late: n => late[n], cancelled: n => cancelled.has(n) };
}

// ---------- Language ----------
export const LANGUAGES = [['en', 'English', 'English'], ['hi', 'हिन्दी', 'Hindi'], ['bn', 'বাংলা', 'Bengali'], ['mr', 'मराठी', 'Marathi'],
  ['te', 'తెలుగు', 'Telugu'], ['ta', 'தமிழ்', 'Tamil'], ['gu', 'ગુજરાતી', 'Gujarati'], ['kn', 'ಕನ್ನಡ', 'Kannada'], ['ml', 'മലയാളം', 'Malayalam'],
  ['or', 'ଓଡ଼ିଆ', 'Odia'], ['pa', 'ਪੰਜਾਬੀ', 'Punjabi'], ['as', 'অসমীয়া', 'Assamese']];
const known = code => LANGUAGES.some(l => l[0] === code);
const device = (navigator.language ?? 'en').slice(0, 2);
export const lang = known(store.get('lang')) ? store.get('lang') : known(device) ? device : 'en';
const texts = await load(`text/${lang}`).catch(() => ({}));

/** The app's text for `key`, with {name} places filled in. */
export const t = (key, values = {}) =>
  Object.entries(values).reduce((s, [k, v]) => s.replaceAll(`{${k}}`, () => v), texts[key] ?? key);

document.documentElement.lang = lang;
document.documentElement.dir = 'ltr';
/** Fills in the parts of the page written in HTML. */
export function translatePage() {
  if (!texts.loading) return; // texts did not load: keep the English in the page
  for (const el of $$('[data-t]')) el.textContent = t(el.dataset.t);
  for (const el of $$('[data-t-label]')) el.setAttribute('aria-label', t(el.dataset.tLabel));
}

// ---------- Dates (whole days, see rail.js) ----------
const format = options => {
  const make = l => new Intl.DateTimeFormat(l, { timeZone: 'UTC', numberingSystem: 'latn', ...options });
  let f;
  try { f = make(lang === 'en' ? 'en-GB' : `${lang}-IN`); } catch { f = make('en-GB'); }
  return day => f.format(day * 864e5);
};
export const weekdayName = format({ weekday: 'short' });
export const shortDate = format({ day: 'numeric', month: 'short' });
export const longDate = day => `${weekdayName(day)}, ${shortDate(day)}`;
export function runDays(train) {
  if (train.days == null) return !train.perWeek ? t('days_na') : train.perWeek === 1 ? t('weekly') : t('n_per_week', { n: train.perWeek });
  if (!train.days || train.days.length === 7) return t('daily');
  return [...'MTWTFSS'].map((d, i) => train.days.includes(i + 1) ? d : '·').join(' ');
}

// ---------- Theme ----------
const darkDevice = matchMedia('(prefers-color-scheme: dark)');
export function applyTheme() {
  const mode = store.get('look', 'light');
  document.documentElement.dataset.theme = mode === 'dark' || (mode === 'system' && darkDevice.matches) ? 'dark' : 'light';
}
darkDevice.addEventListener('change', applyTheme);

// ---------- Drawing ----------
/** Puts new HTML in `el`, keeping the keyboard focus where it was. */
export function draw(el, html) {
  const key = el.contains(document.activeElement) && document.activeElement.dataset.k;
  el.innerHTML = html;
  if (key) $(`[data-k="${CSS.escape(key)}"]`, el)?.focus({ preventScroll: true });
}
export const empty = (name, title, message = '') =>
  `<div class="empty">${icon(name)}<h2>${esc(title)}</h2>${message && `<p>${esc(message)}</p>`}</div>`;

let toastTimer;
export function toast(message) {
  let el = $('.toast');
  if (!el) {
    el = Object.assign(document.createElement('div'), { className: 'toast' });
    el.setAttribute('role', 'status');
    document.body.append(el);
  }
  el.textContent = message;
  el.classList.add('on');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => el.classList.remove('on'), 5000);
}

/** Opens a pop-up. `wire(box, close)` adds its actions; close(value) ends it. */
export function popup(cls, html, wire) {
  return new Promise(done => {
    const box = document.createElement('dialog');
    box.className = cls;
    box.innerHTML = html;
    document.body.append(box);
    let result = null;
    const close = value => { result = value ?? null; box.close(); };
    box.onclose = () => { box.remove(); done(result); };
    // A tap outside closes it, except a ringing alarm.
    if (cls === 'ring') box.oncancel = e => e.preventDefault();
    else box.onclick = e => {
      const r = box.getBoundingClientRect();
      if (e.target === box && (e.clientY < r.top || e.clientY > r.bottom || e.clientX < r.left || e.clientX > r.right)) close();
    };
    wire(box, close);
    box.showModal();
  });
}
export const closeButton = () => `<button class="ib" type="button" data-close aria-label="Close">${icon('close')}</button>`;
export const searchBox = hint => `<label class="find">${icon('search')}<input type="search" placeholder="${esc(hint)}" aria-label="${esc(hint)}" autocomplete="off" spellcheck="false"></label>`;

/** A search list in a pop-up; resolves to the chosen item or null. */
export const pickFrom = (title, hint, search, row) => popup('sheet tall',
  `<div class="sheethead"><h2>${esc(title)}</h2>${closeButton()}</div>${searchBox(hint)}<div class="rows"></div>`,
  (box, close) => {
    const input = $('input', box), rows = $('.rows', box);
    input.autofocus = true;
    let found = [];
    const show = () => {
      found = search(input.value);
      rows.innerHTML = found.map((x, i) => `<button type="button" class="row" data-i="${i}">${row(x)}</button>`).join('') || empty('none', t('no_matches'));
      rows.scrollTop = 0;
    };
    input.oninput = show;
    input.onkeydown = e => { if (e.key === 'Enter' && found.length && input.value.trim()) close(found[0]); };
    box.addEventListener('click', e => {
      const b = e.target.closest('[data-i]');
      if (b) close(found[b.dataset.i]);
      else if (e.target.closest('[data-close]')) close();
    });
    show();
  });

// Opens the calendar of a date box that lies unseen over a button.
document.addEventListener('click', e => {
  if (e.target.matches?.('input[type=date].cover')) try { e.target.showPicker(); } catch { /* it opens by itself */ }
});

// ---------- Station alarm: rings on any open Rail Mate page ----------
export const alarms = {
  all: () => store.get('alarms', []),
  arrival: a => a.arrives + a.delay,
  ringAt: a => a.arrives + a.delay - a.before,
  upcoming() { return this.all().filter(a => this.ringAt(a) > nowIST()).sort((a, b) => this.ringAt(a) - this.ringAt(b)); },
  /** False when it is too late to ring. One alarm per station per run. */
  add(alarm) {
    if (this.ringAt(alarm) <= nowIST()) return false;
    const same = a => a.train === alarm.train && a.station === alarm.station && a.day === alarm.day;
    store.set('alarms', [...this.all().filter(a => !same(a)), alarm]);
    return true;
  },
  remove(id) { store.set('alarms', this.all().filter(a => a.id !== id)); },
  /** Moves the alarms of one run when the train is late or early. */
  moveTo(train, day, delay) {
    store.set('alarms', this.all().map(a => a.train === train && a.day === day ? { ...a, delay } : a).filter(a => this.arrival(a) > nowIST()));
  },
};

let audio, ringing = false;
function beep() {
  try {
    audio ??= new AudioContext();
    audio.resume();
    for (const offset of [0, .35]) {
      const tone = audio.createOscillator(), volume = audio.createGain(), at = audio.currentTime + offset;
      tone.frequency.value = 880; volume.gain.value = .4;
      tone.connect(volume).connect(audio.destination);
      tone.start(at); tone.stop(at + .2);
    }
  } catch { /* sound is blocked: the alarm still shows */ }
}
async function ringDue() {
  const now = nowIST(), all = alarms.all(), due = all.filter(a => alarms.ringAt(a) <= now);
  if (!due.length || ringing) return;
  store.set('alarms', all.filter(a => !due.includes(a)));
  ringing = true;
  for (const a of due.filter(a => alarms.arrival(a) > now)) {
    const title = document.title, timer = setInterval(beep, 1500);
    beep();
    document.title = `⏰ ${a.title}`;
    await popup('ring', `${icon('alarmon')}<h2>${esc(a.title)}</h2><p>${esc(a.body)}</p><button class="btn" type="button">${esc(t('alarm_stop'))}</button>`,
      (box, close) => { $('button', box).onclick = () => close(); });
    clearInterval(timer);
    document.title = title;
  }
  ringing = false;
}
setInterval(ringDue, 5000);
ringDue();

export { isoDay };
