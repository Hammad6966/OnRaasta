const { test, before, after, beforeEach, mock } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const crypto = require('node:crypto');
process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = crypto.randomBytes(32).toString('hex');
process.env.JWT_REFRESH_SECRET = crypto.randomBytes(32).toString('hex');
const fixtures = require('./fixtures');
const { ids } = fixtures;
fixtures.install(mock);

const Device = require('../src/models/PushDevice');
const Notification = require('../src/models/Notification');
const { signAccessToken } = require('../src/services/access.service');
const { notify } = require('../src/services/notification.service');
const fcm = require('../src/services/fcm.service');
const sessions = require('../src/services/refresh-session.service');
const server = http.createServer(require('../src/app'));
const id = n => n.toString(16).padStart(24, '0');
const install = n => n.toString(16).padStart(32, '0');
const token = n => `fixture_push_registration_${n}`;
let base, rows;

function matches(row, query) {
  return Object.entries(query).every(([key, value]) => {
    if (key === '$or') return value.some(filter => matches(row, filter));
    if (value && '$lt' in Object(value)) return row[key] < value.$lt;
    if (value && '$gt' in Object(value)) return row[key] > value.$gt;
    return String(row[key]) === String(value);
  });
}

mock.method(Device, 'createIndexes', async () => []);
mock.method(Device, 'findOneAndUpdate', async (filter, { $set }) => {
  const index = rows.findIndex(row => matches(row, filter));
  if (rows.some((row, i) => i !== index && (
    row._id === filter._id || row.token === $set.token || row.sessionId === $set.sessionId
  ))) throw Object.assign(new Error('duplicate'), { code: 11000 });
  const updated = { _id: filter._id, ...$set, updatedAt: new Date() };
  if (index < 0) rows.push(updated);
  else rows[index] = updated;
  return updated;
});
mock.method(Device, 'deleteOne', async filter => {
  const index = rows.findIndex(row => matches(row, filter));
  if (index >= 0) rows.splice(index, 1);
});
mock.method(Device, 'exists', async filter => rows.some(row => matches(row, filter)));
mock.method(Device, 'find', filter => ({ sort: () => ({ limit: limit => ({
  select: () => ({ lean: async () => rows.filter(row => matches(row, filter)).slice(0, limit) }),
}) }) }));

const user = userId => fixtures.data().User.find(row => row._id === userId);
function session(userId, n) {
  const row = { _id: id(n + 100), userId, role: user(userId).role, revokedAt: null,
    expiresAt: new Date(Date.now() + 600000), createdAt: new Date(1000 + n) };
  fixtures.data().RefreshSession.push(row);
  return row;
}
const register = (s, installation, value) => request(s, 'PUT', `/push-devices/${installation}`, { token: value });
async function request(session, method, path, body) {
  const response = await fetch(base + path, { method, headers: {
    'Content-Type': 'application/json', ...(session && {
      Authorization: `Bearer ${signAccessToken(user(session.userId), session._id)}`,
    }),
  }, body: JSON.stringify(body) });
  return { status: response.status, body: await response.json() };
}

before(async () => {
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  base = `http://127.0.0.1:${server.address().port}/api`;
});
after(async () => { await new Promise(resolve => server.close(resolve)); mock.restoreAll(); });
beforeEach(() => { fixtures.reset('unused'); rows = []; });

test('registration supports multiple devices, rotation and guarded account reassignment', async () => {
  const first = session(ids.driver, 1);
  const second = session(ids.driver, 2);
  const newer = session(ids.mechanicUser, 3);
  assert.equal((await register(null, install(1), token(1))).status, 401);
  assert.equal((await register(first, 'bad-id', token(1))).status, 400);
  assert.deepEqual(await register(first, install(1), token(1)), { status: 200, body: { success: true } });
  assert.equal((await register(second, install(2), token(2))).status, 200);
  assert.equal((await register(newer, install(3), token(1))).status, 409);
  assert.equal((await register(first, install(1), token(4))).status, 200);
  assert.equal(rows.length, 2);
  assert.equal(rows[0].token, token(4));
  assert.equal((await register(newer, install(1), token(4))).status, 200);
  assert.equal((await register(first, install(1), token(1))).status, 409);
  await request(first, 'DELETE', `/push-devices/${install(1)}`);
  assert.deepEqual(rows.map(row => row.userId), [ids.mechanicUser, ids.driver]);
  await request(newer, 'DELETE', `/push-devices/${install(1)}`);
  assert.deepEqual(rows.map(row => row.userId), [ids.driver]);
});

