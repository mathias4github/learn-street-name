import * as store from './store.js';
import * as osm from './osm.js';
import * as srs from './srs.js';
import { distMeters, distToLines } from './geo.js';
import { renderCards } from './print.js';
import * as live from './live.js';
import { showHost, showJoin } from './challenge.js';

const L = window.L;
const view = document.querySelector('#view');
const $ = (sel) => view.querySelector(sel);
const esc = (s) =>
  String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const enc = encodeURIComponent;
const ATTRIBUTION = '© <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>-Mitwirkende';

const COLORS = { base: '#8a94a3', main: '#5a6472', ask: '#e8590c', right: '#2b8a3e', wrong: '#e03131' };
const BOX_COLORS = ['#adb5bd', '#e03131', '#f08c00', '#f08c00', '#2b8a3e', '#2b8a3e'];

let cleanup = null; // tears down the map of the current view

/** Leaflet throws if a zoom animation ends after the map is gone, so end it first. */
function destroyMap(map) {
  map.stop();
  map._animatingZoom = false;
  map.remove();
}

// ---------- routing -------------------------------------------------------------------------

const go = (hash) => {
  if (location.hash === hash) route();
  else location.hash = hash;
};

function route() {
  if (cleanup) cleanup();
  cleanup = null;
  document.body.className = '';
  const p = new URLSearchParams(location.hash.slice(1));
  if (p.has('new')) return showSetup();
  if (p.has('join') && live.enabled()) return showJoin(p.get('join'), challengeUi());
  for (const key of ['area', 'quiz', 'print', 'host']) {
    const def = p.get(key);
    if (!def) continue;
    const raw = store.getArea(def);
    if (!raw) return importArea(def, p.get('n'), Number(p.get('l')) || undefined);
    const area = activeArea(raw);
    if (key === 'area') return showArea(area);
    if (key === 'print') return showPrint(area);
    if (key === 'host') return live.enabled() ? showHost(area, challengeUi()) : showArea(area);
    return showQuiz(area, p.get('m') || 'mix');
  }
  showHome();
}

const LEVELS = [
  [1, 'nur Bundes- und Schnellstraßen'],
  [2, 'dazu Landesstraßen und Hauptachsen'],
  [3, 'dazu Kreis- und Sammelstraßen'],
];

/**
 * The area as it is learned right now. For combined areas all main roads of the surroundings are
 * stored; which of them count is a setting (`level`) that can be changed without a new download.
 */
function activeArea(raw) {
  const level = raw.level || 2;
  const scope = raw.scope || 'all';
  return { ...raw, raw, level, scope, streets: raw.streets.filter((s) => !s.outer || s.cls <= level) };
}

/** Streets that are asked in a round, according to the chosen scope. */
function scoped(area) {
  const pool = area.streets.filter((s) => area.scope === 'all' || (area.scope === 'outer') === !!s.outer);
  return pool.length ? pool : area.streets;
}

// ---------- home ----------------------------------------------------------------------------

/** What the challenge screens need from this file. */
function challengeUi() {
  return {
    view, $, esc, enc, COLORS, streetMap, destroyMap, activeArea, scoped,
    setCleanup: (fn) => {
      cleanup = fn;
    },
  };
}

function showHome() {
  const areas = store.listAreas();
  view.innerHTML = `
    <header><h1>Straßennamen lernen</h1></header>
    <main class="page">
      ${areas.length ? '' : '<p class="hint">Lege ein Gebiet an, z.&nbsp;B. deinen Ortsteil. Danach kannst du es per Link an andere weitergeben.</p>'}
      <ul class="list">
        ${areas.map((a) => {
          const names = namesOf(activeArea(store.getArea(a.def)));
          const st = srs.stats(names, store.getProgress(a.def));
          return `<li><a href="#area=${enc(a.def)}"><strong>${esc(a.name)}</strong>
            <span>${names.length} Straßen · ${st.learned} gelernt</span>${progressBar(st)}</a></li>`;
        }).join('')}
      </ul>
      <div id="prepared"></div>
      <a class="btn primary" href="#new">+ Neues Gebiet</a>
      ${live.enabled() ? '<a class="btn" href="#join">Challenge beitreten</a>' : ''}
    </main>
    <footer>Kartendaten ${ATTRIBUTION}</footer>`;
  // Areas prepared in advance can be added with one tap.
  osm.listPrepared().then((list) => {
    const have = new Set(areas.map((a) => a.def));
    const open = list.filter((a) => osm.isValidDef(a.def) && !have.has(a.def));
    const box = $('#prepared');
    if (!box || !open.length) return;
    box.innerHTML = `<p class="hint">Vorbereitete Gebiete</p><ul class="list">${open.map((a) =>
      `<li><a href="#area=${enc(a.def)}&n=${enc(a.name)}&l=${Number(a.level) || 2}"><strong>${esc(a.name)}</strong>
        <span>${Number(a.streets) || 0} Straßen · hinzufügen</span></a></li>`).join('')}</ul>`;
  });
}

