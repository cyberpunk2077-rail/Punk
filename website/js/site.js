// The home page: its search box, which opens the result pages.
import { $, $$, esc, isoDay, lang, link, load, t, translatePage } from './ui.js';
import { normal, parseDay, today } from './rail.js';
import { OFFICIAL_PNR, liveReady } from './live.js';

translatePage();
if (lang !== 'en' && t('where_go') !== 'where_go') {
  $('h1').textContent = t('where_go');
  $('.lead').hidden = true;
}

// Rows for the suggestion lists: [code, name, code in lower case, names to search].
const lists = {};
const suggest = kind => lists[kind] ??= Promise.all([load(kind), lang === 'en' ? null : load(`names/${lang}`).catch(() => null)])
  .then(([rows, names]) => {
    const local = names?.[kind === 'trains' ? 't' : 's'] ?? {};
    return rows.map(([c, n]) => [c, local[c] ?? n, c.toLowerCase(), [normal(n), normal(local[c])].filter(Boolean)]);
  })
  .catch(e => { delete lists[kind]; throw e; });

// ---------- Tabs ----------
const tabs = $$('[role=tab]');
function showTab(tab) {
  for (const t of tabs) {
    const on = t === tab;
    t.setAttribute('aria-selected', on);
    t.tabIndex = on ? 0 : -1;
    $('#' + t.getAttribute('aria-controls')).hidden = !on;
  }
}
tabs.forEach((t, i) => {
  t.onclick = () => showTab(t);
  t.onkeydown = e => {
    const step = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
    if (!step) return;
    const next = tabs[(i + step + tabs.length) % tabs.length];
    showTab(next); next.focus();
  };
});

// ---------- Suggestions while typing ----------
function search(rows, text) {
  const q = normal(text);
  if (!q) return [];
  const groups = [[], [], [], []]; // exact code, name starts, a word starts, code starts or contains
  for (const r of rows) {
    const [, , code, names] = r;
    if (code === q || code.replace(/^0+/, '') === q) groups[0].push(r);
    else if (names.some(n => n.startsWith(q))) groups[1].push(r);
    else if (names.some(n => n.includes(' ' + q))) groups[2].push(r);
    else if (code.startsWith(q) || (q.length > 2 && names.some(n => n.includes(q)))) groups[3].push(r);
  }
  return groups.flat().slice(0, 7);
}
const fill = (input, code, name) => {
  input.value = input.dataset.list === 'trains' ? `${code} ${name}` : `${name} (${code})`;
  input.dataset.code = code;
};

for (const input of $$('[data-list]')) {
  const kind = input.dataset.list, box = document.createElement('ul');
  box.className = 'list'; box.id = input.id + '-list'; box.hidden = true; box.setAttribute('role', 'listbox');
  input.parentElement.append(box);
  input.autocomplete = 'off'; input.spellcheck = false;
  for (const [k, v] of Object.entries({ role: 'combobox', 'aria-autocomplete': 'list', 'aria-expanded': 'false', 'aria-controls': box.id })) input.setAttribute(k, v);
  let found = [], at = 0;

  const close = () => { box.hidden = true; input.setAttribute('aria-expanded', 'false'); input.removeAttribute('aria-activedescendant'); };
  const mark = () => $$('[role=option]', box).forEach((li, i) => {
    li.setAttribute('aria-selected', i === at);
    if (i === at) { input.setAttribute('aria-activedescendant', li.id); li.scrollIntoView({ block: 'nearest' }); }
  });
  const pick = r => { fill(input, r[0], r[1]); close(); };

  input.onfocus = () => { suggest(kind).catch(() => {}); input.select(); };
  input.oninput = async () => {
    delete input.dataset.code;
    const typed = input.value;
    let rows;
    try { rows = await suggest(kind); } catch { return; }
    if (typed !== input.value) return; // an older answer
    found = search(rows, typed); at = 0;
    box.innerHTML = found.map((r, i) => `<li id="${box.id}-${i}" role="option">${esc(r[1])}<b>${esc(r[0])}</b></li>`).join('')
      || `<li class="none">${esc(t('no_matches'))}</li>`;
    $$('[role=option]', box).forEach((li, i) => li.onmousedown = e => { e.preventDefault(); pick(found[i]); });
    box.hidden = !typed.trim(); input.setAttribute('aria-expanded', String(!box.hidden));
    mark();
  };
  input.onkeydown = e => {
    if (box.hidden) return;
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      if (found.length) { at = (at + (e.key === 'ArrowDown' ? 1 : -1) + found.length) % found.length; mark(); }
    } else if (e.key === 'Enter' && found.length) { e.preventDefault(); pick(found[at]); }
    else if (e.key === 'Escape') close();
  };
  input.onblur = close;
}
// The chosen code, or the best match for what was typed.
const codeOf = async input => input.dataset.code ?? search(await suggest(input.dataset.list), input.value)[0]?.[0];

// ---------- Search form ----------
const from = $('#from'), to = $('#to'), dateBox = $('#date');
dateBox.min = isoDay(today()); dateBox.max = isoDay(today() + 120);
function setDate(day) {
  const ahead = day - today();
  $$('[name=day]').forEach(r => r.checked = +r.value === ahead);
  dateBox.value = ahead === 0 || ahead === 1 ? '' : isoDay(day);
  dateBox.classList.toggle('on', !!dateBox.value);
}
dateBox.onchange = () => setDate(parseDay(dateBox.value) ?? today());
$$('[name=day]').forEach(r => r.onchange = () => setDate(today() + +r.value));

$('.swap').onclick = () => {
  const a = [from.value, from.dataset.code], b = [to.value, to.dataset.code];
  for (const [el, [v, c]] of [[from, b], [to, a]]) { el.value = v; if (c) el.dataset.code = c; else delete el.dataset.code; }
};
function onSubmit(id, page, build) {
  const form = $(id), err = $('.err', form);
  form.onsubmit = async e => {
    e.preventDefault();
    err.textContent = '';
    try {
      const q = await build((message, input) => { err.textContent = message; input.focus(); });
      if (q) location.href = link(page, q);
    } catch { err.textContent = 'The train list did not load. Check your internet and try again.'; }
  };
}
onSubmit('#f-between', 'trains', async fail => {
  const a = await codeOf(from);
  if (!a) return fail(from.value.trim() ? 'No station matches “From”. Try another spelling.' : 'Choose where you start.', from);
  const b = await codeOf(to);
  if (!b) return fail(to.value.trim() ? 'No station matches “To”. Try another spelling.' : 'Choose where you are going.', to);
  if (a === b) return fail(t('same_station'), to);
  return { from: a, to: b, date: dateBox.value || isoDay(today() + +($('[name=day]:checked')?.value ?? 0)) };
});
onSubmit('#f-train', 'train', async fail => {
  const input = $('#train'), code = await codeOf(input);
  return code ? { no: code } : fail(input.value.trim() ? 'No train matches that. Check the number.' : 'Type a train number or name.', input);
});
onSubmit('#f-pnr', 'pnr', async fail => {
  const input = $('#pnr'), pnr = input.value.replace(/\D/g, '');
  if (pnr.length !== 10) return fail(t('pnr_invalid'), input);
  // Without the live data server, Indian Railways' own page.
  if (!await liveReady()) { location.href = OFFICIAL_PNR; return; }
  return { pnr };
});
onSubmit('#f-station', 'station', async fail => {
  const input = $('#station'), code = await codeOf(input);
  return code ? { code } : fail(input.value.trim() ? 'No station matches that. Try another spelling.' : 'Type a station name or code.', input);
});
