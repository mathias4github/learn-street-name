// Challenge mode: everyone in the room answers the same questions at the same time on their own
// device. One device hosts (ideally on a projector), the others join with a room code.
import * as live from './live.js';
import * as osm from './osm.js';
import * as store from './store.js';
import * as srs from './srs.js';
import { distMeters } from './geo.js';
import { qrcode } from '../vendor/qrcode/qrcode.mjs';

export const TIME_LIMIT = 20; // seconds per question
export const QUESTIONS = 10;

/** 500 points for a correct answer plus up to 500 for speed; nothing for a wrong one. */
export function points(correct, ms) {
  if (!correct) return 0;
  return 500 + Math.round(500 * Math.max(0, 1 - ms / (TIME_LIMIT * 1000)));
}

/** Race times as m:ss,t */
export function clock(ms) {
  const tenths = Math.round(ms / 100);
  return `${Math.floor(tenths / 600)}:${String(Math.floor(tenths / 10) % 60).padStart(2, '0')},${tenths % 10}`;
}

/**
 * Players in ranking order; equal results share a rank. In a race, those who have finished come
 * first, fastest first, then the others by the number of streets they have got right.
 */
export function ranking(players, race = false, total = 0) {
  const list = Object.entries(players || {}).map(([id, p]) => ({
    id, nick: String(p.nick ?? ''), score: p.score || 0, last: p.last, done: p.done || 0, ms: p.ms || 0,
  }));
  const key = race
    ? (p) => (p.ms ? 1e12 - p.ms : p.done)
    : (p) => p.score;
  list.sort((a, b) => key(b) - key(a) || a.nick.localeCompare(b.nick, 'de'));
  list.forEach((p, i) => {
    p.rank = i > 0 && key(list[i - 1]) === key(p) ? list[i - 1].rank : i + 1;
    p.text = race ? (p.ms ? clock(p.ms) : `${p.done}/${total}`) : String(p.score);
  });
  return list;
}

/** The questions of one game: streets in random order, each with its kind and answer options. */
export function buildQuestions(pool, all, count = QUESTIONS, random = Math.random) {
  return srs.shuffle(pool, random).slice(0, count).map((street) => {
    if (random() < 0.5) return { kind: 'find', name: street.name };
    // Wrong options come from the neighbourhood, so guessing by location does not help.
    const near = all
      .filter((s) => s.name !== street.name)
      .sort((a, b) => distMeters(a.center, street.center) - distMeters(b.center, street.center))
      .slice(0, 8);
    const options = srs.shuffle([street.name, ...srs.shuffle(near, random).slice(0, 3).map((s) => s.name)], random);
    return { kind: 'name', name: street.name, options };
  });
}

const roomPath = (code) => `rooms/${code}`;
const newCode = () => String(1000 + Math.floor(Math.random() * 9000));
const joinLink = (code) => `${location.origin}${location.pathname}#join=${code}`;

/** The join link as a QR code: phones open it with their camera. */
function qrSvg(text) {
  const qr = qrcode(0, 'M');
  qr.addData(text);
  qr.make();
  return qr.createSvgTag({ cellSize: 4, margin: 2, scalable: true });
}

function board(list, me, limit = 8) {
  const rows = list.slice(0, limit);
  const mine = list.find((p) => p.id === me);
  if (mine && !rows.includes(mine)) rows.push(mine);
  return `<ol class="board">${rows.map((p) => `<li class="${p.id === me ? 'me' : ''}">
    <b>${p.rank}.</b><span>${p.esc}</span><i>${p.text}</i></li>`).join('')}</ol>`;
}

// ---------- host ------------------------------------------------------------------------------