const namesOf = (area) => (area ? area.streets.map((s) => s.name) : []);

function progressBar(st) {
  const parts = st.boxes
    .map((n, box) => (n ? `<i style="flex:${n};background:${BOX_COLORS[box]}"></i>` : ''))
    .join('');
  return `<span class="bar">${parts}</span>`;
}

// ---------- create / import -----------------------------------------------------------------

function showSetup() {
  view.innerHTML = `
    <header><a class="back" href="#">‹</a><h1>Neues Gebiet</h1></header>
    <main class="page setup">
      <form id="search" class="row">
        <input id="q" type="search" placeholder="Ortsteil suchen, z. B. Köln Ehrenfeld" autocomplete="off">
        <button class="btn">Suchen</button>
      </form>
      <ul id="results" class="list compact"></ul>
      <div id="map" class="map small"></div>
      <div class="row">
        <button id="draw" class="btn">Grenze selbst zeichnen</button>
        <button id="undo" class="btn" hidden>Punkt zurück</button>
      </div>
      <p id="status" class="hint">Suche einen Ort oder zeichne die Grenze des Gebiets in die Karte.</p>
      <details>
        <summary>Umgebung mit Hauptstraßen hinzufügen (optional)</summary>
        <p class="hint">Z.&nbsp;B. die ganze Stadt: Dort werden zusätzlich nur die Hauptverkehrsstraßen gelernt.</p>
        <form id="osearch" class="row">
          <input id="oq" type="search" placeholder="Stadt suchen, z. B. Oberursel" autocomplete="off">
          <button class="btn">Suchen</button>
        </form>
        <ul id="oresults" class="list compact"></ul>
        <p id="ostatus" class="hint"></p>
      </details>
      <label>Name des Gebiets <input id="name" type="text" maxlength="60"></label>
      <button id="load" class="btn primary" disabled>Straßen laden</button>
    </main>`;

  const map = L.map($('#map')).setView([51.2, 10.4], 5);
  cleanup = () => destroyMap(map);
  L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', { maxZoom: 19, attribution: ATTRIBUTION }).addTo(map);
  const outline = L.featureGroup().addTo(map);
  let def = null;
  let drawing = false;
  let points = [];

  const setDef = (d, message) => {
    def = d;
    $('#load').disabled = !d;
    $('#status').textContent = message;
  };

  $('#search').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const q = $('#q').value.trim();
    if (!q) return;
    $('#results').innerHTML = '<li class="hint">Suche …</li>';
    try {
      const places = await osm.searchPlaces(q);
      $('#results').innerHTML = places.length
        ? places.map((pl, i) => `<li><button data-i="${i}">${esc(pl.label)}
            <span>${pl.def ? 'mit Grenze' : 'ohne Grenze – bitte selbst zeichnen'}</span></button></li>`).join('')
        : '<li class="hint">Nichts gefunden.</li>';
      $('#results').onclick = (e) => {
        const btn = e.target.closest('button');
        if (!btn) return;
        const pl = places[btn.dataset.i];
        $('#results').innerHTML = '';
        $('#name').value = pl.name;
        outline.clearLayers();
        stopDrawing();
        map.fitBounds(pl.bounds);
        if (pl.def) {
          if (pl.geojson) outline.addLayer(L.geoJSON(pl.geojson, { style: { color: COLORS.ask, fillOpacity: 0.08 } }));
          setDef(pl.def, 'Grenze gefunden. Passt das Gebiet? Dann Straßen laden.');
        } else {
          setDef(null, 'Für diesen Ort ist in OpenStreetMap keine Grenze hinterlegt. Bitte zeichne sie selbst.');
        }
      };
    } catch {
      $('#results').innerHTML = '<li class="hint error">Suche fehlgeschlagen. Besteht eine Internetverbindung?</li>';
    }
  });

  const redraw = () => {
    outline.clearLayers();
    if (points.length) outline.addLayer(L.polygon(points, { color: COLORS.ask, fillOpacity: 0.08 }));
    points.forEach((pt) => outline.addLayer(L.circleMarker(pt, { radius: 4, color: COLORS.ask })));
    $('#undo').hidden = !points.length;
    if (points.length >= 3) setDef(osm.polygonDef(points), `${points.length} Eckpunkte gesetzt. Weitere antippen oder Straßen laden.`);
    else setDef(null, 'Tippe nacheinander die Eckpunkte des Gebiets in der Karte an (mindestens 3).');
  };
  const stopDrawing = () => {
    drawing = false;
    points = [];
    $('#draw').textContent = 'Grenze selbst zeichnen';
    $('#undo').hidden = true;
  };
  $('#draw').onclick = () => {
    if (drawing) {
      stopDrawing();
      outline.clearLayers();
      setDef(null, 'Zeichnung verworfen.');
    } else {
      drawing = true;
      points = [];
      $('#draw').textContent = 'Zeichnung verwerfen';
      redraw();
    }
  };
  $('#undo').onclick = () => {
    points.pop();
    redraw();
  };
  map.on('click', (e) => {
    if (!drawing) return;
    points.push([e.latlng.lat, e.latlng.lng]);
    redraw();
  });

  // Optional surrounding area (a town boundary) of which only the main roads are learned.
  const outerOutline = L.featureGroup().addTo(map);
  let outerDef = null;
  $('#osearch').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const q = $('#oq').value.trim();
    if (!q) return;
    $('#oresults').innerHTML = '<li class="hint">Suche …</li>';
    try {
      const places = (await osm.searchPlaces(q)).filter((pl) => pl.def);
      $('#oresults').innerHTML = places.length
        ? places.map((pl, i) => `<li><button data-i="${i}">${esc(pl.label)}</button></li>`).join('')
        : '<li class="hint">Kein Ort mit hinterlegter Grenze gefunden.</li>';
      $('#oresults').onclick = (e) => {
        const btn = e.target.closest('button');
        if (!btn) return;
        const pl = places[btn.dataset.i];
        outerDef = pl.def;
        $('#oresults').innerHTML = '';
        outerOutline.clearLayers();
        if (pl.geojson) outerOutline.addLayer(L.geoJSON(pl.geojson, { style: { color: '#1c4e80', fillOpacity: 0.04 } }));
        map.fitBounds(pl.bounds);
        $('#ostatus').innerHTML = `Umgebung: <strong>${esc(pl.name)}</strong> (blau umrandet).
          <button id="oclear" class="linkbtn" type="button">entfernen</button>`;
        $('#oclear').onclick = () => {
          outerDef = null;
          outerOutline.clearLayers();
          $('#ostatus').textContent = '';
        };
      };
    } catch {
      $('#oresults').innerHTML = '<li class="hint error">Suche fehlgeschlagen. Besteht eine Internetverbindung?</li>';
    }
  });

  $('#load').onclick = () => {
    if (!def) return;
    const full = outerDef ? `${def}!${outerDef}` : def;
    loadArea(full, $('#name').value.trim() || 'Mein Gebiet', $('#status'), $('#load'));
  };
}

