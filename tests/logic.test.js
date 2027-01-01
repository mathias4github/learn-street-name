import test from 'node:test';
import assert from 'node:assert/strict';
import { decodePolyline, distToLines, distMeters, encodePolyline } from '../js/geo.js';
import { buildQuery, isValidDef, parseNumbers, parseStreets, polygonDef } from '../js/osm.js';
import * as osm from '../js/osm.js';
import * as srs from '../js/srs.js';
import { renderCards } from '../js/print.js';

const DAY = 86400000;

test('polyline round trip', () => {
  const pts = [[50.94, 6.92], [50.95123, 6.93456], [-12.5, -70.25]];
  assert.deepEqual(decodePolyline(encodePolyline(pts)), pts);
  assert.equal(encodePolyline([[38.5, -120.2], [40.7, -120.95], [43.252, -126.453]]), '_p~iF~ps|U_ulLnnqC_mqNvxq`@');
});

test('distances', () => {
  assert.equal(distToLines([5, 5], [[[0, 0], [10, 0]]]), 5);
  assert.equal(distToLines([20, 0], [[[0, 0], [10, 0]]]), 10);
  const d = distMeters([50, 7], [50.001, 7]);
  assert.ok(Math.abs(d - 111.2) < 0.5);
});

test('area definitions and queries', () => {
  assert.ok(isValidDef('r62578'));
  assert.ok(!isValidDef('x1'));
  assert.ok(!isValidDef('r12;drop'));
  const def = polygonDef([[50, 7], [50.01, 7], [50.01, 7.01]]);
  assert.ok(isValidDef(def));
  assert.match(buildQuery(def), /way\(poly:"50 7 50.01 7 50.01 7.01"\)\[highway~/);
  assert.match(buildQuery('r42'), /area\(3600000042\)->\.a;way\(area\.a\)/);
  assert.match(buildQuery('w7'), /^\[out:json\]\[timeout:90\];area\(2400000007\)->\.a/);
  // Combined areas: a core plus the main roads of a surrounding boundary.
  assert.ok(isValidDef('r42!r7'));
  assert.ok(isValidDef(def + '!r7'));
  assert.ok(!isValidDef('r42!p_abc') && !isValidDef('r42!r7!r8'));
  assert.ok(!/area\.b/.test(buildQuery('r42')));
  assert.match(buildQuery('r42!r7'), /out count;area\(3600000007\)->\.b;way\(area\.b\)\[highway~"\^\(trunk\|primary\|secondary\|tertiary\)\$"\]\[name\];out geom;$/);
});

test('ways with the same name are merged into one street', () => {
  const way = (name, coords) => ({ type: 'way', tags: { name, highway: 'residential' }, geometry: coords.map(([lat, lon]) => ({ lat, lon })) });
  const streets = parseStreets({
    elements: [
      way('Zeppelinstraße', [[50, 7], [50.001, 7]]),
      way('Ahornweg', [[50.002, 7.002], [50.003, 7.004]]),
      way('Zeppelinstraße', [[50.001, 7], [50.002, 7.001]]),
      { type: 'node', id: 1 },
    ],
  });
  assert.deepEqual(streets.map((s) => s.name), ['Ahornweg', 'Zeppelinstraße']);
  assert.equal(streets[1].lines.length, 2);
  const numbers = parseNumbers({
    elements: [
      way('Ahornweg', [[50, 7], [50.001, 7]]),
      { type: 'node', lat: 50.0001, lon: 7.0002, tags: { 'addr:street': 'Ahornweg', 'addr:housenumber': '3' } },
      { type: 'way', center: { lat: 50.0003, lon: 7.0004 }, tags: { 'addr:street': 'Ahornweg', 'addr:housenumber': '12a' } },
      { type: 'node', lat: 50, lon: 7, tags: { 'addr:housenumber': '9' } },
    ],
  });
  assert.deepEqual(numbers, { Ahornweg: [['3', 50.0001, 7.0002], ['12a', 50.0003, 7.0004]] });
  assert.deepEqual(streets[1].bbox, [50, 7, 50.002, 7.001]);
});

test('combined areas: class and zone of each street', () => {
  const way = (id, name, highway) => ({ type: 'way', id, tags: { name, highway }, geometry: [{ lat: 50, lon: 7 }, { lat: 50.001, lon: 7 }] });
  const streets = parseStreets({
    elements: [
      way(1, 'Ahornweg', 'residential'),
      way(2, 'Kurmainzer Straße', 'secondary'),
      { type: 'count', id: 0 },
      { type: 'count', id: 0 },
      way(2, 'Kurmainzer Straße', 'secondary'),
      way(3, 'Kurmainzer Straße', 'secondary'),
      way(4, 'Hohemarkstraße', 'tertiary'),
      way(5, 'Nordumgehung', 'trunk'),
    ],
  });
  const info = Object.fromEntries(streets.map((s) => [s.name, [s.cls, !!s.outer, s.lines.length]]));
  assert.deepEqual(info, {
    Ahornweg: [4, false, 1],
    'Kurmainzer Straße': [2, false, 2],
    Hohemarkstraße: [3, true, 1],
    Nordumgehung: [1, true, 1],
  });
});

test('leitner scheduling', () => {
  let st = {};
  st = srs.answer(st, 'A', true, 1000);
  assert.equal(st.A.box, 2);
  assert.equal(st.A.due, 1000 + DAY);
  st = srs.answer(st, 'A', true, 2000);
  assert.equal(st.A.box, 3);
  st = srs.answer(st, 'A', false, 3000);
  assert.deepEqual([st.A.box, st.A.due, st.A.wrong], [1, 3000, 1]);
  for (let i = 0; i < 9; i++) st = srs.answer(st, 'A', true, 0);
  assert.equal(st.A.box, 5);
});

test('sessions prefer due streets, add a few new ones and are never empty', () => {
  const names = Array.from({ length: 30 }, (_, i) => 'S' + i);
  let st = {};
  for (let i = 0; i < 12; i++) st = srs.answer(st, 'S' + i, false, 0); // 12 due
  for (let i = 12; i < 15; i++) st = srs.answer(st, 'S' + i, true, 0); // 3 not due yet
  const session = srs.buildSession(names, st, 1000);
  assert.equal(session.length, 10);
  assert.equal(new Set(session).size, 10);
  assert.equal(session.filter((n) => +n.slice(1) < 12).length, 5);
  assert.equal(session.filter((n) => +n.slice(1) >= 15).length, 5);
  assert.equal(session.filter((n) => +n.slice(1) >= 12 && +n.slice(1) < 15).length, 0);

  assert.equal(srs.buildSession(['A', 'B'], {}, 0).length, 2);
  const allLater = srs.answer(srs.answer({}, 'A', true, 0), 'B', true, 0);
  assert.equal(srs.buildSession(['A', 'B'], allLater, 1).length, 2);
  assert.deepEqual(srs.stats(names, st).boxes, [15, 12, 3, 0, 0, 0]);
});

test('typed answers are compared tolerantly', () => {
  const n = srs.normalizeName;
  assert.equal(n('Kölner Str.'), n('kölner straße'));
  assert.equal(n('Kölner Strasse'), n('Kölner Straße'));
  assert.equal(n('Hauptstr.'), n('Hauptstraße'));
  assert.equal(n('Karl Marx Allee'), n('Karl-Marx-Allee'));
  assert.notEqual(n('Ahornweg'), n('Ahornstraße'));
});

test('flash cards: one front and one back per street, backs mirrored for duplex', () => {
  const streets = ['A', 'B', 'C'].map((name, i) => {
    const lines = [[[50 + i * 0.001, 7], [50 + i * 0.001, 7.002]]];
    return { name, lines, bbox: [50 + i * 0.001, 7, 50 + i * 0.001, 7.002], center: [50, 7] };
  });
  const duplex = renderCards({ streets }, 'duplex');
  assert.equal(duplex.match(/class="card front"/g).length, 3);
  assert.deepEqual([...duplex.matchAll(/class="card back"><span>(\w)/g)].map((m) => m[1]), ['B', 'A', 'C']);
  assert.equal(duplex.match(/<section/g).length, 2);
  const fold = renderCards({ streets }, 'fold');
  assert.equal(fold.match(/<section/g).length, 1);
  assert.ok(!/NaN/.test(duplex + fold));
  assert.ok(!/class="lbl"/.test(duplex));
  // With labels, a card names its neighbours but never the street it asks for.
  const cards = renderCards({ streets }, 'duplex', { labels: true }).split('class="card front"').slice(1);
  assert.match(cards[0], /class="lbl"[^>]*>B</);
  assert.ok(!/class="lbl"[^>]*>A</.test(cards[0]));
  assert.ok(!/NaN/.test(cards.join('')));
  // House numbers: only first and last of each side, odd and even on opposite sides of the street.
  const list = Array.from({ length: 24 }, (_, i) => [String(i + 1), 50 + (i % 2 ? 0.0001 : -0.0001), 7 + i * 0.00008]);
  const withNums = renderCards({ streets, numbers: { A: list } }, 'duplex', { numbers: true }).split('class="card front"').slice(1);
  const shown = [...withNums[0].matchAll(/class="num (odd|even)"><rect x="[^"]+" y="([^"]+)".*?>(\d+)<\/text>/g)]
    .map((m) => ({ kind: m[1], y: +m[2], n: +m[3] }));
  assert.deepEqual(shown.map((x) => x.n).sort((a, b) => a - b), [1, 2, 23, 24]);
  const ys = (kind) => shown.filter((x) => x.kind === kind).map((x) => x.y);
  assert.ok(Math.max(...ys('even')) < Math.min(...ys('odd'))); // even houses lie north, so above
  assert.match(withNums[0], /numkey/);
  assert.ok(!/class="num /.test(withNums[1]));
});

test('challenge: points, ranking, questions and live updates', async () => {
  const { points, ranking, buildQuestions } = await import('../js/challenge.js');
  const { applyEvent } = await import('../js/live.js');
  assert.equal(points(false, 0), 0);
  assert.equal(points(true, 0), 1000);
  assert.equal(points(true, 10000), 750);
  assert.equal(points(true, 60000), 500);

  const ranks = ranking({ a: { nick: 'Ann', score: 700 }, b: { nick: 'Bo', score: 900 }, c: { nick: 'Cy', score: 700 } });
  assert.deepEqual(ranks.map((p) => [p.nick, p.rank]), [['Bo', 1], ['Ann', 2], ['Cy', 2]]);

  const { clock } = await import('../js/challenge.js');
  assert.equal(clock(83400), '1:23,4');
  const race = ranking({
    a: { nick: 'Ann', done: 10, ms: 90000 }, b: { nick: 'Bo', done: 7 }, c: { nick: 'Cy', done: 10, ms: 61000 }, d: { nick: 'Di', done: 9 },
  }, true, 10);
  assert.deepEqual(race.map((p) => [p.nick, p.rank, p.text]), [['Cy', 1, '1:01,0'], ['Ann', 2, '1:30,0'], ['Di', 3, '9/10'], ['Bo', 4, '7/10']]);

  const streets = ['A', 'B', 'C', 'D', 'E', 'F'].map((name, i) => ({ name, center: [50 + i * 0.001, 7] }));
  const qs = buildQuestions(streets, streets, 4);
  assert.equal(qs.length, 4);
  assert.equal(new Set(qs.map((q) => q.name)).size, 4);
  for (const q of qs.filter((x) => x.kind === 'name')) {
    assert.equal(q.options.length, 4);
    assert.ok(q.options.includes(q.name));
    assert.equal(new Set(q.options).size, 4);
  }

  let room = applyEvent(null, 'put', { path: '/', data: { q: { phase: 'lobby' } } });
  room = applyEvent(room, 'patch', { path: '/players/x', data: { nick: 'Ann', score: 0 } });
  room = applyEvent(room, 'patch', { path: '/', data: { q: { phase: 'ask', i: 0 } } });
  room = applyEvent(room, 'put', { path: '/players/x/score', data: 800 });
  assert.deepEqual(room, { q: { phase: 'ask', i: 0 }, players: { x: { nick: 'Ann', score: 800 } } });
  assert.equal(applyEvent(room, 'put', { path: '/', data: null }), null);
});

test('prepared area files: stable name, readable by the parsers', async () => {
  assert.equal(await osm.preparedFile('r3342139!r417461'), '6f941ad0a91fd73c.json');
  const { readFile } = await import('node:fs/promises');
  const index = JSON.parse(await readFile(new URL('../data/index.json', import.meta.url), 'utf8'));
  for (const entry of index) {
    assert.ok(osm.isValidDef(entry.def));
    assert.equal(entry.file, await osm.preparedFile(entry.def));
    const json = JSON.parse(await readFile(new URL('../data/' + entry.file, import.meta.url), 'utf8'));
    const streets = osm.parseStreets(json);
    assert.equal(streets.filter((s) => !s.outer || s.cls <= entry.level).length, entry.streets);
    assert.ok(Object.keys(osm.parseNumbers(json)).length > 0);
  }
});
