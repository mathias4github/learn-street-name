// Minimal client for the Firebase Realtime Database REST API: plain fetch for writes and
// Server-Sent Events for live updates, so no SDK is needed.
import { LIVE_DB } from './config.js';

const base = () => (localStorage.getItem('lsn.live') || LIVE_DB || '').replace(/\/+$/, '');
const url = (path) => `${base()}/${path}.json`;

export const enabled = () => base() !== '';

async function send(method, path, value) {
  const res = await fetch(url(path), { method, body: value === undefined ? undefined : JSON.stringify(value) });
  if (!res.ok) throw new Error(`live ${res.status}`);
  return res.json();
}
export const get = (path) => send('GET', path);
export const put = (path, value) => send('PUT', path, value);
export const patch = (path, value) => send('PATCH', path, value);
export const remove = (path) => send('DELETE', path);

/** Applies one streamed change to a local copy of the data and returns the new copy. */
export function applyEvent(root, type, { path, data }) {
  const keys = path.split('/').filter(Boolean);
  const setAt = (node, i, value, merge) => {
    if (i === keys.length) {
      if (!merge) return value;
      const out = { ...(node && typeof node === 'object' ? node : {}) };
      for (const [k, v] of Object.entries(value || {})) {
        if (v === null) delete out[k];
        else out[k] = v;
      }
      return out;
    }
    const out = { ...(node && typeof node === 'object' ? node : {}) };
    const child = setAt(out[keys[i]], i + 1, value, merge);
    if (child === null || child === undefined) delete out[keys[i]];
    else out[keys[i]] = child;
    return out;
  };
  return setAt(root, 0, data, type === 'patch');
}

/** Calls `onValue` with the current value at `path` now and after every change. Returns a stop function. */
export function listen(path, onValue, onState = () => {}) {
  const source = new EventSource(url(path));
  let value = null;
  const handle = (type) => (event) => {
    value = applyEvent(value, type, JSON.parse(event.data));
    onState(true);
    onValue(value);
  };
  source.addEventListener('put', handle('put'));
  source.addEventListener('patch', handle('patch'));
  source.onerror = () => onState(false); // the browser reconnects by itself
  return () => source.close();
}