async function loadArea(def, name, statusEl, button, keep = {}) {
  if (button) button.disabled = true;
  statusEl.className = 'hint';
  statusEl.textContent = 'Straßen werden von OpenStreetMap geladen …';
  try {
    const { streets, numbers } = await osm.fetchArea(def);
    if (!streets.length) throw new Error('empty');
    // Only the house numbers of streets we teach are kept, to save device storage.
    const known = new Set(streets.map((st) => st.name));
    for (const street of Object.keys(numbers)) if (!known.has(street)) delete numbers[street];
    store.saveArea({ def, name, streets, numbers, fetchedAt: Date.now(), level: keep.level, scope: keep.scope });
    go(`#area=${enc(def)}`);
  } catch (err) {
    statusEl.className = 'hint error';
    statusEl.textContent =
      err.message === 'empty'
        ? 'In diesem Gebiet wurden keine benannten Straßen gefunden.'
        : err.name === 'QuotaExceededError'
          ? 'Der Gerätespeicher für diese Seite ist voll. Bitte ein anderes Gebiet löschen.'
          : 'Laden fehlgeschlagen. Die Kartenserver sind gerade nicht erreichbar oder überlastet – bitte in ein paar Minuten noch einmal versuchen.';
    if (err.details) {
      const small = document.createElement('small');
      small.textContent = err.details.join(' · ');
      statusEl.append(document.createElement('br'), small);
    }
    if (button) button.disabled = false;
  }
}

