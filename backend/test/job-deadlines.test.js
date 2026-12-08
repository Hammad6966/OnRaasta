const { test, before, after, beforeEach, mock } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { randomBytes } = require('node:crypto');
process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = randomBytes(32).toString('hex');
const f = require('./fixtures'); f.install(mock); const { ids } = f;
const { signAccessToken } = require('../src/services/access.service');
const deadlines = require('../src/services/job-deadlines.service');
const tracking = require('../src/services/job-tracking.service');
const { apiLimiter } = require('../src/middleware/rate-limit.middleware');
const events = [];
mock.method(require('../src/models/Notification'), 'create', async event => {
  events.push(event);
  return { ...event, _id: ids.otherJob };
});
const server = http.createServer(require('../src/app'));
let base;
before(async () => { await new Promise(resolve => server.listen(0, '127.0.0.1', resolve)); base = `http://127.0.0.1:${server.address().port}/api`; });
after(async () => { await new Promise(resolve => server.close(resolve)); mock.restoreAll(); });
beforeEach(() => {
  f.reset('fixture'); events.length = 0; tracking.clearCache(); apiLimiter.resetKey('127.0.0.1');
  for (const key of ['JOB_REQUEST_TTL_MINUTES', 'JOB_BID_TTL_MINUTES', 'JOB_ARRIVAL_RADIUS_METERS', 'JOB_ARRIVAL_ALLOW_MANUAL']) delete process.env[key];
});
async function request(path, userId, method = 'GET', data) {
  const user = f.data().User.find(row => row._id === userId);
  const response = await fetch(base + path, { method, headers: {
    'Content-Type': 'application/json', ...(user ? { Authorization: `Bearer ${signAccessToken(user)}` } : {}),
  }, body: data === undefined ? undefined : JSON.stringify(data) });
  return { status: response.status, body: await response.json() };
}
const offer = { labourCost: 1000, partsCost: 0, totalCost: 1000, eta: 10 };
const submit = jobId => request('/bids', ids.mechanicUser, 'POST', { ...offer, jobId });
const accept = id => request(`/bids/${id}/accept`, ids.driver, 'PATCH');
const knownBid = (values = {}) => f.data().Bid.push({ ...offer, _id: ids.bid,
  mechanicId: ids.mechanic, jobId: ids.job, status: 'pending', ...values });

test('server sets configured deadlines only on new rows and caps bids at the request deadline', async () => {
  process.env.JOB_REQUEST_TTL_MINUTES = '2';
  process.env.JOB_BID_TTL_MINUTES = '5';
  const created = await request('/jobs', ids.driver, 'POST', { description: 'Flat tyre', location: { lat: 31, lng: 74 } });
  assert.equal(created.status, 201);
  assert.equal(f.data().Job[0].expiresAt, undefined);
  const job = created.body.data;
  assert.ok(Date.parse(job.expiresAt) > Date.now());
  const bid = await submit(job._id);
  assert.equal(bid.status, 201);
  assert.equal(bid.body.bid.expiresAt, job.expiresAt);
});

test('expired requests reject submission and assignment before the bounded sweep closes them', async () => {
  const now = new Date();
  f.data().Job[0].expiresAt = new Date(now - 10);
  knownBid();
  assert.equal((await submit(ids.job)).status, 409);
  assert.equal((await accept(ids.bid)).status, 409);
  assert.equal((await request(`/jobs/${ids.job}`, ids.driver)).body.requestExpired, true);
  assert.equal((await request(`/jobs/${ids.job}/opportunity`, ids.mechanicUser)).body.data.isOpen, false);
  assert.equal((await request(`/bids?jobId=${ids.job}`, ids.driver)).body.data[0].status, 'expired');
  await deadlines.sweep(now);
  await deadlines.sweep(now);
  assert.equal(f.data().Job[0].closureReason, 'request_expired');
  assert.equal(f.data().Job[0].status, 'cancelled');
  assert.equal(f.data().Bid[0].status, 'expired');
  assert.deepEqual(events.map(event => [event.recipientId, event.type]), [[ids.driver, 'job_expired'], [ids.mechanicUser, 'bid_expired']]);
});

test('independent bid expiry is terminal and does not cancel the request or reopen a duplicate', async () => {
  knownBid({ expiresAt: new Date(Date.now() - 100) });
  assert.equal((await accept(ids.bid)).status, 409);
  await deadlines.sweep();
  assert.equal(f.data().Bid[0].status, 'expired');
  assert.equal(f.data().Job[0].status, 'bidding');
  assert.equal((await submit(ids.job)).status, 409);
});

