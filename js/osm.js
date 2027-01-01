// OpenStreetMap access: place search (Nominatim) and street download (Overpass).
import { bboxOf, centerOf, decodePolyline, encodePolyline } from './geo.js';

const NOMINATIM = 'https://nominatim.openstreetmap.org/search';
const OVERPASS = [
  'https://overpass-api.de/api/interpreter',
  'https://overpass.private.coffee/api/interpreter',
  'https://maps.mail.ru/osm/tools/overpass/api/interpreter',
];

// Named roads open to vehicles, plus pedestrian zones. Footpaths, tracks etc. are left out.
export const HIGHWAY_CLASSES = [
  'trunk', 'primary', 'secondary', 'tertiary', 'unclassified',
  'residential', 'living_street', 'pedestrian', 'service', 'road',
];

/**
 * An area definition is a short string that also serves as id and share-link payload:
 *   "r123"  OSM relation   "w123"  OSM way (closed)   "p<polyline>"  hand-drawn polygon
 */
export function polygonDef(points) {
  return 'p' + encodePolyline(points);
}

const isSimpleDef = (def) =>
  /^[rw]\d+$/.test(def) || (/^p.{4,}$/.test(def) && decodePolyline(def.slice(1)).length >= 3);

/** "core" or "core!outer": the outer part is a surrounding boundary of which only main roads are learned. */
export function isValidDef(def) {
  const [core, outer, ...rest] = def.split('!');
  return !rest.length && isSimpleDef(core) && (outer === undefined || /^[rw]\d+$/.test(outer));
}

const MAIN_CLASSES = ['trunk', 'primary', 'secondary', 'tertiary'];
const areaId = (def) => (def[0] === 'r' ? 3600000000 : 2400000000) + Number(def.slice(1));

/**
 * One request with three parts, separated by "out count" markers: streets of the core area,
 * its house numbers, and (optionally) the main roads of the surrounding area.
 * Classic area ids (relation + 3.6e9, way + 2.4e9) work on every Overpass server version.
 */
export function buildQuery(def) {
  const [core, outer] = def.split('!');
  const named = (classes) => `[highway~"^(${classes.join('|')})$"][name]`;
  const addr = '["addr:housenumber"]["addr:street"]';
  let setup = '';
  let within = '(area.a)';
  if (core[0] === 'p') {
    within = `(poly:"${decodePolyline(core.slice(1)).map(([a, b]) => `${a} ${b}`).join(' ')}")`;
  } else setup = `area(${areaId(core)})->.a;`;
  let query = `[out:json][timeout:90];${setup}way${within}${named(HIGHWAY_CLASSES)};out geom;out count;`;
  query += `nwr${within}${addr};out tags center;out count;`;
  if (outer) query += `area(${areaId(outer)})->.b;way(area.b)${named(MAIN_CLASSES)};out geom;`;
  return query;
}

/** House numbers per street name: { "Hauptstraße": [["12a", lat, lon], ...] }. */
export function parseNumbers(json) {
  const byStreet = {};
  for (const el of json.elements || []) {
    const tags = el.tags || {};
    const pos = el.center || el;
    if (!tags['addr:housenumber'] || !tags['addr:street'] || el.geometry || pos.lat == null) continue;
    (byStreet[tags['addr:street'].trim()] ||= []).push([tags['addr:housenumber'].trim(), round(pos.lat), round(pos.lon)]);
  }
  return byStreet;
}

/** Importance of a road: 1 trunk/primary, 2 secondary, 3 tertiary, 4 everything else. */
const classOf = (highway) => ({ trunk: 1, primary: 1, secondary: 2, tertiary: 3 }[highway] || 4);

/**
 * Merge Overpass ways into one entry per street name. Each street gets its class (`cls`) and
 * `outer: true` if it lies only in the surrounding area, not in the core.
 */