export function showHost(area, ui) {
  const { view, $, esc, enc } = ui;
  const pool = ui.scoped(area);
  const questions = buildQuestions(pool, area.streets);
  const code = newCode();
  const path = roomPath(code);
  const byName = new Map(area.streets.map((s) => [s.name, s]));
  let room = null;
  let timer = null;
  let stop = () => {};
  let map = null;
  let shown = ''; // which step is currently drawn
  let ended = false;
  let raceMode = false;

  document.body.className = 'fullscreen';
  view.innerHTML = `
    <header><a class="back" href="#area=${enc(area.def)}">‹</a><h1 id="prompt">Challenge</h1><span id="count">Raum ${code}</span></header>
    <div id="lobby" class="page"></div>
    <div id="map" class="map" hidden></div>
    <div id="panel" class="panel" hidden></div>`;

  const setQuestion = (i, phase) => live.patch(path, { q: { ...questions[i], i, phase, total: questions.length } });
  const isRace = () => !!(room && room.q && room.q.list);
  const players = () => ranking(room && room.players, isRace(), questions.length).map((p) => ({ ...p, esc: esc(p.nick) }));
  const answered = (i) => players().filter((p) => p.last && p.last.i === i);

  function drawLobby() {
    const list = players();
    $('#lobby').innerHTML = `
      <p class="hint">Mit der Handykamera scannen – oder in der App „Challenge beitreten“ wählen und den Code eingeben:</p>
      <div class="qr">${qrSvg(joinLink(code))}</div>
      <p class="roomcode">${code}</p>
      <p><strong>${list.length}</strong> dabei${list.length ? ': ' + list.map((p) => p.esc).join(', ') : ''}</p>
      <label>Spielart <select id="mode">
        <option value="quiz">Frage für Frage – Punkte für richtig und schnell</option>
        <option value="race" ${raceMode ? 'selected' : ''}>Wettrennen – wer zuerst alle richtig hat</option>
      </select></label>
      <button id="start" class="btn primary" ${list.length ? '' : 'disabled'}>Starten (${questions.length} Fragen)</button>
      <p class="hint">${esc(area.name)} · ${pool.length} Straßen · ${TIME_LIMIT} Sekunden pro Frage</p>`;
    $('#mode').onchange = (e) => {
      raceMode = e.target.value === 'race';
    };
    $('#start').onclick = () => (raceMode
      ? live.patch(path, { q: { phase: 'race', list: questions, total: questions.length } })
      : setQuestion(0, 'ask'));
  }

  function ensureMap() {
    if (map) return;
    $('#lobby').hidden = true;
    $('#map').hidden = false;
    $('#panel').hidden = false;
    map = ui.streetMap($('#map'), area);
  }

  function drawAsk(q) {
    ensureMap();
    map.reset();
    $('#count').textContent = `Raum ${code} · ${q.i + 1}/${q.total}`;
    $('#prompt').textContent = q.kind === 'find' ? `Wo ist: ${q.name}?` : 'Wie heißt diese Straße?';
    $('#panel').innerHTML = `<p class="feedback"><span id="done">0</span> von <span id="of">0</span> haben geantwortet ·
      noch <span id="left">${TIME_LIMIT}</span> s</p>
      <div class="row"><button id="reveal" class="btn">Auflösen</button></div>`;
    map.map.invalidateSize();
    if (q.kind === 'name') {
      map.paint(q.name, ui.COLORS.ask);
      map.focus(byName.get(q.name));
    } else map.fit();
    const reveal = () => live.patch(`${path}/q`, { phase: 'reveal' });
    $('#reveal').onclick = reveal;
    const started = Date.now();
    clearInterval(timer);
    timer = setInterval(() => {
      const left = TIME_LIMIT + 1 - Math.floor((Date.now() - started) / 1000);
      if ($('#left')) $('#left').textContent = Math.max(0, left);
      if (left <= 0) {
        clearInterval(timer);
        reveal();
      }
    }, 250);
  }

  function updateAsk(q) {
    const all = players();
    const done = answered(q.i).length;
    if ($('#done')) $('#done').textContent = done;
    if ($('#of')) $('#of').textContent = all.length;
    // Everyone has answered: no need to wait for the clock.
    if (all.length && done === all.length && shown === `ask${q.i}`) {
      shown = `closing${q.i}`;
      clearInterval(timer);
      live.patch(`${path}/q`, { phase: 'reveal' });
    }
  }

  function drawReveal(q) {
    ensureMap();
    clearInterval(timer);
    const right = answered(q.i).filter((p) => p.last.ok).length;
    const last = q.i + 1 >= q.total;
    $('#prompt').textContent = q.name;
    map.reset();
    map.paint(q.name, ui.COLORS.right);
    $('#panel').innerHTML = `<p class="feedback">${right} von ${players().length} richtig</p>
      ${board(players(), null, 5)}
      <div class="row"><button id="next" class="btn primary">${last ? 'Endstand' : 'Nächste Frage'}</button></div>`;
    map.map.invalidateSize();
    map.focus(byName.get(q.name));
    $('#next').onclick = () => (last ? live.patch(`${path}/q`, { phase: 'end' }) : setQuestion(q.i + 1, 'ask'));
  }

  function drawRace() {
    ensureMap();
    map.reset();
    map.fit();
    $('#prompt').textContent = 'Wettrennen';
    $('#count').textContent = `Raum ${code} · ${questions.length} Straßen`;
    $('#panel').innerHTML = `<p class="feedback">Wer zuerst alle richtig hat, gewinnt · <span id="left">0:00</span></p>
      <div id="race"></div>
      <div class="row"><button id="stop" class="btn">Beenden</button></div>`;
    map.map.invalidateSize();
    $('#stop').onclick = () => live.patch(`${path}/q`, { phase: 'end' });
    const started = Date.now();
    clearInterval(timer);
    timer = setInterval(() => {
      if ($('#left')) $('#left').textContent = clock(Date.now() - started).slice(0, -2);
    }, 500);
  }

  function updateRace() {
    const all = players();
    if ($('#race')) $('#race').innerHTML = board(all, null, 8);
    // Everyone is through: show the final ranking.
    if (all.length && all.every((p) => p.ms) && shown === 'race') {
      shown = 'closing';
      live.patch(`${path}/q`, { phase: 'end' });
    }
  }

  function drawEnd() {
    ended = true;
    clearInterval(timer);
    if (map) ui.destroyMap(map.map);
    map = null;
    $('#map').hidden = true;
    $('#panel').hidden = true;
    $('#lobby').hidden = false;
    $('#prompt').textContent = 'Endstand';
    $('#lobby').innerHTML = `${board(players(), null, 50)}
      <a class="btn primary" href="#area=${enc(area.def)}">Beenden</a>`;
  }

  function render() {
    const q = room && room.q;
    const step = !q || q.phase === 'lobby' ? 'lobby' : q.phase === 'end' || q.phase === 'race' ? q.phase : `${q.phase}${q.i}`;
    if (step === 'lobby') return drawLobby();
    if (q.phase === 'race') {
      if (shown !== 'race' && shown !== 'closing') {
        shown = 'race';
        drawRace();
      }
      return updateRace();
    }
    if (step !== shown && !(shown === `closing${q.i}` && q.phase === 'ask')) {
      shown = step;
      if (q.phase === 'ask') drawAsk(q);
      else if (q.phase === 'reveal') drawReveal(q);
      else drawEnd();
    }
    if (q.phase === 'ask') updateAsk(q);
  }

  const meta = { def: area.def, name: area.name, level: area.level || 2, scope: area.scope || 'all', created: Date.now() };
  $('#lobby').innerHTML = '<p class="hint">Raum wird angelegt …</p>';
  live.put(path, { meta, q: { phase: 'lobby' } })
    .then(() => {
      stop = live.listen(path, (value) => {
        room = value;
        if (room) render();
      });
    })
    .catch(() => {
      $('#lobby').innerHTML = '<p class="hint error">Der Online-Dienst ist nicht erreichbar. Besteht eine Internetverbindung?</p>';
    });

  ui.setCleanup(() => {
    clearInterval(timer);
    stop();
    if (map) ui.destroyMap(map.map);
    // The room is only needed while the game runs.
    live.remove(path).catch(() => {});
    void ended;
  });
}

