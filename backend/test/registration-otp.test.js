const { test, before, after, beforeEach, mock } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { randomBytes } = require('node:crypto');
process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = randomBytes(32).toString('hex');
process.env.JWT_REFRESH_SECRET = randomBytes(32).toString('hex');
const f = require('./fixtures'); f.install(mock);
const provider = require('../src/services/twilio.service');
const { authLimiter, otpCheckLimiter, apiLimiter } = require('../src/middleware/rate-limit.middleware');
let sent = 0;
let allowProvider = true;
let approve = code => code === String(100000 + sent);
let replaced;
let useDemoProvider = false;
const actual = { ...provider };
mock.method(provider, 'deliveryMode', phone => {
  if (useDemoProvider) return actual.deliveryMode(phone);
  if (!allowProvider) throw Object.assign(new Error('Phone verification is unavailable'), { status: 503 });
  return 'twilio';
});
mock.method(provider, 'sendOtp', async (phone, previous) => {
  if (useDemoProvider) return actual.sendOtp(phone, previous);
  replaced = previous;
  sent++;
  return { providerSid: 'VE' + sent.toString().padStart(32, '0'), delivery: 'twilio' };
});
mock.method(provider, 'verifyOtp', async (challenge, code, phone) => {
  if (useDemoProvider) return actual.verifyOtp(challenge, code, phone);
  return await approve(code) ? 'approved' : 'rejected';
});
const server = http.createServer(require('../src/app'));
const registration = { name: 'آصف Khan', phone: '+92 350-1234567', email: 'NEW@example.test',
  password: 'Fixture123!', role: 'user' };
let base;
before(async () => { await new Promise(resolve => server.listen(0, '127.0.0.1', resolve)); base = `http://127.0.0.1:${server.address().port}/api/auth`; });
after(async () => { await new Promise(resolve => server.close(resolve)); mock.restoreAll(); });
beforeEach(() => {
  f.reset('unused'); sent = 0; allowProvider = true; replaced = undefined;
  useDemoProvider = false;
  delete process.env.OTP_DELIVERY_MODE;
  delete process.env.DEMO_OTP_ALLOWED_PHONES;
  approve = code => code === String(100000 + sent);
  for (const limiter of [authLimiter, otpCheckLimiter, apiLimiter]) limiter.resetKey('127.0.0.1');
});
async function request(path, payload) {
  const response = await fetch(base + path, { method: 'POST',
    headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) });
  return { status: response.status, body: await response.json(), retry: response.headers.get('retry-after') };
}
const account = () => f.data().User.find(user => user.phone === '3501234567');
async function register(values = {}) {
  const result = await request('/register', { ...registration, ...values });
  assert.equal(result.status, 201);
  return result.body.verification;
}
const check = (verification, code = '100001') => request('/verify-otp', {
  phone: registration.phone, registrationToken: verification.registrationToken, code,
});
const resend = verification => request('/resend-otp', {
  phone: registration.phone, registrationToken: verification.registrationToken,
});

test('registration validates required inputs and protects both duplicate keys before issuing OTP', async () => {
  for (const fields of [{ name: '<script>alert(1)</script>' }, { phone: '0212345678' }, { email: null },
    { email: '<name>@example.test' }, { password: 'ü'.repeat(37) }, { role: 'admin' }]) {
    assert.equal((await request('/register', { ...registration, ...fields })).status, 400);
  }
  assert.equal(sent, 0);
  const verification = await register();
  assert.equal(account().email, 'new@example.test');
  assert.equal(account().isVerified, false);
  assert.match(account().passwordHash, /^\$2[ab]\$12\$/);
  assert.notEqual(account().registrationOtp.proofHash, verification.registrationToken);
  assert.equal(verification.providerSid, undefined);
  assert.equal(verification.code, undefined);
  assert.equal(new Date(verification.expiresAt) - new Date(verification.serverTime) <= 300000, true);
  assert.equal((await request('/register', { ...registration, phone: '03501234567', password: 'Different123!' })).status, 409);
  assert.equal((await request('/register', { ...registration, phone: '03501234569' })).status, 409);
  assert.equal(sent, 1);
});