/** Opened via a share link: the area is not on this device yet. */
function importArea(def, name, level) {
  if (!osm.isValidDef(def)) return go('#');
  view.innerHTML = `
    <header><a class="back" href="#">‹</a><h1>${esc(name || 'Gebiet')}</h1></header>
    <main class="page"><p id="status" class="hint"></p>
    <button id="retry" class="btn">Erneut versuchen</button></main>`;
  const run = () => loadArea(def, name || 'Gebiet', $('#status'), $('#retry'), { level });
  $('#retry').onclick = run;
  run();
}

// ---------- area overview -------------------------------------------------------------------

function showArea(area) {
  const combined = area.def.includes('!');
  const coreCount = area.streets.filter((x) => !x.outer).length;
  const outerCount = (level) => area.raw.streets.filter((x) => x.outer && x.cls <= level).length;
  const st = srs.stats(namesOf(area), store.getProgress(area.def));
  const settings = store.getSettings();
  const d = enc(area.def);
  view.innerHTML = `
    <header><a class="back" href="#">‹</a><h1>${esc(area.name)}</h1></header>
    <main class="page">
      <p class="hint">${combined
        ? `${coreCount} Straßen im Kerngebiet · ${st.total - coreCount} Hauptstraßen in der Umgebung`
        : `${st.total} Straßen`} · ${st.learned} sicher gelernt · ${st.boxes[0]} noch neu</p>
      ${progressBar(st)}
      ${combined ? `
      <label>Hauptstraßen der Umgebung <select id="level">${LEVELS.map(([n, text]) =>
        `<option value="${n}" ${n === area.level ? 'selected' : ''}>${text} (${outerCount(n)})</option>`).join('')}</select></label>
      <label>Abfragen <select id="scope">
        <option value="all">Alles gemischt (${st.total})</option>
        <option value="core" ${area.scope === 'core' ? 'selected' : ''}>Nur Kerngebiet (${coreCount})</option>
        <option value="outer" ${area.scope === 'outer' ? 'selected' : ''}>Nur Hauptstraßen der Umgebung (${st.total - coreCount})</option>
      </select></label>` : ''}
      <a class="btn primary" href="#quiz=${d}&m=mix">Lernen (gemischt)</a>
      <a class="btn" href="#quiz=${d}&m=find">Straße auf der Karte finden</a>
      <a class="btn" href="#quiz=${d}&m=name">Markierte Straße benennen</a>
      <a class="btn" href="#quiz=${d}&m=explore">Karte erkunden</a>
      ${live.enabled() ? `<a class="btn" href="#host=${d}">Challenge starten (alle im Raum)</a>` : ''}
      <label class="check"><input id="typing" type="checkbox" ${settings.typing ? 'checked' : ''}>
        Namen eintippen statt auswählen</label>
      <hr>
      <button id="share" class="btn">Link zum Teilen</button>
      <a class="btn" href="#print=${d}">Karteikarten drucken</a>
      <button id="refresh" class="btn">Straßen neu laden</button>
      <button id="delete" class="btn danger">Gebiet löschen</button>
      <p id="status" class="hint"></p>
    </main>
    <footer>Kartendaten ${ATTRIBUTION}</footer>`;

  $('#typing').onchange = (e) => store.setSettings({ ...settings, typing: e.target.checked });
  if (combined) {
    // Both are plain settings on the stored area: no new download, the learning progress stays.
    $('#level').onchange = (e) => {
      store.saveArea({ ...area.raw, level: Number(e.target.value) });
      route();
    };
    $('#scope').onchange = (e) => store.saveArea({ ...area.raw, scope: e.target.value });
  }
  $('#share').onclick = async () => {
    const url = `${location.origin}${location.pathname}#area=${d}&n=${enc(area.name)}${combined ? `&l=${area.level}` : ''}`;
    try {
      if (navigator.share) await navigator.share({ title: `Straßennamen lernen: ${area.name}`, url });
      else {
        await navigator.clipboard.writeText(url);
        $('#status').textContent = 'Link in die Zwischenablage kopiert.';
      }
    } catch (err) {
      if (err.name !== 'AbortError') window.prompt('Link kopieren:', url);
    }
  };
  $('#refresh').onclick = () => loadArea(area.def, area.name, $('#status'), $('#refresh'), area);
  $('#delete').onclick = () => {
    if (!window.confirm(`„${area.name}“ samt Lernstand von diesem Gerät löschen?`)) return;
    store.deleteArea(area.def);
    go('#');
  };
}

