const { test, before, beforeEach, after, mock } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const crypto = require('node:crypto');
process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = crypto.randomBytes(32).toString('hex');
const f = require('./fixtures');
const { ids } = f;
f.install(mock);
const Notification = require('../src/models/Notification');
const notices = [];
mock.method(Notification, 'create', async data => {
  notices.push(data);
  return { ...data, _id: ids.vehicle };
});
const sockets = require('../src/socket/socket');
const delivery = [];
mock.method(sockets, 'publishNotification', async (id, role, event) => delivery.push({ id, role, event }));
mock.method(sockets, 'publishJobStatus', async job => delivery.push({ status: job.status, id: job._id }));
const { signAccessToken } = require('../src/services/access.service');
const { apiLimiter } = require('../src/middleware/rate-limit.middleware');
const server = http.createServer(require('../src/app'));
let base;
before(async () => {
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  base = `http://127.0.0.1:${server.address().port}/api`;
});
after(async () => { await new Promise(resolve => server.close(resolve)); mock.restoreAll(); });
beforeEach(() => {
  f.reset('unused-fixture-hash');
  apiLimiter.resetKey('127.0.0.1');
  notices.length = 0; delivery.length = 0;
  Object.assign(f.data().Job[0], { status: 'in_progress', mechanicId: ids.mechanic, acceptedBidId: ids.bid,
    statusVersion: 4, latestMechanicLocation: { lat: 31, lng: 74 } });
  f.data().Bid.push({ _id: ids.bid, jobId: ids.job, mechanicId: ids.mechanic, status: 'accepted',
    labourCost: 1500, partsCost: 500, totalCost: 2000 });
});
async function hit(path, actor, method = 'GET', payload) {
  const user = f.data().User.find(row => row._id === actor);
  const response = await fetch(base + path, { method, headers: { 'Content-Type': 'application/json',
    ...(user ? { Authorization: `Bearer ${signAccessToken(user)}` } : {}) },
  ...(payload === undefined ? {} : { body: JSON.stringify(payload) }) });
  return { status: response.status, body: await response.json() };
}
const draft = { jobId: ids.job, reason: 'Repair concern', description: 'Private case description' };
const raise = (actor = ids.driver, payload = draft) => hit('/disputes', actor, 'POST', payload);
const jobCase = actor => hit(`/disputes/job/${ids.job}`, actor);
const admin = (id, action, payload, actor = ids.admin) =>
  hit(`/admin/disputes/${id}/${action}`, actor, 'PATCH', payload);
const decision = { decision: 'mechanic', explanation: 'Reviewed the submitted case' };

test('only the authenticated owner can file on an in-progress confirmed assignment', async () => {
  assert.equal((await hit('/disputes', null, 'POST', draft)).status, 401);
  assert.equal((await raise(ids.mechanicUser)).status, 403);
  assert.equal((await raise(ids.foreign)).status, 403);
  for (const status of ['pending', 'en_route', 'arrived', 'completed', 'cancelled']) {
    f.data().Job[0].status = status;
    assert.equal((await raise()).status, 409);
  }
  f.data().Job[0].status = 'in_progress';
  f.data().Bid[0].jobId = ids.otherJob;
  assert.equal((await raise()).status, 409);
  f.data().Bid[0].jobId = ids.job;
  assert.equal((await raise(ids.driver, { ...draft, description: 'x'.repeat(2001) })).status, 400);
  assert.equal((await raise(ids.driver, { ...draft, raisedBy: ids.foreign })).status, 400);
  assert.equal((await raise(ids.driver, { ...draft, jobId: 'malformed' })).status, 400);
  assert.deepEqual((await jobCase(ids.driver)).body.data, { dispute: null, canRaise: true });
  assert.deepEqual((await jobCase(ids.mechanicUser)).body.data, { dispute: null, canRaise: false });
});

