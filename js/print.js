// Printable flash cards: front = map with the street highlighted, back = its name.
// Maps are drawn as SVG from the street geometry, so they print sharp and without labels.
import { bboxOf, projector } from './geo.js';

const CARD_W = 105; // mm, A7 landscape: 8 cards per A4 page
const CARD_H = 74.25;
const MIN_HALF_WIDTH = 220; // metres of context around short streets

const esc = (s) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const pathOf = (lines, proj) =>
  lines
    .map((line) => 'M' + line.map((pt) => proj(pt).map((v) => v.toFixed(1)).join(' ')).join('L'))
    .join('');

/** Returns HTML for all cards. layout: "duplex" (fronts and backs on separate pages) or "fold". */
export function renderCards(area, layout, opts = {}) {
  const withLabels = !!opts.labels;
  const houseNumbers = (opts.numbers && area.numbers) || {};
  const all = bboxOf(area.streets.flatMap((s) => s.lines));
  const proj = projector((all[0] + all[2]) / 2, (all[1] + all[3]) / 2);
  const [x0, y1] = proj([all[0], all[1]]);
  const [x1, y0] = proj([all[2], all[3]]);
  const pad = Math.max(x1 - x0, y1 - y0) * 0.04;
  const overview = [x0 - pad, y0 - pad, x1 - x0 + 2 * pad, y1 - y0 + 2 * pad];

  // Projected geometry per street with connected ways joined, used for placing name labels.
  const sampled = withLabels
    ? area.streets.map((s) => ({ name: s.name, runs: chain(s.lines.map((l) => l.map(proj))) }))
    : [];

  // All streets once; every card references them via <use> to keep the page light.
  const defs =
    `<svg width="0" height="0" style="position:absolute"><defs><path id="lsn-all" d="${pathOf(
      area.streets.flatMap((s) => s.lines), proj)}"/></defs></svg>`;

  const front = (s) => {
    const [bx0, by1] = proj([s.bbox[0], s.bbox[1]]);
    const [bx1, by0] = proj([s.bbox[2], s.bbox[3]]);
    const cx = (bx0 + bx1) / 2;
    const cy = (by0 + by1) / 2;
    const ratio = CARD_W / CARD_H;
    const halfW = Math.max(MIN_HALF_WIDTH, ((bx1 - bx0) / 2) * 1.3, ((by1 - by0) / 2) * 1.3 * ratio);
    const halfH = halfW / ratio;
    const d = pathOf(s.lines, proj);
    const view = makeView(cx, cy, halfW, halfH);
    const nums = numbers((houseNumbers[s.name] || []).map(([n, lat, lon]) => [n, ...proj([lat, lon])]), view);
    const taken = [...nums.taken];
    const r = Math.max(overview[2], overview[3]) * 0.04;
    return `<div class="card front">
      <svg class="main" viewBox="${cx - halfW} ${cy - halfH} ${2 * halfW} ${2 * halfH}" preserveAspectRatio="xMidYMid slice">
        <use href="#lsn-all" class="ctx"/><path d="${d}" class="hl"/>
        ${withLabels ? labels(sampled, s.name, view, taken) : ''}${nums.svg}
      </svg>
      <svg class="inset" viewBox="${overview.join(' ')}" preserveAspectRatio="xMidYMid meet">
        <use href="#lsn-all" class="ctx"/><path d="${d}" class="hl"/>
        <circle cx="${cx}" cy="${cy}" r="${r}" class="spot"/>
      </svg>
      <span class="north">N ↑</span>
    </div>`;
  };
  const back = (s) => `<div class="card back"><span>${esc(s.name)}</span></div>`;
  const blank = '<div class="card"></div>';

  const pages = [];
  if (layout === 'fold') {
    for (let i = 0; i < area.streets.length; i += 4) {
      const rows = area.streets.slice(i, i + 4).map((s) => front(s) + back(s));
      pages.push(`<section class="sheet fold">${rows.join('')}</section>`);
    }
  } else {
    for (let i = 0; i < area.streets.length; i += 8) {
      const chunk = area.streets.slice(i, i + 8);
      const backs = [];
      // Swap the columns so that backs line up with their fronts when flipped on the long edge.
      for (let r = 0; r < chunk.length; r += 2) {
        backs.push(chunk[r + 1] ? back(chunk[r + 1]) : blank, back(chunk[r]));
      }
      pages.push(`<section class="sheet">${chunk.map(front).join('')}</section>`);
      pages.push(`<section class="sheet">${backs.join('')}</section>`);
    }
  }
  return defs + pages.join('');
}

// ---------- labels for the surrounding streets ------------------------------------------------

const FONT_MM = 2.3;
const INSET_MM = [34, 26]; // area covered by the overview map in the top right corner

/** Join ways of one street that share end points, so labels get long stretches to sit on. */
function chain(lines) {
  const rest = lines.map((l) => [...l]);
  const out = [];
  const same = (a, b) => Math.abs(a[0] - b[0]) < 0.5 && Math.abs(a[1] - b[1]) < 0.5;
  while (rest.length) {
    let cur = rest.pop();
    for (let grown = true; grown; ) {
      grown = false;
      for (let i = 0; i < rest.length; i++) {
        const l = rest[i];
        if (same(cur[cur.length - 1], l[0])) cur = cur.concat(l.slice(1));
        else if (same(cur[cur.length - 1], l[l.length - 1])) cur = cur.concat([...l].reverse().slice(1));
        else if (same(cur[0], l[l.length - 1])) cur = l.concat(cur.slice(1));
        else if (same(cur[0], l[0])) cur = [...l].reverse().concat(cur.slice(1));
        else continue;
        rest.splice(i, 1);
        grown = true;
        break;
      }
    }
    out.push(cur);
  }
  return out;
}