/** A point on the street itself (middle of its longest piece), so Street View opens on the road. */
function midpointOf(street) {
  const longest = street.lines.reduce((a, b) => (b.length > a.length ? b : a));
  return longest[Math.floor(longest.length / 2)];
}

/** Link that opens Google Street View at the given place in a new tab or the Maps app. */
function streetViewLink([lat, lon], cls = '') {
  const url = `https://www.google.com/maps/@?api=1&map_action=pano&viewpoint=${lat},${lon}`;
  return `<a class="${cls}" href="${url}" target="_blank" rel="noopener">Street View</a>`;
}

// ---------- quiz ----------------------------------------------------------------------------

/** Main roads are drawn stronger than residential streets, as on a normal map. */
const baseStyle = (s) => ((s.cls || 4) <= 3 ? { color: COLORS.main, weight: 5.5 } : { color: COLORS.base, weight: 3.5 });

function streetMap(el, area) {
  const map = L.map(el, { zoomControl: false, preferCanvas: true, zoomSnap: 0.25 });
  map.attributionControl.setPrefix(false).addAttribution(ATTRIBUTION);
  const layers = new Map();
  for (const s of area.streets) {
    layers.set(s.name, L.polyline(s.lines, { ...baseStyle(s), interactive: false }).addTo(map));
  }
  const boundsOf = (streets) => L.featureGroup(streets.map((s) => layers.get(s.name))).getBounds();
  const all = boundsOf(area.streets);
  const fit = (streets) => map.fitBounds(streets ? boundsOf(streets) : all, { padding: [12, 12] });
  fit();

  /** Street closest to a tap, within a finger-sized tolerance. */
  const pick = (latlng) => {
    const pt = map.latLngToContainerPoint(latlng);
    let best = null;
    let bestDist = 30;
    for (const s of area.streets) {
      const lines = s.lines.map((line) => line.map((c) => {
        const q = map.latLngToContainerPoint(c);
        return [q.x, q.y];
      }));
      const dist = distToLines([pt.x, pt.y], lines);
      if (dist < bestDist) {
        bestDist = dist;
        best = s;
      }
    }
    return best;
  };
  const paint = (name, color, weight = 7) => layers.get(name).setStyle({ color, weight }).bringToFront();
  const reset = () => area.streets.forEach((s) => layers.get(s.name).setStyle(baseStyle(s)));
  const focus = (s) => map.fitBounds([[s.bbox[0], s.bbox[1]], [s.bbox[2], s.bbox[3]]], { padding: [70, 70], maxZoom: 17 });
  return { map, pick, paint, reset, focus, fit };
}

