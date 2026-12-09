const { createHash, randomBytes } = require('node:crypto');
const User = require('../models/User');
const provider = require('./twilio.service');
const fail = require('../utils/http-error');

const EXPIRY_MS = 5 * 60_000;
const RESEND_MS = 60_000; // Existing UI resend interval, now enforced server-side.
const MAX_ATTEMPTS = 10;
const hash = value => createHash('sha256').update(value).digest('hex');
const accountFilter = user => ({ _id: user._id, role: user.role, isActive: true, isVerified: false });

function assertPending(user) {
  if (!user || !user.isActive || user.isVerified || !['user', 'mechanic'].includes(user.role)) {
    throw fail(403, 'Registration verification is not available for this account');
  }
}

function proofMatches(otp, proof) {
  if (!otp || otp.proofHash !== hash(proof)) throw fail(403, 'Registration session is invalid. Resume verification from sign-in.');
}

async function issue(user, proof) {
  assertPending(user);
  const previous = user.registrationOtp;
  if (proof !== undefined) proofMatches(previous, proof);
  const now = Date.now();
  if (previous?.resendAt > now) {
    const error = fail(429, 'Wait before requesting another code');
    error.retryAfter = Math.ceil((previous.resendAt - now) / 1000);
    throw error;
  }
  if (previous?.checkingUntil > now) throw fail(409, 'A code check is in progress. Retry shortly.');
  provider.deliveryMode(user.phone);
  const registrationToken = randomBytes(32).toString('hex');
  const otp = { id: randomBytes(16).toString('hex'), proofHash: hash(registrationToken), ready: false,
    providerSid: previous?.providerSid, attempts: 0, resendAt: new Date(now + RESEND_MS) };
  const reserved = await User.findOneAndUpdate({
    ...accountFilter(user), 'registrationOtp.id': previous?.id ?? null,
    $or: [{ 'registrationOtp.checkingUntil': null }, { 'registrationOtp.checkingUntil': { $lte: new Date(now) } }],
  }, { $set: { registrationOtp: otp } }, { new: true }).select('+registrationOtp');
  if (!reserved) throw fail(409, 'Registration state changed. Retry shortly.');
  let delivery;
  try { delivery = await provider.sendOtp(user.phone, previous?.providerSid); }
  catch { throw fail(503, 'Unable to start phone verification. You can resume from sign-in.'); }
  const expiresAt = new Date(Date.now() + EXPIRY_MS);
  const updated = await User.findOneAndUpdate({ ...accountFilter(user), 'registrationOtp.id': otp.id },
    { $set: { registrationOtp: { ...otp, ...delivery, expiresAt, ready: true } } }, { new: true });
  if (!updated) throw fail(409, 'Registration state changed. Resume from sign-in.');
  return { registrationToken, expiresAt, resendAt: otp.resendAt, serverTime: new Date(), delivery: delivery.delivery };
}

async function confirm(user, proof, code) {
  assertPending(user);
  const otp = user.registrationOtp;
  proofMatches(otp, proof);
  if (!otp.ready) throw fail(409, 'Verification code is unavailable. Request a new code.');
  const now = new Date();
  if (otp.expiresAt <= now) throw fail(410, 'Verification code expired. Request a new code.');
  if (otp.attempts >= MAX_ATTEMPTS) throw fail(429, 'Verification code is locked. Request a new code.');
  if (otp.checkingUntil > now) throw fail(409, 'A code check is in progress. Retry shortly.');
  const lock = new Date(now.getTime() + 30_000);
  const filter = { ...accountFilter(user), 'registrationOtp.id': otp.id, 'registrationOtp.attempts': otp.attempts };
  const held = await User.findOneAndUpdate({ ...filter, 'registrationOtp.expiresAt': { $gt: now },
    $or: [{ 'registrationOtp.checkingUntil': null }, { 'registrationOtp.checkingUntil': { $lte: now } }],
  }, { $set: { 'registrationOtp.checkingUntil': lock } }, { new: true });
  if (!held) throw fail(409, 'Registration state changed. Retry shortly.');
  const heldFilter = { ...filter, 'registrationOtp.checkingUntil': lock };
  try {
    const outcome = await provider.verifyOtp(otp, code, user.phone);
    if (outcome === 'approved') {
      const verified = await User.findOneAndUpdate({ ...heldFilter, 'registrationOtp.expiresAt': { $gt: new Date() } },
        { $set: { isVerified: true, registrationOtp: null } }, { new: true });
      if (verified) return verified;
      throw fail(410, 'Verification expired or was replaced. Request a new code.');
    }
    const attempts = outcome === 'locked' ? MAX_ATTEMPTS : otp.attempts + 1;
    await User.findOneAndUpdate(heldFilter, { $set: { 'registrationOtp.attempts': attempts,
      'registrationOtp.checkingUntil': null, ...(outcome === 'ended' ? { 'registrationOtp.expiresAt': now } : {}) } });
    if (attempts >= MAX_ATTEMPTS) throw fail(429, 'Verification code is locked. Request a new code.');
    if (outcome === 'ended') throw fail(410, 'Verification code is no longer available. Request a new code.');
    throw fail(400, 'Incorrect verification code');
  } finally {
    await User.findOneAndUpdate(heldFilter, { $set: { 'registrationOtp.checkingUntil': null } });
  }
}

module.exports = { issue, confirm };
