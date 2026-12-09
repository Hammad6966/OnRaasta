const bcrypt = require('bcryptjs');
const sessions = require('../services/refresh-session.service');
const User = require('../models/User');
const Mechanic = require('../models/Mechanic');
const otp = require('../services/registration-otp.service');
const { deliveryMode } = require('../services/twilio.service');
const { normalizePhone, loginPhone } = require('../utils/account-validation');
const fail = require('../utils/http-error');

async function register(req, res, next) {
  try {
    const phone = normalizePhone(req.body.phone);
    const email = req.body.email.trim().toLowerCase();
    if (process.env.OTP_DELIVERY_MODE === 'demo') deliveryMode(phone);
    if (await User.exists({ $or: [{ phone }, { email }] })) {
      throw fail(409, 'Phone or email already registered. Sign in to resume an unverified registration.');
    }
    if (process.env.OTP_DELIVERY_MODE !== 'demo') deliveryMode(phone);
    const passwordHash = await bcrypt.hash(req.body.password, 12);
    const user = await User.create({ name: req.body.name.trim(), email, phone,
      passwordHash, role: req.body.role || 'user', isVerified: false, isActive: true });
    res.status(201).json({ success: true, verification: await otp.issue(user) });
  } catch (error) { next(error); }
}

async function ensureMechanic(user) {
  if (user.role !== 'mechanic' || await Mechanic.exists({ userId: user._id })) return;
  try { await Mechanic.create({ userId: user._id, isApproved: false, requiresVerifiedDocuments: true }); }
  catch (error) { if (error.code !== 11000) throw error; }
}

async function verifyOtp(req, res, next) {
  try {
    const phone = normalizePhone(req.body.phone);
    if (process.env.OTP_DELIVERY_MODE === 'demo') deliveryMode(phone);
    const user = await User.findOne({ phone }).select('+registrationOtp');
    const verified = await otp.confirm(user, req.body.registrationToken, req.body.otp ?? req.body.code);
    await ensureMechanic(verified);
    res.json({ success: true, ...await sessions.issue(verified) });
  } catch (error) { next(error); }
}

async function passwordAccount(req) {
  const user = await User.findOne({ phone: loginPhone(req.body.phone) }).select('+registrationOtp');
  if (!user) throw fail(404, 'Account not found');
  if (!user.isActive || user.role === 'admin') throw fail(403, 'Account is not available for mobile sign-in');
  const now = new Date();
  if (user.lockoutUntil > now) throw fail(429, 'Account temporarily locked. Try again later.');
  const match = await bcrypt.compare(req.body.password, user.passwordHash);
  const filter = { _id: user._id, isActive: true, role: user.role };
  if (!match) {
    if (user.lockoutUntil) {
      await User.findOneAndUpdate({ ...filter, lockoutUntil: user.lockoutUntil },
        { $set: { failedLoginAttempts: 0, lockoutUntil: null } });
    }
    const row = await User.findOneAndUpdate({ ...filter, lockoutUntil: null },
      { $inc: { failedLoginAttempts: 1 } }, { new: true });
    if (row?.failedLoginAttempts >= 5) {
      await User.findOneAndUpdate({ ...filter, lockoutUntil: null }, {
        $set: { lockoutUntil: new Date(now.getTime() + 30 * 60_000) },
      });
      throw fail(429, 'Account temporarily locked. Try again later.');
    }
    throw fail(401, 'Invalid credentials');
  }
  const current = await User.findOneAndUpdate({ ...filter, $or: [{ lockoutUntil: null }, { lockoutUntil: { $lte: now } }] },
    { $set: { failedLoginAttempts: 0, lockoutUntil: null } }, { new: true }).select('+registrationOtp');
  if (!current) throw fail(403, 'Account access changed. Try signing in again.');
  return current;
}

async function login(req, res, next) {
  try {
    const user = await passwordAccount(req);
    if (!user.isVerified) {
      const error = fail(403, 'Verify your phone before signing in');
      error.publicCode = 'REGISTRATION_UNVERIFIED';
      throw error;
    }
    await ensureMechanic(user);
    res.json({ success: true, ...await sessions.issue(user) });
  } catch (error) { next(error); }
}

async function resumeRegistration(req, res, next) {
  try {
    const user = await passwordAccount(req);
    if (!normalizePhone(user.phone)) throw fail(409, 'Contact support to verify this legacy phone number');
    res.json({ success: true, role: user.role, verification: await otp.issue(user) });
  } catch (error) { next(error); }
}

/**
 * POST /api/auth/refresh
 * Issues a new accessToken from a valid refreshToken.
 */
const refresh = async (req, res, next) => {
  try {
    const tokens = await sessions.rotate(req.body.refreshToken);
    return res.json({ success: true, ...tokens });
  } catch (err) {
    next(err);
  }
};

async function resendOtp(req, res, next) {
  try {
    const phone = normalizePhone(req.body.phone);
    if (process.env.OTP_DELIVERY_MODE === 'demo') deliveryMode(phone);
    const user = await User.findOne({ phone }).select('+registrationOtp');
    res.json({ success: true, verification: await otp.issue(user, req.body.registrationToken) });
  } catch (error) { next(error); }
}

const logout = async (req, res, next) => {
  try { await sessions.revoke(req.body.refreshToken); res.json({ success: true }); } catch (err) { next(err); }
};
const session = async (req, res, next) => {
  try { if (req.user.role !== 'admin' && !req.user.sid) return res.status(401).json({ success: false, message: 'Sign in to initialize a secure session' });
    const user = await User.findById(req.user.id);
    if (!user || !user.isActive || !user.isVerified || user.role !== req.user.role) return res.status(403).json({ success: false, message: 'Account is no longer eligible' });
    res.json({ success: true, user: sessions.publicUser(user) }); } catch (err) { next(err); }
};
module.exports = { register, verifyOtp, login, resumeRegistration, refresh, resendOtp, logout, session };