function showQuiz(area, mode) {
  document.body.className = 'fullscreen';
  view.innerHTML = `
    <header><a class="back" href="#area=${enc(area.def)}">‹</a><h1 id="prompt"></h1><span id="count"></span></header>
    <div id="map" class="map"></div>
    <div id="panel" class="panel"></div>`;
  const m = streetMap($('#map'), area);
  const resize = new ResizeObserver(() => m.map.invalidateSize());
  resize.observe($('#map'));
  cleanup = () => {
    resize.disconnect();
    destroyMap(m.map);
  };
  const byName = new Map(area.streets.map((s) => [s.name, s]));
  const panel = $('#panel');

  if (mode === 'explore') {
    const progress = store.getProgress(area.def);
    $('#prompt').textContent = 'Tippe eine Straße an';
    area.streets.forEach((s) => m.paint(s.name, BOX_COLORS[srs.cardOf(progress, s.name).box], 4));
    panel.innerHTML = `<p class="legend"><i style="background:${BOX_COLORS[0]}"></i>neu
      <i style="background:${BOX_COLORS[1]}"></i>unsicher <i style="background:${BOX_COLORS[2]}"></i>in Arbeit
      <i style="background:${BOX_COLORS[4]}"></i>gelernt</p>`;
    m.map.on('click', (e) => {
      const s = m.pick(e.latlng);
      if (!s) return;
      const here = [e.latlng.lat, e.latlng.lng];
      L.popup().setLatLng(e.latlng)
        .setContent(`<strong>${esc(s.name)}</strong><br>${streetViewLink(here)}`).openOn(m.map);
    });
    return;
  }

  let progress = store.getProgress(area.def);
  const pool = scoped(area);
  const core = area.streets.filter((s) => !s.outer);
  const queue = srs.buildSession(pool.map((s) => s.name), progress).map((name) => ({ name, first: true }));
  m.fit(pool);
  const total = queue.length;
  let asked = 0;
  let rightFirst = 0;
  let onTap = null;
  m.map.on('click', (e) => onTap && onTap(e.latlng));

  const finish = (q, correct, message) => {
    onTap = null;
    if (q.first) {
      progress = srs.answer(progress, q.name, correct);
      store.setProgress(area.def, progress);
      if (correct) rightFirst++;
    }
    // Missed streets come back a little later in the same session.
    if (!correct) queue.splice(Math.min(3, queue.length), 0, { name: q.name, first: false });
    panel.innerHTML = `<p class="feedback ${correct ? 'ok' : 'bad'}">${message}</p>
      <div class="row">${streetViewLink(midpointOf(byName.get(q.name)), 'btn')}
      <button id="next" class="btn primary">Weiter</button></div>`;
    $('#next').onclick = next;
    $('#next').focus();
  };

  const askFind = (q) => {
    $('#prompt').textContent = `Wo ist: ${q.name}?`;
    panel.innerHTML = '<p class="hint">Tippe die Straße in der Karte an.</p>';
    onTap = (latlng) => {
      const s = m.pick(latlng);
      if (!s) return;
      const correct = s.name === q.name;
      m.paint(q.name, COLORS.right);
      if (!correct) {
        m.paint(s.name, COLORS.wrong);
        const target = byName.get(q.name);
        m.map.fitBounds(L.latLngBounds([s.center, target.center, ...target.lines.flat()]), { padding: [60, 60], maxZoom: 17 });
      }
      finish(q, correct, correct
        ? 'Richtig!'
        : `Das war <strong>${esc(s.name)}</strong>. Die gesuchte Straße ist grün markiert.`);
    };
  };

  const askName = (q) => {
    const target = byName.get(q.name);
    $('#prompt').textContent = 'Wie heißt diese Straße?';
    m.paint(q.name, COLORS.ask);
    const done = (given) => {
      const correct = srs.normalizeName(given) === srs.normalizeName(q.name);
      m.paint(q.name, correct ? COLORS.right : COLORS.wrong);
      finish(q, correct, correct
        ? `Richtig: <strong>${esc(q.name)}</strong>`
        : `Richtig wäre: <strong>${esc(q.name)}</strong>`);
    };
    // The panel changes height with its content, so size the map before zooming to the street.
    const show = (html) => {
      panel.innerHTML = html;
      m.map.invalidateSize();
      m.focus(target);
    };
    if (store.getSettings().typing) {
      show(`<form id="typed" class="row">
        <input id="guess" type="text" autocomplete="off" autocapitalize="words" placeholder="Straßenname">
        <button class="btn primary">OK</button></form>`);
      $('#typed').onsubmit = (e) => {
        e.preventDefault();
        done($('#guess').value);
      };
      return;
    }
    // Wrong options are taken from the neighbourhood, so guessing by location does not help.
    const near = area.streets
      .filter((s) => s.name !== q.name)
      .sort((a, b) => distMeters(a.center, target.center) - distMeters(b.center, target.center))
      .slice(0, 8);
    const options = srs.shuffle([q.name, ...srs.shuffle(near).slice(0, 3).map((s) => s.name)]);
    show(`<div class="options">${options
      .map((o) => `<button class="btn" data-name="${esc(o)}">${esc(o)}</button>`).join('')}</div>`);
    panel.querySelector('.options').onclick = (e) => {
      const btn = e.target.closest('button');
      if (btn) done(btn.dataset.name);
    };
  };

  function next() {
    m.reset();
    m.map.closePopup();
    const q = queue.shift();
    if (!q) {
      $('#prompt').textContent = 'Runde geschafft';
      $('#count').textContent = '';
      m.fit(pool);
      const st = srs.stats(pool.map((s) => s.name), progress);
      panel.innerHTML = `<p class="feedback">${rightFirst} von ${total} auf Anhieb richtig ·
        ${st.learned} von ${st.total} Straßen gelernt</p>
        <div class="row"><button id="again" class="btn primary">Noch eine Runde</button>
        <a class="btn" href="#area=${enc(area.def)}">Fertig</a></div>`;
      $('#again').onclick = route;
      return;
    }
    if (q.first) asked++;
    $('#count').textContent = `${asked}/${total}`;
    const kind = mode === 'mix' ? (Math.random() < 0.5 ? 'find' : 'name') : mode;
    if (kind === 'find') {
      // Do not give the answer away by keeping the map zoomed on the previous street.
      askFind(q);
      m.map.invalidateSize();
      // In a combined area, show the core when a core street is asked, otherwise everything.
      m.fit(byName.get(q.name).outer || !core.length ? null : core);
    } else askName(q);
  }
  next();
}

