// Spaced repetition (Leitner boxes). Pure functions; state is a plain object keyed by street name.
//   box 0 = never asked, 1..5 = learning stages with growing pauses.

const DAY = 24 * 60 * 60 * 1000;
export const INTERVALS = [0, 0, 1 * DAY, 3 * DAY, 7 * DAY, 21 * DAY];
export const MAX_BOX = 5;
export const SESSION_SIZE = 10;
export const NEW_PER_SESSION = 5;

export function cardOf(state, name) {
  return state[name] || { box: 0, due: 0, right: 0, wrong: 0 };
}

/** Returns a new state with the answer for `name` recorded. */
export function answer(state, name, correct, now = Date.now()) {
  const c = { ...cardOf(state, name) };
  if (correct) {
    c.box = c.box === 0 ? 2 : Math.min(MAX_BOX, c.box + 1);
    c.right++;
  } else {
    c.box = 1;
    c.wrong++;
  }
  c.due = now + INTERVALS[c.box];
  return { ...state, [name]: c };
}

/**
 * Pick the streets for one session: due repetitions first (weakest first), then a few new
 * streets, then — so that learning is always possible — whatever is weakest overall.
 */
export function buildSession(names, state, now = Date.now(), rnd = Math.random) {
  const shuffled = shuffle(names, rnd);
  const due = shuffled
    .filter((n) => cardOf(state, n).box > 0 && cardOf(state, n).due <= now)
    .sort((a, b) => cardOf(state, a).box - cardOf(state, b).box);
  const fresh = shuffled.filter((n) => cardOf(state, n).box === 0);
  const later = shuffled
    .filter((n) => cardOf(state, n).box > 0 && cardOf(state, n).due > now)
    .sort((a, b) => cardOf(state, a).box - cardOf(state, b).box);

  const picked = due.slice(0, SESSION_SIZE - Math.min(NEW_PER_SESSION, fresh.length));
  for (const group of [fresh, due, later]) {
    for (const n of group) {
      if (picked.length >= SESSION_SIZE) break;
      if (!picked.includes(n)) picked.push(n);
    }
  }
  return shuffle(picked, rnd);
}

export function stats(names, state) {
  const boxes = new Array(MAX_BOX + 1).fill(0);
  for (const n of names) boxes[cardOf(state, n).box]++;
  const learned = boxes[4] + boxes[5];
  return { boxes, learned, total: names.length };
}

export function shuffle(arr, rnd = Math.random) {
  const a = [...arr];
  for (let i = a.length - 1; i > 0; i--) {
    const j = Math.floor(rnd() * (i + 1));
    [a[i], a[j]] = [a[j], a[i]];
  }
  return a;
}

/** Tolerant comparison for typed answers: case, ß/ss, "Str."/"Straße", spaces and hyphens. */
export function normalizeName(s) {
  return s
    .toLowerCase()
    .replace(/ß/g, 'ss')
    .replace(/strasse|str\./g, 'str')
    .replace(/[\s.\-–']/g, '');
}
