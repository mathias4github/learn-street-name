// Stand-in for the Firebase Realtime Database REST API (PUT/PATCH/GET/DELETE + event stream).
const http = require('http');
let root = {};
const streams = new Set();
const keysOf = (p) => p.replace(/\.json$/, '').split('/').filter(Boolean);
const getAt = (keys) => keys.reduce((n, k) => (n && typeof n === 'object' ? n[k] : undefined), root) ?? null;
function setAt(keys, value, merge) {
  if (!keys.length) { root = merge ? { ...root, ...value } : value || {}; return; }
  let n = root;
  for (const k of keys.slice(0, -1)) n = n[k] = n[k] && typeof n[k] === 'object' ? n[k] : {};
  const last = keys[keys.length - 1];
  if (merge) n[last] = { ...(n[last] && typeof n[last] === 'object' ? n[last] : {}), ...value };
  else if (value === null) delete n[last];
  else n[last] = value;
}
function notify(keys, type, data) {
  for (const s of streams) {
    const a = s.keys;
    if (keys.length >= a.length && a.every((k, i) => keys[i] === k)) {
      s.res.write(`event: ${type}\ndata: ${JSON.stringify({ path: '/' + keys.slice(a.length).join('/'), data })}\n\n`);
    } else if (keys.every((k, i) => a[i] === k)) {
      s.res.write(`event: put\ndata: ${JSON.stringify({ path: '/', data: getAt(a) })}\n\n`);
    }
  }
}
http.createServer((req, res) => {
  const cors = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Methods': '*', 'Access-Control-Allow-Headers': '*' };
  if (req.method === 'OPTIONS') { res.writeHead(204, cors); return res.end(); }
  const keys = keysOf(new URL(req.url, 'http://x').pathname);
  if (req.method === 'GET' && (req.headers.accept || '').includes('text/event-stream')) {
    res.writeHead(200, { ...cors, 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache' });
    res.write(`event: put\ndata: ${JSON.stringify({ path: '/', data: getAt(keys) })}\n\n`);
    const s = { keys, res }; streams.add(s); req.on('close', () => streams.delete(s)); return;
  }
  let body = '';
  req.on('data', (c) => (body += c));
  req.on('end', () => {
    const value = body ? JSON.parse(body) : null;
    if (req.method === 'PUT') { setAt(keys, value, false); notify(keys, 'put', value); }
    else if (req.method === 'PATCH') { setAt(keys, value, true); notify(keys, 'patch', value); }
    else if (req.method === 'DELETE') { setAt(keys, null, false); notify(keys, 'put', null); }
    res.writeHead(200, { ...cors, 'Content-Type': 'application/json' });
    res.end(JSON.stringify(req.method === 'GET' ? getAt(keys) : value));
  });
}).listen(8124);
