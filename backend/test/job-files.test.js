const { test, before, beforeEach, after, mock } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const crypto = require('node:crypto');
const { inflateSync } = require('node:zlib');
const sharp = require('sharp');
process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = crypto.randomBytes(32).toString('hex');
const f = require('./fixtures');
const { ids } = f;
f.install(mock);
const { signAccessToken } = require('../src/services/access.service');
const { apiLimiter } = require('../src/middleware/rate-limit.middleware');
const { pricing, completedSnapshot } = require('../src/services/accounting.service');
const receipts = require('../src/services/job-receipt.service');
const server = http.createServer(require('../src/app'));
let base;
let image;
const jobPath = `/jobs/${ids.job}`;
const photos = `${jobPath}/photos`;
before(async () => {
  image = await sharp({ create: { width: 32, height: 24, channels: 3, background: '#345678' } })
    .withMetadata({ orientation: 6 })
    .withExifMerge({ IFD3: { GPSLatitudeRef: 'N', GPSLatitude: '31/1 0/1 0/1',
      GPSLongitudeRef: 'E', GPSLongitude: '74/1 0/1 0/1' } }).jpeg().toBuffer();
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  base = `http://127.0.0.1:${server.address().port}/api`;
});
after(async () => { await new Promise(resolve => server.close(resolve)); mock.restoreAll(); });
beforeEach(() => {
  f.reset('fixture');
  apiLimiter.resetKey('127.0.0.1');
});

function hit(path, actor, options = {}) {
  const user = f.data().User.find(row => row._id === actor);
  return fetch(base + path, { ...options, headers: {
    ...options.headers, ...(user ? { Authorization: `Bearer ${signAccessToken(user)}` } : {}),
  } });
}
function put(slot, bytes, actor = ids.driver) {
  const form = new FormData();
  form.append('file', new Blob([bytes], { type: 'image/jpeg' }), '../../do-not-use-this-name.jpg');
  return hit(`${photos}/slots/${slot}`, actor, { method: 'PUT', body: form });
}
function assign(status) {
  const bid = { _id: ids.bid, jobId: ids.job, mechanicId: ids.mechanic, status: 'accepted',
    labourCost: 1000.01, partsCost: 100.02, totalCost: 1100.03 };
  const job = f.data().Job[0];
  Object.assign(job, { status, acceptedBidId: ids.bid, mechanicId: ids.mechanic, agreedPricing: pricing(bid) });
  if (status === 'completed') {
    job.completedAt = new Date('2026-01-01T12:00:00Z');
    job.accounting = completedSnapshot(job.agreedPricing, job.completedAt);
  }
  f.data().Bid = [bid];
  return job;
}

test('photo writes re-encode and strip EXIF, use generated IDs, enforce slots and remain private', async () => {
  assert.ok((await sharp(image).metadata()).exif);
  assert.equal((await hit(photos)).status, 401);
  assert.equal((await put(0, image, ids.foreign)).status, 403);
  const uploaded = await put(0, image);
  assert.equal(uploaded.status, 200);
  const { id } = (await uploaded.json()).data;
  assert.match(id, /^[a-f0-9]{24}$/);
  const saved = f.data().JobPhoto[0];
  assert.equal(saved.jobId, ids.job);
  assert.equal(saved.uploadedBy, ids.driver);
  const metadata = await sharp(Buffer.from(saved.bytes)).metadata();
  assert.equal(metadata.exif, undefined);
  assert.equal(metadata.orientation, undefined);
  assert.equal(metadata.width, 24);
  assert.ok(new Date(saved.expiresAt) > new Date());
  for (const actor of [ids.foreign, ids.mechanicUser]) assert.equal((await hit(`${photos}/${id}`, actor)).status, 403);
  assign('accepted');
  const file = await hit(`${photos}/${id}`, ids.mechanicUser);
  assert.equal(file.status, 200);
  assert.equal(file.headers.get('content-type'), 'image/jpeg');
  assert.equal(file.headers.get('cache-control'), 'private, no-store');
  assert.match(file.headers.get('content-disposition'), new RegExp(id));
  assert.deepEqual(Buffer.from(await file.arrayBuffer()), Buffer.from(saved.bytes));
  assert.equal((await hit(`/admin${photos}/${id}`, ids.admin)).status, 200);
  assert.equal((await hit(`/admin${photos}/${id}`, ids.driver)).status, 403);
  f.data().Job.push({ _id: ids.otherJob, userId: ids.driver, status: 'pending' });
  assert.equal((await hit(`/jobs/${ids.otherJob}/photos/${id}`, ids.driver)).status, 404);
  f.data().Bid[0].jobId = ids.otherJob;
  assert.equal((await hit(`${photos}/${id}`, ids.mechanicUser)).status, 403);
  f.data().Bid[0].jobId = ids.job;
  assert.equal((await hit(`${photos}/${id}`, ids.mechanicUser, { method: 'DELETE' })).status, 403);
  assert.equal((await put(0, image)).status, 200);
  assert.equal((await put(1, image)).status, 200);
  assert.equal((await put(2, image)).status, 200);
  assert.equal((await put(3, image)).status, 400);
  assert.equal(f.data().JobPhoto.length, 3);
  const catalog = (await (await hit(photos, ids.driver)).json()).data;
  assert.deepEqual(catalog.map(p => p.slot), [0, 1, 2]);
  assert.equal(catalog[0].id, id);
  assert.equal(catalog[0].uploadedBy, undefined);
  f.data().JobPhoto[0].expiresAt = new Date(0);
  assert.equal((await hit(`${photos}/${id}`, ids.driver)).status, 404);
  assert.equal((await hit(`${photos}/${catalog[1].id}`, ids.driver, { method: 'DELETE' })).status, 200);
  assert.equal(f.data().JobPhoto.length, 2);
  assert.equal((await hit(`${photos}/${catalog[1].id}`, ids.driver)).status, 404);
});