test('filing is atomic and unique, participant reads and notifications are isolated', async () => {
  const attempts = await Promise.all([raise(), raise()]);
  assert.deepEqual(attempts.map(r => r.status).sort(), [201, 409]);
  assert.equal(f.data().Dispute.length, 1);
  const job = f.data().Job[0];
  assert.equal(job.status, 'disputed');
  assert.equal(job.statusVersion, 5);
  assert.equal(job.latestMechanicLocation, null);
  for (const account of [ids.driver, ids.mechanicUser]) {
    const view = (await jobCase(account)).body.data;
    assert.equal(view.dispute.description, draft.description);
    assert.equal(view.canRaise, false);
    assert.equal(view.dispute.raisedBy, undefined);
  }
  assert.equal((await jobCase(ids.foreign)).status, 403);
  assert.equal((await jobCase(ids.otherMechanicUser)).status, 403);
  f.data().Mechanic[0].isApproved = false;
  assert.equal((await jobCase(ids.mechanicUser)).status, 403);
  assert.deepEqual(notices.map(row => String(row.recipientId)).sort(), [ids.driver, ids.mechanicUser].sort());
  assert.ok(notices.every(row => row.dedupKey.startsWith('dispute_open:')));
  assert.ok(delivery.every(row => !JSON.stringify(row).includes(draft.description)));
  assert.equal(delivery.filter(row => row.status === 'disputed').length, 1);
  assert.ok(f.models.Dispute.schema.indexes().some(([keys, options]) => keys.jobId === 1 && options.unique));
});

test('a dispute and normal completion cannot both commit against the same job', async () => {
  const [filing, completion] = await Promise.all([raise(), hit(`/jobs/${ids.job}/status`, ids.mechanicUser,
    'PATCH', { status: 'completed', expectedStatus: 'in_progress', expectedVersion: 4 })]);
  const job = f.data().Job[0];
  if (filing.status === 201) {
    assert.equal(completion.status, 409);
    assert.equal(job.status, 'disputed');
    assert.equal(job.accounting, undefined);
    assert.equal(f.data().Dispute.length, 1);
  } else {
    assert.equal(filing.status, 409);
    assert.equal(completion.status, 200);
    assert.equal(job.status, 'completed');
    assert.equal(job.accounting.commissionMinor, 30000);
    assert.equal(f.data().Dispute.length, 0);
  }
});

test('Admin review and mechanic-favouring resolution are guarded, audited once and book the existing commission', async () => {
  const { id } = (await raise()).body.data;
  assert.equal((await hit('/admin/disputes', ids.driver)).status, 403);
  assert.equal((await hit(`/admin/disputes/${id}`, ids.mechanicUser)).status, 403);
  assert.equal((await admin(id, 'review', {}, ids.driver)).status, 403);
  assert.equal((await hit('/admin/disputes?limit=51', ids.admin)).status, 400);
  assert.equal((await hit('/admin/disputes?page=201', ids.admin)).status, 400);
  assert.equal((await hit('/admin/disputes?status=invalid', ids.admin)).status, 400);
  assert.equal((await hit('/admin/disputes?status=open&page=1&limit=1', ids.admin)).body.pagination.total, 1);
  assert.equal((await hit('/admin/stats', ids.admin)).body.data.activeDisputes, 1);
  assert.equal((await admin(id, 'resolve', decision)).status, 409);
  assert.equal((await admin(id, 'review', {})).body.data.status, 'under_review');
  assert.equal((await admin(id, 'review', {})).status, 409);
  assert.equal((await admin(id, 'resolve', { decision: 'driver', explanation: '  ' })).status, 400);
  assert.equal((await admin(id, 'resolve', { ...decision, decision: 'refund' })).status, 400);
  assert.equal((await hit(`/jobs/${ids.job}/status`, ids.admin, 'PATCH', { status: 'cancelled', reason: 'Cannot bypass dispute' })).status, 409);
  assert.equal((await hit(`/jobs/${ids.job}/status`, ids.mechanicUser, 'PATCH', { status: 'completed' })).status, 409);
  assert.equal((await admin(id, 'resolve', decision)).status, 200);
  assert.equal((await admin(id, 'resolve', { ...decision, decision: 'driver' })).status, 409);
  const data = f.data();
  assert.equal(data.Job[0].status, 'completed');
  assert.equal(data.Job[0].accounting.commissionMinor, 30000);
  assert.equal(data.Job[0].accounting.netMinor, 170000);
  assert.equal(data.Bid[0].status, 'accepted');
  assert.equal((await hit('/admin/stats', ids.admin)).body.data.activeDisputes, 0);
  const detail = (await hit(`/admin/disputes/${id}`, ids.admin)).body.data;
  assert.equal(detail.job.bid.id, ids.bid);
  assert.equal(detail.driver.name, 'user');
  assert.equal(detail.driver.phone, undefined);
  assert.equal(detail.job.location, undefined);
  assert.deepEqual(detail.audit.map(log => log.action), ['dispute_review_started', 'dispute_resolved']);
  assert.equal(detail.audit[1].next.jobStatus, 'completed');
  assert.equal((await jobCase(ids.mechanicUser)).body.data.dispute.explanation, decision.explanation);
  assert.equal(notices.length, 6);
  assert.equal(new Set(notices.map(row => `${row.recipientId}:${row.dedupKey}`)).size, 6);
});