// ---------- print ---------------------------------------------------------------------------

function showPrint(area) {
  document.body.className = 'printing';
  view.innerHTML = `
    <header class="noprint"><a class="back" href="#area=${enc(area.def)}">‹</a><h1>Karteikarten</h1></header>
    <main class="page noprint">
      <p class="hint">${area.streets.length} Karten im Format A7 auf A4-Seiten. Im Druckdialog „Tatsächliche Größe“
        bzw. 100&nbsp;% und ohne Ränder/Kopfzeilen wählen.</p>
      <label>Layout <select id="layout">
        <option value="duplex">Beidseitig drucken (an der langen Kante wenden)</option>
        <option value="fold">Einseitig drucken, in der Mitte falten</option>
      </select></label>
      <label class="check"><input id="labels" type="checkbox" checked>
        Namen der umliegenden Straßen eintragen</label>
      <label class="check"><input id="numbers" type="checkbox" ${area.numbers ? 'checked' : 'disabled'}>
        Hausnummern der gesuchten Straße eintragen</label>
      ${area.numbers ? '' : '<p class="hint">Für Hausnummern das Gebiet einmal über „Straßen neu laden“ aktualisieren.</p>'}
      <button id="doprint" class="btn primary">Drucken</button>
    </main>
    <div id="cards"></div>
    <p class="credit">Kartendaten © OpenStreetMap-Mitwirkende (ODbL)</p>`;
  const render = () =>
    ($('#cards').innerHTML = renderCards(area, $('#layout').value, {
      labels: $('#labels').checked,
      numbers: $('#numbers').checked,
    }));
  $('#layout').onchange = render;
  $('#labels').onchange = render;
  $('#numbers').onchange = render;
  $('#doprint').onclick = () => window.print();
  render();
}

// ---------- start ---------------------------------------------------------------------------

window.addEventListener('hashchange', route);
route();
if ('serviceWorker' in navigator && location.protocol === 'https:') {
  navigator.serviceWorker.register('sw.js').catch(() => {});
}
