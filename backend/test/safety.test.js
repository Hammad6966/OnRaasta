const { test, before, after, beforeEach, mock } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const crypto = require('node:crypto');
process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = crypto.randomBytes(32).toString('hex');
const fixture = require('./fixtures');
const { ids } = fixture;
fixture.install(mock);
const Sos = require('../src/models/SosAlert');
const Share = require('../src/models/LocationShare');
const { signAccessToken } = require('../src/services/access.service');
const server = http.createServer(require('../src/app'));
let base, sequence;
const objectId = n => n.toString(16).padStart(24, '0');
const tables = model => fixture.data()[model.modelName];

function matches(row, filter) {
  return Object.entries(filter).every(([key, expected]) => {
    if (key === '$or') return expected.some(clause => matches(row, clause));
    if (key === '$and') return expected.every(clause => matches(row, clause));
    const actual = key.split('.').reduce((object, name) => object?.[name], row);
    if (expected && '$gt' in Object(expected)) return actual > expected.$gt;
    if (expected && '$lt' in Object(expected)) return actual < expected.$lt;
    if (expected && '$lte' in Object(expected)) return actual <= expected.$lte;
    return expected === null ? actual == null : String(actual) === String(expected);
  });
}

function query(run) {
  let limit = Infinity;
  const q = {
    select: () => q,
    sort: () => q,
    limit: value => { limit = value; return q; },
    then(resolve, reject) {
      return Promise.resolve().then(run)
        .then(value => Array.isArray(value) ? value.slice(0, limit) : value).then(resolve, reject);
    },
  };
  return q;
}

for (const Model of [Sos, Share]) {
  mock.method(Model, 'findOne', filter => query(() => tables(Model).find(row => matches(row, filter))));
  mock.method(Model, 'findById', id => Model.findOne({ _id: id }));
  mock.method(Model, 'find', filter => query(() => tables(Model).filter(row => matches(row, filter)).toReversed()));
  mock.method(Model, 'findOneAndUpdate', async (filter, { $set }, options) => {
    const row = tables(Model).find(row => matches(row, filter));
    if (row) return Object.assign(row, $set);
    if (options?.upsert) {
      const created = { _id: objectId(++sequence), ...$set };
      tables(Model).push(created);
      return created;
    }
    return null;
  });
}
mock.method(Sos, 'create', async input => {
  if (tables(Sos).some(row => row.userId === input.userId &&
      (row.requestId === input.requestId || row.status === 'active'))) {
    throw Object.assign(new Error('duplicate'), { code: 11000 });
  }
  const row = { ...input, _id: objectId(++sequence), createdAt: new Date() };
  tables(Sos).push(row);
  return row;
});