test('competing Admin decisions persist exactly the winning case, job outcome and audit', async () => {
  const { id } = (await raise()).body.data;
  await admin(id, 'review', {});
  const outcomes = await Promise.all([admin(id, 'resolve', decision),
    admin(id, 'resolve', { ...decision, decision: 'driver' })]);
  assert.deepEqual(outcomes.map(row => row.status).sort(), [200, 409]);
  const winner = outcomes.find(row => row.status === 200).body.data.decision;
  assert.equal(f.data().Dispute[0].decision, winner);
  assert.equal(f.data().Job[0].status, winner === 'driver' ? 'cancelled' : 'completed');
  assert.equal(f.data().AdminLog.length, 2);
  assert.equal(f.data().AdminLog[1].next.decision, winner);
  assert.equal(notices.filter(row => row.type === 'dispute_resolved').length, 2);
});

test('failed audit rolls back the case and financial writes; a Driver outcome cancels without booking', async () => {
  const { id } = (await raise()).body.data;
  const actual = f.models.AdminLog.create;
  let failAudit = true;
  const injected = mock.method(f.models.AdminLog, 'create', (...args) => {
    if (failAudit) throw new Error('Simulated audit failure');
    return actual(...args);
  });
  try {
    assert.equal((await admin(id, 'review', {})).status, 500);
    assert.equal(f.data().Dispute[0].status, 'open');
    failAudit = false;
    assert.equal((await admin(id, 'review', {})).status, 200);
    failAudit = true;
    assert.equal((await admin(id, 'resolve', decision)).status, 500);
    assert.equal(f.data().Dispute[0].status, 'under_review');
    assert.equal(f.data().Job[0].status, 'disputed');
    assert.equal(f.data().Job[0].accounting, undefined);
    assert.equal(f.data().AdminLog.length, 1);
    assert.equal(notices.length, 4);
    failAudit = false;
    assert.equal((await admin(id, 'resolve', { ...decision, decision: 'driver' })).status, 200);
    assert.equal(f.data().Job[0].status, 'cancelled');
    assert.equal(f.data().Job[0].closureReason, 'dispute_resolved');
    assert.equal(f.data().Job[0].accounting, undefined);
    assert.equal(f.data().Bid[0].status, 'accepted');
    assert.equal(f.data().AdminLog[1].next.decision, 'driver');
    assert.equal((await raise()).status, 409);
    const review = await hit(`/jobs/${ids.job}/review`, ids.driver, 'POST', { stars: 5 });
    assert.equal(review.status, 409);
  } finally { injected.mock.restore(); }
});
