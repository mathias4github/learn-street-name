// Prepares an area in advance: downloads its streets once and stores them under data/, from where
// the apps load them instead of asking the public map servers.
//
//   node tools/build-area.mjs --area "Weißkirchen, Oberursel" [--around "Oberursel"] [--name "…"]
//                             [--level 2] [--without "Feldweg 1;Am Acker"]
//   node tools/build-area.mjs --refresh          (rebuild every area listed in data/index.json)
//
// --area and --around take a place to search for or an area id such as r3342139.
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { parseArgs } from 'node:util';
import * as osm from '../js/osm.js';

const DATA = new URL('../data/', import.meta.url);
const INDEX = new URL('index.json', DATA);
const AGENT = { 'User-Agent': 'learn-street-name area builder' };
const round = (v) => Math.round(v * 1e5) / 1e5;

async function resolve(text) {
  if (/^[rw]\d+$/.test(text)) return { def: text, name: text };
  const places = (await osm.searchPlaces(text, AGENT)).filter((p) => p.def);
  if (!places.length) throw new Error(`Für „${text}“ wurde kein Ort mit hinterlegter Grenze gefunden.`);
  console.log(`„${text}“ → ${places[0].label} (${places[0].def})`);
  return places[0];
}

/** Keeps only what the apps read, which makes the file several times smaller. */
function slim(json, without) {
  const skip = new Set(without.map((n) => n.toLowerCase()));
  const kept = new Set();
  const elements = [];
  for (const el of json.elements || []) {
    const tags = el.tags || {};
    if (el.type === 'count') elements.push({ type: 'count' });
    else if (el.geometry && tags.name && tags.highway) {
      if (skip.has(tags.name.trim().toLowerCase())) continue;
      kept.add(tags.name.trim());
      elements.push({
        type: 'way', id: el.id, tags: { name: tags.name, highway: tags.highway },
        geometry: el.geometry.map((p) => ({ lat: round(p.lat), lon: round(p.lon) })),
      });
    } else if (tags['addr:housenumber'] && tags['addr:street']) {
      const pos = el.center || el;
      if (pos.lat == null) continue;
      elements.push({
        type: 'node', id: el.id, lat: round(pos.lat), lon: round(pos.lon),
        tags: { 'addr:housenumber': tags['addr:housenumber'], 'addr:street': tags['addr:street'] },
      });
    }
  }
  // House numbers are only used for streets that are taught.
  return { elements: elements.filter((el) => !el.tags?.['addr:street'] || kept.has(el.tags['addr:street'].trim())) };
}

async function build(entry) {
  const raw = await osm.fetchArea(entry.def, { prepared: false, raw: true });
  const json = slim(raw, entry.without || []);
  const streets = osm.parseStreets(json);
  if (!streets.length) throw new Error(`In „${entry.name}“ wurden keine benannten Straßen gefunden.`);
  const file = await osm.preparedFile(entry.def);
  const text = JSON.stringify({ name: entry.name, def: entry.def, built: new Date().toISOString().slice(0, 10), ...json });
  await writeFile(new URL(file, DATA), text);
  const core = streets.filter((s) => !s.outer).length;
  console.log(`${entry.name}: ${core} Straßen${streets.length > core ? ` + ${streets.length - core} Hauptstraßen der Umgebung` : ''}, ${Math.round(text.length / 1024)} KB → data/${file}`);
  return { ...entry, file, streets: streets.filter((s) => !s.outer || s.cls <= entry.level).length, built: new Date().toISOString().slice(0, 10) };
}

const { values } = parseArgs({
  options: {
    area: { type: 'string' }, around: { type: 'string' }, name: { type: 'string' },
    level: { type: 'string', default: '2' }, without: { type: 'string', default: '' }, refresh: { type: 'boolean' },
  },
});
await mkdir(DATA, { recursive: true });
let index = [];
try {
  index = JSON.parse(await readFile(INDEX, 'utf8'));
} catch {}

try {
  if (values.refresh) {
    const next = [];
    for (const entry of index) {
      // A server hiccup must not throw away an area that was built before.
      next.push(await build(entry).catch((err) => (console.error(`${entry.name}: ${err.details?.join(' · ') || err.message}`), entry)));
    }
    index = next;
  } else {
    if (!values.area) throw new Error('Bitte --area angeben (Ort oder Gebietskennung).');
    const core = await resolve(values.area.trim());
    const around = values.around?.trim() ? await resolve(values.around.trim()) : null;
    const def = around ? `${core.def}!${around.def}` : core.def;
    const entry = await build({
      def,
      name: values.name?.trim() || (around ? `${core.name} + ${around.name}` : core.name),
      level: Math.min(3, Math.max(1, Number(values.level) || 2)),
      without: values.without.split(';').map((n) => n.trim()).filter(Boolean),
    });
    index = [...index.filter((e) => e.def !== def), entry];
  }
  index.sort((a, b) => a.name.localeCompare(b.name, 'de'));
  await writeFile(INDEX, JSON.stringify(index, null, 1) + '\n');
} catch (err) {
  console.error(err.details ? `Kartenserver nicht erreichbar: ${err.details.join(' · ')}` : err.message);
  process.exit(1);
}