test('five-minute expiry, server cooldown, replacement and proof binding', async () => {
  const old = await register();
  const early = await resend(old);
  assert.equal(early.status, 429);
  assert.ok(Number(early.retry) > 0);
  assert.equal((await resend({ registrationToken: 'f'.repeat(64) })).status, 403);
  assert.equal((await check(old, '10001')).status, 400);
  account().registrationOtp.expiresAt = new Date(Date.now() - 1);
  assert.equal((await check(old)).status, 410);
  account().registrationOtp.resendAt = new Date(0);
  const second = await resend(old);
  assert.equal(second.status, 200);
  assert.equal(replaced, 'VE' + '1'.padStart(32, '0'));
  assert.equal((await check(old)).status, 403);
  assert.equal((await check(second.body.verification, '100001')).status, 400);
  const accepted = await check(second.body.verification, '100002');
  assert.equal(accepted.status, 200);
  assert.ok(accepted.body.accessToken && accepted.body.refreshToken);
  assert.equal(account().registrationOtp, null);
  assert.equal((await check(second.body.verification, '100002')).status, 403);
});

test('tenth failed check locks the challenge and even the correct code cannot reopen it', async () => {
  const verification = await register();
  for (let n = 1; n <= 10; n++) assert.equal((await check(verification, '000000')).status, n === 10 ? 429 : 400);
  assert.equal(account().registrationOtp.attempts, 10);
  assert.equal((await check(verification)).status, 429);
  assert.equal(account().isVerified, false);
});

test('concurrent correct checks yield one session and confirmed accounts cannot request OTP', async () => {
  const verification = await register();
  let entered, unblock;
  const started = new Promise(resolve => { entered = resolve; });
  const pending = new Promise(resolve => { unblock = resolve; });
  approve = async () => { entered(); await pending; return true; };
  const first = check(verification);
  await started;
  try { assert.equal((await check(verification)).status, 409); }
  finally { unblock(); }
  assert.equal((await first).status, 200);
  assert.equal(f.data().RefreshSession.length, 1);
  assert.equal((await resend(verification)).status, 403);
});

test('resume requires correct password and cannot be used for a suspended account', async () => {
  await register();
  const credentials = { phone: registration.phone, password: registration.password };
  assert.equal((await request('/login', credentials)).body.code, 'REGISTRATION_UNVERIFIED');
  assert.equal((await request('/resume-registration', { ...credentials, password: 'bad' })).status, 401);
  account().registrationOtp.resendAt = new Date(0);
  assert.equal((await request('/resume-registration', credentials)).status, 200);
  account().isActive = false;
  assert.equal((await request('/resume-registration', credentials)).status, 403);
});

test('disabled delivery does not claim SMS or create a new account', async () => {
  allowProvider = false;
  const r = await request('/register', registration);
  assert.equal(r.status, 503);
  assert.equal(r.body.verification, undefined);
  assert.equal(sent, 0);
  assert.equal(account(), undefined);
});

test('mechanic verification provisions a profile that needs verified documents for new work', async () => {
  const verification = await register({ role: 'mechanic' });
  const response = await check(verification);
  assert.equal(response.status, 200);
  assert.equal(response.body.user.role, 'mechanic');
  const profile = f.data().Mechanic.find(row => row.userId === account()._id);
  assert.equal(profile.requiresVerifiedDocuments, true);
  assert.equal(profile.isApproved, false);
  assert.equal(profile.lat, undefined);
});

function enableDemo(allowed = '03501234567, +92 351-1234567') {
  useDemoProvider = true;
  process.env.OTP_DELIVERY_MODE = 'demo';
  process.env.DEMO_OTP_ALLOWED_PHONES = allowed;
}

