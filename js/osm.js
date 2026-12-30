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

export function isValidDef(def) {
  return /^[rw]\d+$/.test(def) || (/^p.{4,}$/.test(def) && decodePolyline(def.slice(1)).length >= 3);
}

export function buildQuery(def) {
  const filter = `[highway~"^(${HIGHWAY_CLASSES.join('|')})$"][name]`;
  const addr = '["addr:housenumber"]["addr:street"]';
  const head = '[out:json][timeout:60];';
  let within;
  if (def[0] === 'p') {
    const poly = decodePolyline(def.slice(1)).map(([a, b]) => `${a} ${b}`).join(' ');
    within = `(poly:"${poly}")`;
  } else {
    // Classic area ids (relation + 3.6e9, way + 2.4e9) work on every Overpass server version.
    const areaId = (def[0] === 'r' ? 3600000000 : 2400000000) + Number(def.slice(1));
    within = '(area.a)';
    return `${head}area(${areaId})->.a;way${within}${filter};out geom;nwr${within}${addr};out tags center;`;
  }
  return `${head}way${within}${filter};out geom;nwr${within}${addr};out tags center;`;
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

/** Merge Overpass ways into one entry per street name. */
export function parseStreets(json) {
  const byName = new Map();
  for (const el of json.elements || []) {
    if (el.type !== 'way' || !el.geometry || !el.tags || !el.tags.name || !el.tags.highway) continue;
    const name = el.tags.name.trim();
    const line = el.geometry.map((g) => [round(g.lat), round(g.lon)]);
    if (line.length < 2) continue;
    if (!byName.has(name)) byName.set(name, []);
    byName.get(name).push(line);
  }
  return [...byName.entries()]
    .map(([name, lines]) => {
      const bbox = bboxOf(lines);
      return { name, lines, bbox, center: centerOf(bbox) };
    })
    .sort((a, b) => a.name.localeCompare(b.name, 'de'));
}

const round = (v) => Math.round(v * 1e5) / 1e5;

/** Downloads an area: { streets, numbers }. */
export async function fetchArea(def) {
  const body = 'data=' + encodeURIComponent(buildQuery(def));
  const failures = [];
  for (const url of OVERPASS) {
    const host = new URL(url).host;
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 90000);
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
      return { streets: parseStreets(json), numbers: parseNumbers(json) };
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
export async function searchPlaces(query) {
  const url = `${NOMINATIM}?format=jsonv2&limit=10&polygon_geojson=1&polygon_threshold=0.0003&accept-language=de&q=${encodeURIComponent(query)}`;
  const res = await fetch(url);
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