test('delivery excludes revoked sessions, inactive accounts and other users', async () => {
  const first = session(ids.driver, 1);
  const second = session(ids.driver, 2);
  const third = session(ids.mechanicUser, 3);
  await register(first, install(1), token(1));
  await register(second, install(2), token(2));
  await register(third, install(3), token(3));
  second.revokedAt = new Date();
  const sent = [];
  const event = { id: ids.job, recipientId: ids.driver, role: 'user' };
  await fcm.deliver(event, async message => sent.push(message));
  assert.equal(sent.length, 1);
  assert.equal(sent[0].token, token(1));
  assert.deepEqual(sent[0].data, { notificationId: ids.job });
  assert.deepEqual(sent[0].notification, { title: 'OnRaasta', body: 'You have a new update.' });
  assert.equal(sent[0].android.notification.tag, ids.job);
  assert.equal(sent[0].android.notification.visibility, 'private');
  user(ids.driver).isActive = false;
  await fcm.deliver(event, async message => sent.push(message));
  assert.equal(sent.length, 1);
});

test('logout revokes the session and removes only its own device binding', async () => {
  const auth = await sessions.issue(user(ids.driver));
  const { sid } = sessions.decode(auth.refreshToken);
  const current = fixtures.data().RefreshSession[0];
  // Session timestamps are ordinarily managed by Mongoose.
  current._id = sid;
  current.createdAt = new Date();
  const other = session(ids.driver, 2);
  assert.equal((await register(current, install(1), token(1))).status, 200);
  assert.equal((await register(other, install(2), token(2))).status, 200);
  assert.equal((await request(null, 'POST', '/auth/logout', { refreshToken: auth.refreshToken })).status, 200);
  assert.deepEqual(rows.map(row => row._id), [install(2)]);
  assert.equal((await register(current, install(1), token(1))).status, 401);
});

test('transient send failures preserve bindings and invalid-token cleanup respects rotation', async () => {
  const s = session(ids.driver, 1);
  await register(s, install(1), token(1));
  const event = { id: ids.job, recipientId: ids.driver, role: 'user' };
  await fcm.deliver(event, async () => { throw new Error('simulated transport failure'); });
  assert.equal(rows.length, 1);
  const unregistered = Object.assign(new Error('simulated invalid token'), {
    code: 'messaging/registration-token-not-registered',
  });
  await fcm.deliver(event, async () => {
    await register(s, install(1), token(2));
    throw unregistered;
  });
  assert.deepEqual(rows.map(row => row.token), [token(2)]);
  await fcm.deliver(event, async () => { throw unregistered; });
  assert.equal(rows.length, 0);
});

test('push queues after persistence, and a pushed notification can only be fetched by its recipient', async t => {
  const owner = session(ids.driver, 1);
  const other = session(ids.foreign, 2);
  const saved = [];
  t.mock.method(Notification, 'create', async record => {
    const row = { ...record, _id: ids.job, createdAt: new Date(), readAt: null };
    saved.push(row);
    return row;
  });
  t.mock.method(Notification, 'findOne', async filter => saved.find(row => matches(row, filter)));
  const queued = t.mock.method(fcm, 'enqueue', event => {
    assert.equal(saved[0]._id, event.id);
  });
  await notify({ recipientId: ids.driver, role: 'user', type: 'chat_message',
    title: 'New job message', message: 'Your mechanic sent a message.' });
  assert.deepEqual(queued.mock.calls[0].arguments[0], {
    id: ids.job, recipientId: ids.driver, role: 'user',
  });
  assert.equal((await request(owner, 'GET', `/notifications/${ids.job}`)).body.data._id, ids.job);
  assert.equal((await request(other, 'GET', `/notifications/${ids.job}`)).status, 404);
});