// ---------- player ----------------------------------------------------------------------------

export function showJoin(code, ui) {
  const { view, $, esc } = ui;
  const nick = localStorage.getItem('lsn.nick') || '';
  view.innerHTML = `
    <header><a class="back" href="#">‹</a><h1>Challenge beitreten</h1></header>
    <main class="page">
      <form id="join">
        <label>Raumcode <input id="code" inputmode="numeric" pattern="[0-9]{4}" maxlength="4" required value="${esc(code || '')}" autocomplete="off"></label>
        <label>Dein Name <input id="nick" maxlength="20" required value="${esc(nick)}" autocomplete="nickname"></label>
        <button class="btn primary">Beitreten</button>
      </form>
      <p id="status" class="hint"></p>
    </main>`;
  const status = $('#status');
  const fail = (text) => {
    status.className = 'hint error';
    status.textContent = text;
  };
  $('#join').onsubmit = async (e) => {
    e.preventDefault();
    const room = $('#code').value.trim();
    const name = $('#nick').value.trim();
    if (!/^\d{4}$/.test(room) || !name) return;
    localStorage.setItem('lsn.nick', name);
    status.className = 'hint';
    status.textContent = 'Verbinde …';
    let meta;
    try {
      meta = await live.get(`${roomPath(room)}/meta`);
    } catch {
      return fail('Der Online-Dienst ist nicht erreichbar. Besteht eine Internetverbindung?');
    }
    if (!meta || !osm.isValidDef(meta.def)) return fail('Diesen Raum gibt es nicht (mehr). Stimmt der Code?');
    let raw = store.getArea(meta.def);
    if (!raw) {
      status.textContent = 'Straßen werden von OpenStreetMap geladen …';
      try {
        const { streets, numbers } = await osm.fetchArea(meta.def);
        if (!streets.length) throw new Error('empty');
        const known = new Set(streets.map((s) => s.name));
        for (const street of Object.keys(numbers)) if (!known.has(street)) delete numbers[street];
        raw = { def: meta.def, name: meta.name || 'Gebiet', streets, numbers, fetchedAt: Date.now(), level: meta.level };
        store.saveArea(raw);
      } catch {
        return fail('Die Straßen konnten nicht geladen werden. Bitte noch einmal versuchen.');
      }
    }
    // Everyone plays on the host's selection of streets.
    play(room, name, ui.activeArea({ ...raw, level: meta.level }), ui);
  };
  if (code && nick) $('#nick').focus();
}

