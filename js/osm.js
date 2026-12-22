// OpenStreetMap access: place search (Nominatim) and street download (Overpass).
import { bboxOf, centerOf, decodePolyline, encodePolyline } from './geo.js';

const NOMINATIM = 'https://nominatim.openstreetmap.org/search';
const OVERPASS = [
  'https://overpass-api.de/api/interpreter',
  'https://overpass.private.coffee/api/interpreter',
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
  const head = '[out:json][timeout:60];';
  if (def[0] === 'p') {
    const poly = decodePolyline(def.slice(1)).map(([a, b]) => `${a} ${b}`).join(' ');
    return `${head}way(poly:"${poly}")${filter};out geom;`;
  }
  const type = def[0] === 'r' ? 'rel' : 'way';
  return `${head}${type}(${Number(def.slice(1))});map_to_area->.a;way(area.a)${filter};out geom;`;
}

/** Merge Overpass ways into one entry per street name. */
export function parseStreets(json) {
  const byName = new Map();
  for (const el of json.elements || []) {
    if (el.type !== 'way' || !el.geometry || !el.tags || !el.tags.name) continue;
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

export async function fetchStreets(def) {
  const body = 'data=' + encodeURIComponent(buildQuery(def));
  let lastError;
  for (const url of OVERPASS) {
    try {
      const res = await fetch(url, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body,
      });
      if (!res.ok) throw new Error('HTTP ' + res.status);
      return parseStreets(await res.json());
    } catch (err) {
      lastError = err;
    }
  }
  throw lastError;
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
