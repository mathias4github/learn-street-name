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
export function renderCards(area, layout) {
  const all = bboxOf(area.streets.flatMap((s) => s.lines));
  const proj = projector((all[0] + all[2]) / 2, (all[1] + all[3]) / 2);
  const [x0, y1] = proj([all[0], all[1]]);
  const [x1, y0] = proj([all[2], all[3]]);
  const pad = Math.max(x1 - x0, y1 - y0) * 0.04;
  const overview = [x0 - pad, y0 - pad, x1 - x0 + 2 * pad, y1 - y0 + 2 * pad];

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
    const r = Math.max(overview[2], overview[3]) * 0.04;
    return `<div class="card front">
      <svg class="main" viewBox="${cx - halfW} ${cy - halfH} ${2 * halfW} ${2 * halfH}" preserveAspectRatio="xMidYMid slice">
        <use href="#lsn-all" class="ctx"/><path d="${d}" class="hl"/>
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