function play(code, nick, area, ui) {
  const { view, $, esc } = ui;
  const path = roomPath(code);
  const idKey = `lsn.player.${code}`;
  const me = sessionStorage.getItem(idKey) || Math.random().toString(36).slice(2, 10);
  sessionStorage.setItem(idKey, me);
  const byName = new Map(area.streets.map((s) => [s.name, s]));
  let room = null;
  let shown = '';
  let score = 0;
  let given = null; // my answer to the current question
  let onTap = null;

  document.body.className = 'fullscreen';
  view.innerHTML = `
    <header><a class="back" href="#">‹</a><h1 id="prompt">Raum ${esc(code)}</h1><span id="count"></span></header>
    <div id="map" class="map"></div>
    <div id="panel" class="panel"><p class="hint">Verbinde …</p></div>`;
  const map = ui.streetMap($('#map'), area);
  const resize = new ResizeObserver(() => map.map.invalidateSize());
  resize.observe($('#map'));
  map.map.on('click', (e) => onTap && onTap(e.latlng));
  const panel = $('#panel');
  const isRace = () => !!(room && room.q && room.q.list);
  const list = () => ranking(room && room.players, isRace(), room && room.q ? room.q.total : 0).map((p) => ({ ...p, esc: esc(p.nick) }));

  function answer(q, correct, started, picked) {
    onTap = null;
    const pts = points(correct, Date.now() - started);
    score += pts;
    given = { i: q.i, ok: correct, pts, picked };
    live.patch(`${path}/players/${me}`, { nick, score, last: { i: q.i, ok: correct, pts } }).catch(() => {});
    panel.innerHTML = '<p class="feedback">Antwort gespeichert. Warte auf die anderen …</p>';
    map.map.invalidateSize();
  }

  function drawAsk(q) {
    given = null;
    map.reset();
    $('#count').textContent = `${q.i + 1}/${q.total}`;
    const started = Date.now();
    if (q.kind === 'find' || !byName.has(q.name)) {
      $('#prompt').textContent = `Wo ist: ${q.name}?`;
      panel.innerHTML = '<p class="hint">Tippe die Straße in der Karte an.</p>';
      map.map.invalidateSize();
      map.fit();
      onTap = (latlng) => {
        const s = map.pick(latlng);
        if (!s) return;
        map.paint(s.name, ui.COLORS.ask);
        answer(q, s.name === q.name, started, s.name);
      };
      return;
    }
    $('#prompt').textContent = 'Wie heißt diese Straße?';
    map.paint(q.name, ui.COLORS.ask);
    panel.innerHTML = `<div class="options">${q.options
      .map((o) => `<button class="btn" data-name="${esc(o)}">${esc(o)}</button>`).join('')}</div>`;
    map.map.invalidateSize();
    map.focus(byName.get(q.name));
    panel.querySelector('.options').onclick = (e) => {
      const btn = e.target.closest('button');
      if (btn) answer(q, btn.dataset.name === q.name, started, null);
    };
  }

  /** Race: all questions at one's own pace; a missed street comes back until it is right. */
  function runRace(q) {
    const queue = [...q.list];
    const started = Date.now();
    let done = 0;
    const report = (extra = {}) => live.patch(`${path}/players/${me}`, { nick, done, ...extra }).catch(() => {});
    const next = () => {
      map.reset();
      const item = queue.shift();
      $('#count').textContent = `${done}/${q.total}`;
      if (!item) {
        const ms = Date.now() - started;
        report({ ms });
        $('#prompt').textContent = 'Geschafft!';
        panel.innerHTML = `<p class="feedback ok">Alle ${q.total} richtig in ${clock(ms)}. Warte auf die anderen …</p><div id="race"></div>`;
        map.map.invalidateSize();
        map.fit();
        return;
      }
      const settle = (correct, picked) => {
        onTap = null;
        if (correct) done++;
        else queue.push(item);
        if (byName.has(item.name)) map.paint(item.name, ui.COLORS.right);
        if (!correct && picked && byName.has(picked)) map.paint(picked, ui.COLORS.wrong);
        $('#prompt').textContent = item.name;
        $('#count').textContent = `${done}/${q.total}`;
        panel.innerHTML = `<p class="feedback ${correct ? 'ok' : 'bad'}">${correct ? 'Richtig!' : 'Falsch – kommt noch einmal'}</p>`;
        map.map.invalidateSize();
        if (correct) report();
        // A wrong answer costs time: the correct street stays on screen a little longer.
        setTimeout(() => shown === 'race' && next(), correct ? 500 : 2000);
      };
      if (item.kind === 'find' || !byName.has(item.name)) {
        $('#prompt').textContent = `Wo ist: ${item.name}?`;
        panel.innerHTML = '<p class="hint">Tippe die Straße in der Karte an.</p>';
        map.map.invalidateSize();
        map.fit();
        onTap = (latlng) => {
          const s = map.pick(latlng);
          if (s) settle(s.name === item.name, s.name);
        };
        return;
      }
      $('#prompt').textContent = 'Wie heißt diese Straße?';
      map.paint(item.name, ui.COLORS.ask);
      panel.innerHTML = `<div class="options">${item.options
        .map((o) => `<button class="btn" data-name="${esc(o)}">${esc(o)}</button>`).join('')}</div>`;
      map.map.invalidateSize();
      map.focus(byName.get(item.name));
      panel.querySelector('.options').onclick = (e) => {
        const btn = e.target.closest('button');
        if (btn) settle(btn.dataset.name === item.name, null);
      };
    };
    next();
  }

  function drawReveal(q) {
    onTap = null;
    const mine = given && given.i === q.i ? given : null;
    const rows = list();
    const rank = rows.find((p) => p.id === me);
    map.reset();
    if (mine && mine.picked && !mine.ok && byName.has(mine.picked)) map.paint(mine.picked, ui.COLORS.wrong);
    if (byName.has(q.name)) map.paint(q.name, ui.COLORS.right);
    $('#prompt').textContent = q.name;
    panel.innerHTML = `<p class="feedback ${mine && mine.ok ? 'ok' : 'bad'}">${
      !mine ? 'Keine Antwort – 0 Punkte' : mine.ok ? `Richtig! +${mine.pts} Punkte` : 'Falsch – 0 Punkte'
    }${rank ? ` · Platz ${rank.rank} von ${rows.length}` : ''}</p>${board(rows, me, 3)}`;
    map.map.invalidateSize();
    if (byName.has(q.name)) map.focus(byName.get(q.name));
  }

  function drawEnd() {
    const rows = list();
    const rank = rows.find((p) => p.id === me);
    map.reset();
    map.fit();
    $('#prompt').textContent = 'Endstand';
    $('#count').textContent = '';
    onTap = null;
    panel.innerHTML = `<p class="feedback">${rank ? `Platz ${rank.rank} von ${rows.length} · ${isRace() ? rank.text : `${rank.score} Punkte`}` : ''}</p>
      ${board(rows, me, 5)}<div class="row"><a class="btn primary" href="#">Fertig</a></div>`;
    map.map.invalidateSize();
  }

  function render() {
    const q = room.q || { phase: 'lobby' };
    const step = q.phase === 'lobby' || q.phase === 'end' || q.phase === 'race' ? q.phase : `${q.phase}${q.i}`;
    // While racing, only the ranking under the finish message changes.
    if (step === 'race' && shown === 'race' && $('#race')) $('#race').innerHTML = board(list(), me, 5);
    if (step === shown) return;
    shown = step;
    if (q.phase === 'lobby') {
      panel.innerHTML = `<p class="feedback">Du bist dabei, ${esc(nick)}. Gleich geht es los …</p>`;
      map.map.invalidateSize();
    } else if (q.phase === 'ask') drawAsk(q);
    else if (q.phase === 'reveal') drawReveal(q);
    else if (q.phase === 'race') runRace(q);
    else drawEnd();
  }

  const stop = live.listen(path, (value) => {
    if (!value) {
      if (room) {
        $('#prompt').textContent = 'Beendet';
        panel.innerHTML = '<p class="feedback">Der Raum wurde geschlossen.</p><div class="row"><a class="btn primary" href="#">Fertig</a></div>';
      }
      return;
    }
    const first = !room;
    room = value;
    if (first) {
      const old = room.players && room.players[me];
      score = old ? old.score || 0 : 0;
      live.patch(`${path}/players/${me}`, { nick, score }).catch(() => {});
    }
    render();
  });

  ui.setCleanup(() => {
    stop();
    resize.disconnect();
    ui.destroyMap(map.map);
  });
}
