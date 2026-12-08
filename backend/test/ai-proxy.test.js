const { test, before, after, mock } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { randomBytes } = require('node:crypto');
process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = randomBytes(32).toString('hex');
const key = randomBytes(32).toString('hex');
process.env.INTERNAL_API_KEY = key;
const f = require('./fixtures'); f.install(mock); f.reset('fixture-only');
const { ids } = f;
const { signAccessToken } = require('../src/services/access.service');
const app = http.createServer(require('../src/app'));
const calls = [];
const cost = { min_pkr: 1000, max_pkr: 2000 };
const upstream = http.createServer(async (req, res) => {
  let body = '';
  for await (const chunk of req) body += chunk;
  calls.push({ path: req.url, key: req.headers['x-internal-api-key'],
    authorization: req.headers.authorization, body });
  if (req.headers['x-internal-api-key'] !== key) return res.writeHead(401).end();
  const url = new URL(req.url, 'http://fixture');
  const fault = url.searchParams.get('fault_class');
  if (fault === 'timeout') {
    res.writeHead(200, { 'Content-Type': 'application/json' }).write('{');
    const timer = setInterval(() => res.write(' '), 100);
    res.on('close', () => clearInterval(timer));
    return;
  }
  if (fault === 'upstream_failure') return res.writeHead(500).end('Private upstream detail');
  if (fault === 'redirect') return res.writeHead(302, { Location: '/redirect-destination' }).end();
  res.writeHead(200, { 'Content-Type': 'application/json' });
  if (url.pathname === '/estimate') {
    const known = fault === 'dead_battery';
    return res.end(JSON.stringify({ fault_class: known ? fault : 'unknown', currency: 'PKR',
      indicative: true, vehicle_scope: 'generic', cost_range: known ? cost : null, privateDetail: 'ignored' }));
  }
  res.end(JSON.stringify({ fault_class: 'unknown', confidence: 0.43, skill_required: 'General Mechanic',
    cost_range: cost, privateDetail: 'ignored' }));
});

const listen = server => new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
const origin = server => `http://127.0.0.1:${server.address().port}`;
before(async () => {
  await Promise.all([listen(app), listen(upstream)]);
  process.env.AI_SERVICE_URL = origin(upstream);
});
after(async () => {
  await Promise.all([app, upstream].map(server => new Promise(resolve => server.close(resolve))));
  mock.restoreAll();
});
function request(path, id = ids.driver, body, extra = {}) {
  const user = f.data().User.find(user => user._id === id);
  return fetch(origin(app) + '/api/ai' + path, { method: body === undefined ? 'GET' : 'POST',
    headers: { 'Content-Type': 'application/json', ...(user ? { Authorization: `Bearer ${signAccessToken(user)}` } : {}), ...extra }, body });
}

test('mobile proxy rejects unauthorized and non-driver requests before sending upstream', async () => {
  const initial = calls.length;
  assert.equal((await request('/diagnose/text', null, '{"text":"Battery"}')).status, 401);
  assert.equal((await request('/estimate?fault_class=dead_battery', ids.mechanicUser)).status, 403);
  assert.equal(calls.length, initial);
});

test('text preserves unknown/confidence and caches per driver without forwarding JWTs', async () => {
  const initial = calls.length;
  const body = JSON.stringify({ text: ' tyre puncture ' });
  for (const id of [ids.driver, ids.driver, ids.foreign]) {
    const response = await request('/diagnose/text', id, body, { 'X-Internal-API-Key': 'ignored-client-value' });
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('cache-control'), 'no-store');
    assert.deepEqual(await response.json(), { fault_class: 'unknown', confidence: 0.43,
      skill_required: 'General Mechanic', cost_range: cost });
  }
  assert.equal(calls.length - initial, 2);
  assert.ok(calls.slice(initial).every(call => call.key === key && !call.authorization &&
    JSON.parse(call.body).text === 'tyre puncture'));
});

test('estimate preserves known ranges, unknown null and rejects ambiguous or oversized inputs', async () => {
  const estimated = await request('/estimate?fault_class=dead_battery');
  assert.deepEqual(await estimated.json(), { fault_class: 'dead_battery', currency: 'PKR',
    indicative: true, vehicle_scope: 'generic', cost_range: cost });
  assert.equal((await (await request('/estimate?fault_class=unsupported')).json()).cost_range, null);
  const initial = calls.length;
  for (const query of ['', '?fault_class=x&fault_class=y', '?fault_class=' + 'x'.repeat(65)]) {
    assert.equal((await request('/estimate' + query)).status, 400);
  }
  for (const body of ['{broken', '{"text":" "}', '{"text":"\\ud800"}', JSON.stringify({ text: 'x'.repeat(2001) }),
    '{"text":"valid words","endpoint":"extra"}']) {
    assert.equal((await request('/diagnose/text', ids.driver, body)).status, 400);
  }
  assert.equal((await request('/diagnose/text', ids.driver, JSON.stringify({ text: 'x'.repeat(33000) }))).status, 413);
  assert.equal((await request('/diagnose/text', ids.driver, 'plain', { 'Content-Type': 'text/plain' })).status, 415);
  assert.equal(calls.length, initial);
});

test('upstream failures, redirects, timeouts and invalid service configuration fail closed', async () => {
  for (const fault of ['upstream_failure', 'redirect', 'timeout']) {
    const started = Date.now();
    const response = await request('/estimate?fault_class=' + fault);
    assert.equal(response.status, 503);
    assert.match((await response.json()).message, /choose a fault manually/);
    if (fault === 'timeout') assert.ok(Date.now() - started < 5000);
  }
  assert.equal(calls.some(call => call.path === '/redirect-destination'), false);
  process.env.INTERNAL_API_KEY = randomBytes(32).toString('hex');
  try {
    assert.equal((await request('/estimate?fault_class=dead_battery')).status, 503);
    const initial = calls.length;
    delete process.env.INTERNAL_API_KEY;
    assert.equal((await request('/estimate?fault_class=dead_battery')).status, 503);
    assert.equal(calls.length, initial);
  } finally { process.env.INTERNAL_API_KEY = key; }
});

test('AI quota is scoped to the authenticated driver', async () => {
  const id = 'f'.repeat(24);
  f.data().User.push({ ...f.data().User.find(user => user._id === ids.driver), _id: id });
  for (let i = 0; i < 30; i++) {
    const res = await request('/estimate?fault_class=dead_battery', id);
    assert.equal(res.status, 200);
    await res.text();
  }
  assert.equal((await request('/estimate?fault_class=dead_battery', id)).status, 429);
  assert.equal((await request('/estimate?fault_class=dead_battery', ids.foreign)).status, 200);
});