export function parseStreets(json) {
  const byName = new Map();
  const seen = new Set();
  let part = 0; // 0 core streets, 1 house numbers, 2 main roads of the surrounding area
  for (const el of json.elements || []) {
    if (el.type === 'count') part++;
    if (el.type !== 'way' || !el.geometry || !el.tags || !el.tags.name || !el.tags.highway) continue;
    if (seen.has(el.id) && el.id !== undefined) continue; // core ways show up again in the outer part
    seen.add(el.id);
    const name = el.tags.name.trim();
    const line = el.geometry.map((g) => [round(g.lat), round(g.lon)]);
    if (line.length < 2) continue;
    if (!byName.has(name)) byName.set(name, { lines: [], cls: 4, outer: true });
    const street = byName.get(name);
    street.lines.push(line);
    street.cls = Math.min(street.cls, classOf(el.tags.highway));
    if (part < 2) street.outer = false;
  }
  return [...byName.entries()]
    .map(([name, { lines, cls, outer }]) => {
      const bbox = bboxOf(lines);
      const street = { name, lines, bbox, center: centerOf(bbox), cls };
      if (outer) street.outer = true;
      return street;
    })
    .sort((a, b) => a.name.localeCompare(b.name, 'de'));
}

const round = (v) => Math.round(v * 1e5) / 1e5;

/** Downloads an area: { streets, numbers }. */
/** File name under data/ for an area prepared in advance (see tools/build-area.mjs). */
export async function preparedFile(def) {
  const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(def));
  return [...new Uint8Array(hash)].slice(0, 8).map((b) => b.toString(16).padStart(2, '0')).join('') + '.json';
}

/** Areas prepared in advance are served with the app itself, so the map servers are not needed. */
async function fetchPrepared(def) {
  if (typeof document === 'undefined') return null;
  try {
    const res = await fetch(new URL('data/' + (await preparedFile(def)), document.baseURI), { cache: 'no-cache' });
    if (!res.ok) return null;
    const json = await res.json();
    const streets = parseStreets(json);
    return streets.length ? { streets, numbers: parseNumbers(json) } : null;
  } catch {
    return null;
  }
}

/** Areas prepared in advance, for offering them on the start page. */
export async function listPrepared() {
  try {
    const res = await fetch(new URL('data/index.json', document.baseURI), { cache: 'no-cache' });
    return res.ok ? await res.json() : [];
  } catch {
    return [];
  }
}

export async function fetchArea(def, { prepared = true, raw = false } = {}) {
  const ready = prepared && (await fetchPrepared(def));
  if (ready) return ready;
  const body = 'data=' + encodeURIComponent(buildQuery(def));
  const failures = [];
  for (const url of OVERPASS) {
    const host = new URL(url).host;
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 120000);
    try {
      const res = await fetch(url, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body,
        signal: ctrl.signal,
      });
      if (!res.ok) throw new Error('HTTP ' + res.status);
      const text = await res.text();
      let json;
      try {
        json = JSON.parse(text);
      } catch {
        // Overpass reports its own errors as an HTML page, sometimes even with status 200.
        const msg = /error[^<]*/i.exec(text.replace(/<[^>]+>/g, ' '));
        throw new Error(msg ? msg[0].trim().slice(0, 120) : 'keine gültige Antwort');
      }
      if (json.remark && !(json.elements || []).length) throw new Error(json.remark.slice(0, 120));
      return raw ? json : { streets: parseStreets(json), numbers: parseNumbers(json) };
    } catch (err) {
      failures.push(`${host}: ${err.name === 'AbortError' ? 'Zeitüberschreitung' : err.message}`);
    } finally {
      clearTimeout(timer);
    }
  }
  const error = new Error('overpass');
  error.details = failures;
  throw error;
}

/** Search places; results with a boundary (relation / closed way) can be used directly. */
export async function searchPlaces(query, headers = {}) {
  const url = `${NOMINATIM}?format=jsonv2&limit=10&polygon_geojson=1&polygon_threshold=0.0003&accept-language=de&q=${encodeURIComponent(query)}`;
  const res = await fetch(url, { headers });
  if (!res.ok) throw new Error('HTTP ' + res.status);
  return (await res.json()).map((r) => {
    const [s, n, w, e] = r.boundingbox.map(Number);
    const hasBoundary =
      (r.osm_type === 'relation' || r.osm_type === 'way') &&
      /Polygon$/.test(r.geojson?.type || '');
    return {
      label: r.display_name,
      name: r.name || r.display_name.split(',')[0],
      def: hasBoundary ? r.osm_type[0] + r.osm_id : null,
      geojson: hasBoundary ? r.geojson : null,
      center: [Number(r.lat), Number(r.lon)],
      bounds: [[s, w], [n, e]],
    };
  });
}