test('acceptance marks an overdue competing bid as expired and notifies its mechanic', async () => {
  knownBid();
  knownBid({ _id: ids.otherBid, mechanicId: ids.otherMechanic, expiresAt: new Date(Date.now() - 100) });
  assert.equal((await accept(ids.bid)).status, 200);
  assert.equal(f.data().Bid.find(b => b._id === ids.otherBid).status, 'expired');
  assert.ok(events.some(event => event.recipientId === ids.otherMechanicUser && event.type === 'bid_expired'));
  assert.ok(events.every(event => event.recipientId !== ids.otherMechanicUser || event.type !== 'bid_declined'));
});

test('only the bidding mechanic can withdraw a pending offer and its request stays dismissed', async () => {
  knownBid();
  const path = `/jobs/${ids.job}/decline`;
  assert.equal((await request(path, ids.driver, 'PATCH')).status, 403);
  assert.equal((await request(path, ids.otherMechanicUser, 'PATCH')).status, 403);
  assert.equal((await request(path, ids.mechanicUser, 'PATCH')).status, 200);
  assert.equal((await request(path, ids.mechanicUser, 'PATCH')).status, 200);
  assert.equal(f.data().Bid[0].status, 'withdrawn');
  assert.equal((await accept(ids.bid)).status, 409);
  assert.equal((await request(`/jobs/${ids.job}/opportunity`, ids.mechanicUser)).body.data.isOpen, false);
  assert.equal((await request(`/jobs/${ids.job}`, ids.driver)).body.data.dismissedMechanics, undefined);
  assert.deepEqual(events.map(event => [event.recipientId, event.type]), [[ids.driver, 'bid_withdrawn']]);
});

test('competing acceptance and expiry cannot both commit or expire an assigned or completed job', async () => {
  knownBid();
  const later = new Date(Date.now() + 60_000);
  f.data().Job[0].expiresAt = later;
  const [attempt, expiry] = await Promise.all([accept(ids.bid), deadlines.closeDueJob(ids.job, later)]);
  assert.ok(attempt.status === 200 && !expiry || attempt.status === 409 && expiry);
  const job = f.data().Job[0], bid = f.data().Bid[0];
  assert.ok(job.status === 'accepted' && bid.status === 'accepted' || job.status === 'cancelled' && bid.status === 'expired');
  if (job.status === 'accepted') {
    await deadlines.sweep(later);
    assert.equal(job.status, 'accepted');
    assert.equal(bid.status, 'accepted');
  }
  job.status = 'completed';
  await deadlines.sweep(later);
  assert.equal(job.status, 'completed');
});

test('default 50 m arrival rejects missing, stale and distant fixes, then accepts an authorized nearby fix', async () => {
  const job = f.data().Job[0];
  Object.assign(job, { status: 'en_route', mechanicId: ids.mechanic, acceptedBidId: ids.bid });
  const now = new Date();
  const path = `/jobs/${ids.job}/status`;
  const arrival = id => request(path, id, 'PATCH', { status: 'arrived' });
  const point = (lat, age) => ({ mechanicId: ids.mechanic, acceptedBidId: ids.bid, lat, lng: job.location.lng,
    accuracy: 5, observedAt: new Date(now - age), receivedAt: now, expiresAt: new Date(+now + 600000) });
  assert.equal((await arrival(ids.mechanicUser)).status, 409);
  f.data().Job[0].latestMechanicLocation = point(job.location.lat, 61000);
  assert.equal((await arrival(ids.mechanicUser)).status, 409);
  f.data().Job[0].latestMechanicLocation = point(job.location.lat + 0.0006, 0);
  process.env.JOB_ARRIVAL_ALLOW_MANUAL = 'true';
  assert.equal((await arrival(ids.mechanicUser)).status, 409);
  delete process.env.JOB_ARRIVAL_ALLOW_MANUAL;
  f.data().Job[0].latestMechanicLocation = point(job.location.lat + 0.0001, 0);
  assert.equal((await arrival(ids.otherMechanicUser)).status, 403);
  const arrived = await arrival(ids.mechanicUser);
  assert.equal(arrived.status, 200);
  assert.equal(arrived.body.job.arrivalVerification, 'gps_proximity');
  assert.equal((await request(`/jobs/${ids.job}/location`, ids.driver)).body.data.location, null);
});

test('opt-in fallback records manual override when no GPS fix is available', async () => {
  const job = f.data().Job[0];
  Object.assign(job, { status: 'en_route', mechanicId: ids.mechanic, acceptedBidId: ids.bid });
  process.env.JOB_ARRIVAL_ALLOW_MANUAL = 'true';
  const r = await request(`/jobs/${ids.job}/status`, ids.mechanicUser, 'PATCH', { status: 'arrived' });
  assert.equal(r.status, 200);
  assert.equal(r.body.job.arrivalVerification, 'manual_override');
});