test('invalid content, oversized uploads, arbitrary references and closed photo edits are rejected', async () => {
  assert.equal((await put(0, Buffer.from('this is not an image'))).status, 400);
  assert.equal((await put(0, Buffer.alloc(5 * 1024 * 1024 + 1))).status, 413);
  const wide = await sharp({ create: { width: 4097, height: 2, channels: 3, background: '#123456' } }).png().toBuffer();
  assert.equal((await put(0, wide)).status, 400);
  assert.equal((await hit(`${photos}/not-a-file`, ids.driver)).status, 400);
  assign('disputed');
  assert.equal((await put(0, image)).status, 409);
  assert.equal(f.data().JobPhoto.length, 0);
  for (const location of [{ lat: 91, lng: 0 }, { lat: 32, lng: -181 }, { lat: '32', lng: 74 },
    { lat: 32, lng: 74, address: '<script>' }]) {
    assert.equal((await hit('/jobs', ids.driver, { method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ description: 'Synthetic breakdown', location }) })).status, 400);
  }
});

test('authorized completed job downloads a real service PDF with persisted pricing and scoped figures', async () => {
  assign('completed');
  const endpoint = `${jobPath}/receipt`;
  assert.equal((await hit(endpoint)).status, 401);
  for (const actor of [ids.foreign, ids.otherMechanicUser]) assert.equal((await hit(endpoint, actor)).status, 403);
  const driver = await receipts.record({ id: ids.driver, role: 'user' }, ids.job);
  const mechanic = await receipts.record({ id: ids.mechanicUser, role: 'mechanic' }, ids.job);
  assert.equal(driver.total, 'PKR 1,100.03');
  assert.equal(driver.commission, undefined);
  assert.equal(mechanic.commission, 'PKR 165.00');
  assert.equal(mechanic.net, 'PKR 935.03');
  assert.equal(driver.completed, '2026-01-01 12:00:00 UTC');
  for (const actor of [ids.driver, ids.mechanicUser, ids.admin]) {
    const result = await hit(endpoint, actor);
    assert.equal(result.status, 200);
    assert.equal(result.headers.get('content-type'), 'application/pdf');
    assert.equal(result.headers.get('cache-control'), 'private, no-store');
    assert.match(result.headers.get('content-disposition'), /^attachment;.*\.pdf/);
    const body = Buffer.from(await result.arrayBuffer()).toString('latin1');
    assert.match(body, /^%PDF-/);
    assert.match(body, /%%EOF\s*$/);
    assert.match(body, /OnRaasta service receipt/);
    const text = [...body.matchAll(/^stream\r?\n([\s\S]*?)\r?\nendstream/gm)]
      .map(([, stream]) => inflateSync(Buffer.from(stream, 'latin1')).toString('latin1'))
      .flatMap(stream => [...stream.matchAll(/<([\da-f]+)>/gi)].map(([, hex]) => Buffer.from(hex, 'hex').toString('latin1')))
      .join('');
    assert.match(text, /Payment status: Unverified/);
    assert.match(text, /not proof of payment or settlement/);
    assert.match(text, /PKR 1,100\.03/);
    assert.equal(text.includes('Booked platform commission'), actor !== ids.driver);
  }
  f.data().Bid[0].jobId = ids.otherJob;
  assert.equal((await hit(endpoint, ids.driver)).status, 409);
});

test('disputed or cancelled jobs never get a receipt even if a stale snapshot exists', async () => {
  const job = assign('completed');
  for (const status of ['disputed', 'cancelled', 'in_progress']) {
    job.status = status;
    if (status === 'cancelled') job.closureReason = 'dispute_resolved';
    assert.equal((await hit(`${jobPath}/receipt`, ids.driver)).status, 409);
  }
});
