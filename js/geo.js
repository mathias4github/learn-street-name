// Pure geometry helpers (no DOM), shared by app, print view and tests.

const R = 6371000;
const rad = (d) => (d * Math.PI) / 180;

/** Local equirectangular projection to metres; y grows southwards (SVG-friendly). */
export function projector(lat0, lon0) {
  const k = Math.cos(rad(lat0));
  return ([lat, lon]) => [rad(lon - lon0) * R * k, -rad(lat - lat0) * R];
}

export function bboxOf(lines) {
  let s = 90, w = 180, n = -90, e = -180;
  for (const line of lines) {
    for (const [lat, lon] of line) {
      if (lat < s) s = lat;
      if (lat > n) n = lat;
      if (lon < w) w = lon;
      if (lon > e) e = lon;
    }
  }
  return [s, w, n, e];
}

export function centerOf(bbox) {
  return [(bbox[0] + bbox[2]) / 2, (bbox[1] + bbox[3]) / 2];
}

export function distMeters(a, b) {
  const p = projector((a[0] + b[0]) / 2, a[1]);
  const [x1, y1] = p(a);
  const [x2, y2] = p(b);
  return Math.hypot(x2 - x1, y2 - y1);
}

/** Distance from point p to segment a-b, all in the same planar units. */
export function distToSegment(p, a, b) {
  const dx = b[0] - a[0];
  const dy = b[1] - a[1];
  const len2 = dx * dx + dy * dy;
  let t = len2 ? ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / len2 : 0;
  t = Math.max(0, Math.min(1, t));
  return Math.hypot(p[0] - (a[0] + t * dx), p[1] - (a[1] + t * dy));
}

/** Distance from a planar point to a set of planar polylines. */
export function distToLines(p, lines) {
  let best = Infinity;
  for (const line of lines) {
    if (line.length === 1) best = Math.min(best, Math.hypot(p[0] - line[0][0], p[1] - line[0][1]));
    for (let i = 1; i < line.length; i++) {
      const d = distToSegment(p, line[i - 1], line[i]);
      if (d < best) best = d;
    }
  }
  return best;
}

// Google polyline encoding (precision 5) — keeps hand-drawn areas short in share links.
export function encodePolyline(points) {
  let out = '';
  let pLat = 0, pLon = 0;
  const enc = (v) => {
    v = v < 0 ? ~(v << 1) : v << 1;
    while (v >= 0x20) {
      out += String.fromCharCode((0x20 | (v & 0x1f)) + 63);
      v >>= 5;
    }
    out += String.fromCharCode(v + 63);
  };
  for (const [lat, lon] of points) {
    const a = Math.round(lat * 1e5);
    const b = Math.round(lon * 1e5);
    enc(a - pLat);
    enc(b - pLon);
    pLat = a;
    pLon = b;
  }
  return out;
}

export function decodePolyline(str) {
  const pts = [];
  let i = 0, lat = 0, lon = 0;
  const dec = () => {
    let res = 0, shift = 0, b;
    do {
      b = str.charCodeAt(i++) - 63;
      res |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20 && i < str.length + 1);
    return res & 1 ? ~(res >> 1) : res >> 1;
  };
  while (i < str.length) {
    lat += dec();
    lon += dec();
    pts.push([lat / 1e5, lon / 1e5]);
  }
  return pts;
}
