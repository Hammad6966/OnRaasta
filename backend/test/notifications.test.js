const { test, before, after, beforeEach, mock } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const crypto = require('node:crypto');
process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = crypto.randomBytes(32).toString('hex');

const fixtures = require('./fixtures');
const { ids } = fixtures;
fixtures.install(mock);
const Notification = require('../src/models/Notification');
const events = require('../src/services/notification-events.service');
const presence = require('../src/services/presence.service');
const { notify } = require('../src/services/notification.service');
const { signAccessToken } = require('../src/services/access.service');
const sockets = require('../src/socket/socket');
const server = http.createServer(require('../src/app'));
let base, rows;
const find = filter => rows.filter(row => Object.entries(filter).every(([key, value]) => row[key] === value));
const user = id => fixtures.data().User.find(row => row._id === id);
const job = () => fixtures.data().Job[0];

mock.method(Notification, 'create', async event => {
  if (event.dedupKey && find({ recipientId: event.recipientId, dedupKey: event.dedupKey }).length) {
    throw Object.assign(new Error('duplicate'), { code: 11000, keyPattern: { dedupKey: 1 } });
  }
  const createdAt = new Date(1000 + rows.length);
  const row = { ...event, _id: (100 + rows.length).toString(16).padStart(24, '0'),
    createdAt, updatedAt: createdAt, readAt: null };
  rows.push(row);
  return row;
});
mock.method(Notification, 'find', filter => ({
  sort: () => ({ skip: offset => ({ limit: limit => ({
    lean: async () => find(filter).toReversed().slice(offset, offset + limit),
  }) }) }),
}));
mock.method(Notification, 'countDocuments', async filter => find(filter).length);
mock.method(Notification, 'findOne', async filter => find(filter)[0]);
mock.method(Notification, 'findOneAndUpdate', async (filter, { $set }) => {
  const row = find(filter)[0];
  return row && Object.assign(row, $set);
});
mock.method(Notification, 'updateMany', async (filter, { $set }) => {
  const matched = find(filter);
  matched.forEach(row => Object.assign(row, $set));
  return { modifiedCount: matched.length };
});

before(async () => {
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  base = `http://127.0.0.1:${server.address().port}/api`;
});
after(async () => { await new Promise(resolve => server.close(resolve)); mock.restoreAll(); });
beforeEach(() => {
  rows = [];
  fixtures.reset('unused');
  presence.clear();
});

async function request(id, path = '/notifications', method = 'GET', body) {
  const response = await fetch(base + path, { method, headers: {
    ...(id ? { Authorization: `Bearer ${signAccessToken(user(id))}` } : {}),
    'Content-Type': 'application/json',
  }, body: JSON.stringify(body) });
  return { status: response.status, ...(await response.json()) };
}

test('offline persistence is paginated, scoped to the recipient, and validates requests', async () => {
  const bid = { _id: ids.bid, jobId: ids.job };
  await events.newBid(bid);
  await events.newBid(bid);
  await events.jobStatus({ ...job(), status: 'en_route' });
  assert.equal(sockets.getIo(), undefined);
  const first = await request(ids.driver, '/notifications?limit=1');
  assert.equal(first.status, 200);
  assert.equal(first.unreadCount, 2);
  assert.deepEqual(first.pagination, { page: 1, limit: 1, total: 2, hasMore: true });
  assert.equal(first.data[0].type, 'job_en_route');
  const second = await request(ids.driver, '/notifications?page=2&limit=1');
  assert.equal(second.data[0].type, 'bid_received');
  assert.equal(second.data[0].recipientId, undefined);
  assert.equal(second.data[0].dedupKey, undefined);
  assert.equal(second.pagination.hasMore, false);
  assert.equal((await request(ids.foreign)).unreadCount, 0);
  assert.equal((await request(ids.foreign, `/notifications/${second.data[0]._id}/read`, 'PATCH')).status, 404);
  assert.equal((await request(ids.driver, '/notifications?limit=51')).status, 400);
  assert.equal((await request(ids.driver, '/notifications?limit=1&limit=2')).status, 400);
  assert.equal((await request(ids.driver, '/notifications/invalid/read', 'PATCH')).status, 400);
  assert.equal((await request()).status, 401);
  assert.equal((await request(ids.admin)).status, 403);
});