before(async () => {
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(async () => { await new Promise(resolve => server.close(resolve)); mock.restoreAll(); });
beforeEach(() => {
  fixture.reset('unused');
  fixture.data().SosAlert = [];
  fixture.data().LocationShare = [];
  sequence = 200;
  require('../src/middleware/rate-limit.middleware').apiLimiter.resetKey('127.0.0.1');
});

function account(id, session = false) {
  const user = fixture.data().User.find(row => row._id === id);
  if (!session) return { token: signAccessToken(user) };
  const row = { _id: objectId(++sequence), userId: id, role: user.role,
    revokedAt: null, expiresAt: new Date(Date.now() + 3600000) };
  fixture.data().RefreshSession.push(row);
  return { row, token: signAccessToken(user, row._id) };
}
async function request(path, actor, method = 'GET', data) {
  const result = await fetch(base + path, { method, headers: {
    'Content-Type': 'application/json', ...(actor ? { Authorization: `Bearer ${actor.token}` } : {}),
  }, body: JSON.stringify(data) });
  return { status: result.status, cache: result.headers.get('cache-control'), body: await result.json() };
}
const point = () => ({ lat: 31.51, lng: 74.33, accuracy: 20, observedAt: new Date().toISOString() });

test('SOS persists explicit missing GPS, deduplicates simultaneous requests and enforces ownership', async () => {
  const owner = account(ids.driver);
  const foreign = account(ids.foreign);
  assert.equal((await request('/api/sos', null, 'POST', {})).status, 401);
  assert.equal((await request('/api/sos', account(ids.mechanicUser), 'POST', {})).status, 403);
  assert.equal((await request('/api/sos', foreign, 'POST', { jobId: ids.job })).status, 404);
  const body = { requestId: 'repeated-safety-request-id', location: null };
  const pair = await Promise.all([request('/api/sos', owner, 'POST', body), request('/api/sos', owner, 'POST', body)]);
  assert.deepEqual(pair.map(r => r.status).sort(), [200, 201]);
  const id = pair[0].body.data._id;
  assert.equal(pair[1].body.data._id, id);
  assert.equal(pair[0].body.data.location, null);
  assert.equal(pair[0].body.data.locationUnavailable, true);
  assert.equal((await request('/api/sos/active', foreign)).body.data, null);
  assert.equal((await request(`/api/sos/${id}/cancel`, foreign, 'PATCH')).status, 404);
  const cancelled = await request(`/api/sos/${id}/cancel`, owner, 'PATCH');
  assert.equal(cancelled.body.data.status, 'cancelled');
  const retry = await request('/api/sos', owner, 'POST', body);
  assert.equal(retry.body.data.status, 'cancelled');
  assert.equal((await request('/api/sos', owner)).body.data.length, 1);
});

test('SOS validates coordinates, restricts Admin detail and audits one confirmed resolution', async () => {
  const owner = account(ids.driver);
  const admin = account(ids.admin);
  assert.equal((await request('/api/sos', owner, 'POST', { location: { ...point(), lat: 0, lng: 0 } })).status, 400);
  const record = await request('/api/sos', owner, 'POST', { jobId: ids.job, location: point() });
  const path = `/api/admin/sos/${record.body.data._id}`;
  assert.equal(record.status, 201);
  assert.equal((await request('/api/admin/sos', owner)).status, 403);
  const detail = await request(path, admin);
  assert.equal(detail.body.data.jobId, ids.job);
  assert.equal(detail.body.data.location.lat, 31.51);
  assert.equal(detail.body.data.driver.name, fixture.data().User[0].name);
  assert.equal(detail.cache, 'no-store');
  const resolve = () => request(`${path}/resolve`, admin, 'PATCH', { reason: 'Driver confirmed they are safe' });
  assert.equal((await resolve()).body.data.resolvedBy, ids.admin);
  assert.equal((await resolve()).status, 409);
  assert.equal(fixture.data().AdminLog.length, 1);
  assert.equal(fixture.data().AdminLog[0].action, 'sos_resolved');
});

test('temporary sharing returns only the latest point and honors revoke, expiry and session revocation', async () => {
  const owner = account(ids.driver, true);
  const foreign = account(ids.foreign, true);
  const session = account(ids.driver, true);
  const create = (actor = owner) => request('/api/location-shares', actor, 'POST', { minutes: 15 });
  const view = token => request('/share/location/status', null, 'POST', { token });
  const start = (await create()).body.data;
  const route = `/api/location-shares/${start._id}`;
  assert.equal(start.token.length, 43);
  assert.equal(tables(Share)[0].tokenHash, crypto.createHash('sha256').update(start.token).digest('hex'));
  assert.equal((await view(start.token)).body.data.location, null);
  assert.equal((await request(`${route}/location`, foreign, 'PATCH', point())).status, 404);
  assert.equal((await request(`${route}/location`, session, 'PATCH', point())).status, 404);
  assert.equal((await request(`${route}/location`, owner, 'PATCH', point())).body.data.accepted, true);
  const publicResult = await view(start.token);
  assert.equal(publicResult.cache, 'no-store');
  assert.deepEqual(publicResult.body.data.location, { lat: 31.51, lng: 74.33 });
  assert.deepEqual(Object.keys(publicResult.body.data).sort(), ['expiresAt', 'freshness', 'lastUpdateAt', 'location', 'status']);
  await request(route, foreign, 'DELETE');
  assert.equal((await view(start.token)).body.data.status, 'active');
  await request(route, owner, 'DELETE');
  assert.equal((await view(start.token)).body.data.location, null);
  assert.equal((await view(start.token)).body.data.status, 'ended');
  const expired = (await create()).body.data;
  tables(Share)[0].expiresAt = new Date(Date.now() - 1);
  assert.equal((await view(expired.token)).body.data.status, 'ended');
  const signed = (await create()).body.data;
  await request(`/api/location-shares/${signed._id}/location`, owner, 'PATCH', point());
  owner.row.revokedAt = new Date();
  assert.equal((await view(signed.token)).body.data.location, null);
  assert.equal((await view(signed.token)).body.data.status, 'ended');
});

test('creating a new temporary link invalidates its predecessor and keeps stale location clearly bounded', async () => {
  const driver = account(ids.foreign, true);
  const create = () => request('/api/location-shares', driver, 'POST', { minutes: 5 });
  const view = token => request('/share/location/status', null, 'POST', { token });
  assert.equal((await request('/api/location-shares', driver, 'POST', { minutes: 31 })).status, 400);
  const old = (await create()).body.data;
  const current = (await create()).body.data;
  assert.equal((await view(old.token)).body.data.status, 'ended');
  assert.equal((await request(`/api/location-shares/${old._id}/location`, driver, 'PATCH', point())).status, 404);
  await request(`/api/location-shares/${current._id}/location`, driver, 'PATCH', point());
  tables(Share)[0].location.observedAt = new Date(Date.now() - 90000);
  assert.equal((await view(current.token)).body.data.freshness, 'stale');
  tables(Share)[0].location.observedAt = new Date(Date.now() - 150000);
  assert.equal((await view(current.token)).body.data.location, null);
});

test('profile keeps contacts private and normalizes equivalent Pakistani phone numbers', async () => {
  const driver = account(ids.driver);
  const profile = '/api/users/profile';
  const contact = { name: 'Fixture Contact', phone: '0300-555-0123', relationship: 'Sibling' };
  assert.equal((await request(profile, driver, 'PATCH', { emergencyContacts: [contact,
    { ...contact, phone: '+923005550123' }] })).status, 400);
  assert.equal((await request(profile, account(ids.mechanicUser), 'PATCH', { emergencyContacts: [contact] })).status, 403);
  const saved = await request(profile, driver, 'PATCH', { emergencyContacts: [contact] });
  assert.deepEqual(saved.body.data.emergencyContacts, [{ ...contact, phone: '+923005550123' }]);
  assert.equal((await request(profile, account(ids.foreign))).body.data.emergencyContacts, undefined);
  assert.deepEqual((await request(profile, driver, 'PATCH', { emergencyContacts: [] })).body.data.emergencyContacts, []);
});