test('allowlisted demo registration verifies with five digits and sends no SMS', async () => {
  enableDemo();
  const verification = await register();
  assert.equal(verification.delivery, 'demo');
  assert.equal(verification.code, undefined);
  assert.equal(account().registrationOtp.providerSid, undefined);
  assert.match(account().passwordHash, /^\$2[ab]\$12\$/);
  assert.equal((await check(verification, '012345')).status, 400);
  assert.equal(account().registrationOtp.attempts, 0);
  assert.equal((await check(verification, '1234\n')).status, 400);
  assert.equal((await check(verification, '12344')).status, 400);
  assert.equal(account().registrationOtp.attempts, 1);
  assert.equal((await check(verification, '12345')).status, 200);
  assert.equal(account().isVerified, true);
  assert.equal(account().registrationOtp, null);
  assert.equal((await check(verification, '12345')).status, 403);
  assert.equal(sent, 0);
});

test('demo blocks unlisted numbers before creation and fails closed without a valid allowlist', async () => {
  enableDemo('03511234567');
  assert.equal((await request('/register', registration)).status, 403);
  assert.equal((await check({ registrationToken: 'f'.repeat(64) }, '12345')).status, 403);
  assert.equal((await resend({ registrationToken: 'f'.repeat(64) })).status, 403);
  assert.equal(account(), undefined);
  for (const invalid of ['', '03501234567,not-a-phone']) {
    process.env.DEMO_OTP_ALLOWED_PHONES = invalid;
    assert.equal((await request('/register', registration)).status, 503);
    assert.equal(account(), undefined);
  }
  delete process.env.OTP_DELIVERY_MODE;
  process.env.DEMO_OTP_ALLOWED_PHONES = '03501234567';
  assert.equal((await request('/register', registration)).status, 503);
  assert.equal(account(), undefined);
});

test('demo challenges retain cooldown, expiry, attempt cap and replacement proof', async () => {
  enableDemo();
  const old = await register();
  assert.equal((await resend(old)).status, 429);
  account().registrationOtp.expiresAt = new Date(Date.now() - 1);
  assert.equal((await check(old, '12345')).status, 410);
  account().registrationOtp.resendAt = new Date(0);
  const replacement = await resend(old);
  assert.equal(replacement.status, 200);
  const updated = replacement.body.verification;
  assert.equal(updated.delivery, 'demo');
  assert.equal((await check(old, '12345')).status, 403);
  for (let n = 1; n <= 10; n++) {
    assert.equal((await check(updated, '00000')).status, n === 10 ? 429 : 400);
  }
  assert.equal((await check(updated, '12345')).status, 429);
  assert.equal(account().isVerified, false);
});

test('removing allowlist membership or switching delivery prevents demo verification', async () => {
  enableDemo();
  const verification = await register();
  process.env.DEMO_OTP_ALLOWED_PHONES = '03511234567';
  assert.equal((await check(verification, '12345')).status, 403);
  assert.equal((await resend(verification)).status, 403);
  process.env.OTP_DELIVERY_MODE = 'twilio';
  assert.equal((await check(verification, '12345')).status, 400);
  const twilioKeys = ['TWILIO_ACCOUNT_SID', 'TWILIO_AUTH_TOKEN', 'TWILIO_VERIFY_SERVICE_SID'];
  const previous = twilioKeys.map(key => process.env[key]);
  try {
    for (const key of twilioKeys) process.env[key] = 'fixture-only';
    const switched = await check(verification, '012345');
    assert.equal(switched.status, 503);
    assert.match(switched.body.message, /configuration changed/);
  } finally {
    twilioKeys.forEach((key, i) => {
      if (previous[i] === undefined) delete process.env[key];
      else process.env[key] = previous[i];
    });
  }
  assert.equal(account().isVerified, false);
  assert.equal(account().registrationOtp.attempts, 0);
});