/** Points every `step` metres along a polyline. */
function resample(line, step) {
  const pts = [line[0]];
  let carry = 0;
  for (let i = 1; i < line.length; i++) {
    const [ax, ay] = line[i - 1];
    const [bx, by] = line[i];
    const len = Math.hypot(bx - ax, by - ay);
    for (let d = step - carry; d <= len; d += step) pts.push([ax + ((bx - ax) * d) / len, ay + ((by - ay) * d) / len]);
    carry = (carry + len) % step;
  }
  return pts;
}

/** Scale and visibility test for one card; coordinates are metres. */
function makeView(cx, cy, halfW, halfH) {
  const mm = (2 * halfW) / CARD_W; // metres per printed millimetre
  const fs = FONT_MM * mm;
  const edge = 1.5 * mm;
  const inView = ([x, y]) =>
    Math.abs(x - cx) < halfW - edge &&
    Math.abs(y - cy) < halfH - edge &&
    !(x > cx + halfW - INSET_MM[0] * mm && y < cy - halfH + INSET_MM[1] * mm);
  const near = (pts, others, dist) =>
    pts.some(([x, y]) => others.some(([ox, oy]) => Math.abs(x - ox) < dist && Math.abs(y - oy) < dist && Math.hypot(x - ox, y - oy) < dist));
  return { mm, fs, step: fs / 2, inView, near };
}

/**
 * A readable selection of house numbers at their houses: first and last, then every tenth and
 * every fifth as far as there is room. `list` holds [number, x, y].
 */
function numbers(list, view) {
  const { fs, inView, near } = view;
  const size = fs * 0.9;
  const byInt = new Map();
  for (const [label, x, y] of list) {
    const n = parseInt(label, 10);
    // Prefer the plain number over variants like "12a".
    if (!Number.isNaN(n) && (!byInt.has(n) || label === String(n))) byInt.set(n, [x, y]);
  }
  const all = [...byInt.keys()].sort((a, b) => a - b);
  const order = [
    all[0], all[all.length - 1],
    ...all.filter((n) => n % 10 === 0),
    ...all.filter((n) => n % 5 === 0),
    ...all.filter((n) => n === 1 || n === 2),
  ];
  const taken = [];
  const done = new Set();
  let svg = '';
  for (const n of order) {
    if (n === undefined || done.has(n)) continue;
    const [x, y] = byInt.get(n);
    // A number is about two glyphs wide; reserve that much room around its centre.
    const box = [[x - size * 0.5, y], [x, y], [x + size * 0.5, y]];
    if (!box.every(inView) || near(box, taken, size * 1.5)) continue;
    done.add(n);
    taken.push(...box);
    svg += `<text class="num" font-size="${size.toFixed(2)}" stroke-width="${(size * 0.3).toFixed(2)}" x="${x.toFixed(1)}" y="${y.toFixed(1)}">${n}</text>`;
  }
  return { svg, taken };
}

/**
 * Name labels for all streets around the highlighted one. Each label is a straight piece of text
 * laid along its street; positions that would run out of the card, into the overview map, over
 * the highlighted street or over another label are skipped.
 */
function labels(sampled, ownName, view, taken) {
  const { fs, step, inView, near } = view;
  const own = sampled.find((s) => s.name === ownName).runs.flatMap((l) => resample(l, step));
  const out = [];

  for (const street of sampled) {
    if (street.name === ownName) continue;
    const width = street.name.length * fs * 0.52;
    const half = Math.ceil(width / 2 / step);
    // Stretches of this street that lie inside the card, longest first.
    const pieces = [];
    for (const line of street.runs) {
      let run = [];
      for (const pt of [...resample(line, step), null]) {
        if (pt && inView(pt)) run.push(pt);
        else {
          if (run.length * step >= width * 0.7) pieces.push(run);
          run = [];
        }
      }
    }
    pieces.sort((a, b) => b.length - a.length);

    search: for (const piece of pieces) {
      for (const f of [0.5, 0.35, 0.65, 0.2, 0.8]) {
        const i = Math.round((piece.length - 1) * f);
        const a = piece[Math.max(0, i - half)];
        const b = piece[Math.min(piece.length - 1, i + half)];
        let angle = Math.atan2(b[1] - a[1], b[0] - a[0]);
        if (Math.cos(angle) < 0) angle += Math.PI; // keep the text upright
        const [mx, my] = piece[i];
        const box = [];
        for (let t = -width / 2; t <= width / 2; t += step) box.push([mx + Math.cos(angle) * t, my + Math.sin(angle) * t]);
        if (!box.every(inView) || near(box, own, fs * 0.9) || near(box, taken, fs * 1.15)) continue;
        taken.push(...box);
        const deg = ((angle * 180) / Math.PI).toFixed(1);
        out.push(
          `<text class="lbl" font-size="${fs.toFixed(2)}" stroke-width="${(fs * 0.28).toFixed(2)}" ` +
            `transform="translate(${mx.toFixed(1)} ${my.toFixed(1)}) rotate(${deg})">${esc(street.name)}</text>`
        );
        break search;
      }
    }
  }
  return out.join('');
}