test('mark-one is idempotent and mark-all leaves other recipients unread', async () => {
  await events.newBid({ _id: ids.bid, jobId: ids.job });
  await events.jobStatus({ ...job(), status: 'cancelled', mechanicId: ids.mechanic, acceptedBidId: ids.bid });
  const path = `/notifications/${rows[0]._id}/read`;
  const first = await request(ids.driver, path, 'PATCH');
  const again = await request(ids.driver, path, 'PATCH');
  assert.ok(first.data.readAt);
  assert.equal(again.data.readAt, first.data.readAt);
  assert.equal((await request(ids.driver)).unreadCount, 1);
  assert.equal((await request(ids.driver, '/notifications/read-all', 'PATCH')).data.modifiedCount, 1);
  assert.equal((await request(ids.driver, '/notifications/read-all', 'PATCH')).data.modifiedCount, 0);
  assert.equal((await request(ids.driver)).unreadCount, 0);
  assert.equal((await request(ids.mechanicUser)).unreadCount, 1);
});

test('nearby notifications use live radius and current approval and omit request details', async () => {
  async function online(id, lat) {
    const socket = { id, connected: true, handshake: { auth: { token: signAccessToken(user(id)) } },
      join() {}, leave() {}, emit() {} };
    await presence.online(socket, { id, role: 'mechanic' }, { lat, lng: 74 });
  }
  await online(ids.mechanicUser, 31.01);
  await online(ids.otherMechanicUser, 32);
  await assert.rejects(online(ids.unapprovedUser, 31.01), { status: 403 });
  const dispatched = [];
  const dispatch = entry => dispatched.push(entry.userId);
  await events.nearbyRequests(job(), dispatch);
  await events.nearbyRequests(job(), dispatch);
  assert.deepEqual(dispatched, [ids.mechanicUser, ids.mechanicUser]);
  assert.deepEqual(rows.map(row => [row.recipientId, row.type]), [[ids.mechanicUser, 'nearby_request']]);
  const openPath = `/jobs/${ids.job}/opportunity?details=true`;
  assert.equal((await request(ids.mechanicUser, openPath)).data.request.jobId, ids.job);
  assert.equal((await request(ids.otherMechanicUser, openPath)).status, 403);
  assert.ok(!JSON.stringify((await request(ids.mechanicUser)).data).includes(job().description));
  job().status = 'cancelled';
  assert.equal((await request(ids.mechanicUser, openPath)).data.isOpen, false);
});

test('bid submission and acceptance notify the driver and the correct mechanic accounts', async () => {
  const submit = id => request(id, '/bids', 'POST',
    { jobId: ids.job, labourCost: 500, totalCost: 500, eta: 15 });
  const winner = await submit(ids.mechanicUser);
  await submit(ids.otherMechanicUser);
  assert.equal(winner.status, 201);
  assert.equal((await request(ids.driver, `/bids/${winner.bid._id}/accept`, 'PATCH')).status, 200);
  assert.deepEqual(rows.map(row => [row.recipientId, row.type]), [
    [ids.driver, 'bid_received'], [ids.driver, 'bid_received'], [ids.driver, 'assignment_confirmed'],
    [ids.mechanicUser, 'bid_accepted'], [ids.otherMechanicUser, 'bid_declined'],
  ]);
});

test('chat is routed only to the counterpart and transport failure preserves the stored row', async t => {
  const deliver = t.mock.method(sockets, 'publishNotification', async () => {
    throw new Error('transport failed');
  });
  const assignment = { userId: ids.driver, mechanicUserId: ids.mechanicUser, mechanicId: ids.mechanic };
  await events.chat({ _id: ids.bid, jobId: ids.job, text: 'Private text' },
    { id: ids.mechanicUser, role: 'mechanic' }, assignment);
  await events.chat({ _id: ids.otherBid, jobId: ids.job },
    { id: ids.driver, role: 'user' }, assignment);
  fixtures.data().Mechanic[0].isApproved = false;
  await events.chat({ _id: ids.otherJob, jobId: ids.job },
    { id: ids.driver, role: 'user' }, assignment);
  await notify({ role: 'mechanic', recipientId: ids.mechanic, type: 'test' });
  assert.deepEqual(rows.map(row => row.recipientId), [ids.driver, ids.mechanicUser]);
  assert.equal(deliver.mock.callCount(), 2);
  assert.ok(!JSON.stringify(rows).includes('Private text'));
});
