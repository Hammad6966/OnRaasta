const path = require('node:path');
const { randomBytes, createHash } = require('node:crypto');
const express = require('express');
const rateLimit = require('express-rate-limit');
const Share = require('../models/LocationShare');
const Session = require('../models/RefreshSession');
const User = require('../models/User');
const { verifyToken, verifyRole } = require('../middleware/auth.middleware');
const { id, object } = require('../middleware/request-validation');
const { FRESH_MS, observation } = require('../services/safety-location');
const fail = require('../utils/http-error');

const router = express.Router();
const publicShare = express.Router();
const tokenPattern = /^[A-Za-z0-9_-]{43}$/;
const hash = token => createHash('sha256').update(token).digest('hex');
const active = () => ({ revokedAt: null, expiresAt: { $gt: new Date() } });
const owner = req => ({ userId: req.user.id, sessionId: req.user.sid });
const output = row => row ? {
  _id: row.grantId, expiresAt: row.expiresAt, lastUpdateAt: row.location?.observedAt ?? null,
} : null;

function privateResponse(req, res, next) {
  res.set({ 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer',
    'X-Robots-Tag': 'noindex, nofollow' });
  next();
}

router.use(privateResponse, verifyToken, verifyRole('user'), (req, res, next) => {
  next(req.user.sid ? undefined : fail(401, 'Sign in again to use live location sharing'));
});

const createLimit = rateLimit({ windowMs: 60000, max: 5, keyGenerator: req => req.user.id,
  standardHeaders: true, legacyHeaders: false,
  message: { success: false, message: 'Too many sharing requests. Please retry shortly.' } });

router.post('/', createLimit, async (req, res, next) => {
  try {
    const minutes = req.body?.minutes;
    if (!object(req.body) || Object.keys(req.body).length !== 1 ||
        !Number.isInteger(minutes) || minutes < 1 || minutes > 30) {
      throw fail(400, 'Choose a sharing duration from 1 to 30 minutes');
    }
    const token = randomBytes(32).toString('base64url');
    const grantId = randomBytes(12).toString('hex');
    const row = await Share.findOneAndUpdate(owner(req), { $set: {
      ...owner(req), grantId, tokenHash: hash(token), expiresAt: new Date(Date.now() + minutes * 60000),
      revokedAt: null, location: null, receivedAt: null,
    } }, { new: true, upsert: true, runValidators: true });
    res.status(201).json({ success: true, data: { ...output(row), token } });
  } catch (error) { next(error); }
});

router.get('/active', async (req, res, next) => {
  try {
    const row = await Share.findOne({ ...owner(req), ...active() });
    res.json({ success: true, data: output(row) });
  } catch (error) { next(error); }
});

router.patch('/:id/location', id, async (req, res, next) => {
  try {
    const location = observation(req.body);
    const filter = { ...owner(req), grantId: req.params.id, ...active() };
    const saved = await Share.findOneAndUpdate({ ...filter, $and: [
      { $or: [{ location: null }, { 'location.observedAt': { $lt: location.observedAt } }] },
      { $or: [{ receivedAt: null }, { receivedAt: { $lte: new Date(Date.now() - 5000) } }] },
    ] }, { $set: { location, receivedAt: new Date() } }, { new: true, runValidators: true });
    if (saved) return res.json({ success: true, data: { ...output(saved), accepted: true } });
    const current = await Share.findOne(filter);
    if (!current) throw fail(404, 'Location sharing has ended');
    res.json({ success: true, data: { ...output(current), accepted: false } });
  } catch (error) { next(error); }
});

router.delete('/:id', id, async (req, res, next) => {
  try {
    await Share.findOneAndUpdate({ ...owner(req), grantId: req.params.id, ...active() },
      { $set: { revokedAt: new Date(), location: null, receivedAt: null } });
    res.json({ success: true });
  } catch (error) { next(error); }
});

publicShare.use(privateResponse);
publicShare.get('/location', (req, res) => res.sendFile(path.join(__dirname, '../public/location.html'), { cacheControl: false }));
publicShare.get('/location.js', (req, res) => res.sendFile(path.join(__dirname, '../public/location.js'), { cacheControl: false }));
const viewerLimit = rateLimit({ windowMs: 60000, max: 120, standardHeaders: true, legacyHeaders: false,
  message: { success: false, message: 'Location refresh is temporarily limited.' } });
const ended = res => res.json({ success: true, data: {
  status: 'ended', location: null, lastUpdateAt: null, freshness: 'unavailable', expiresAt: null,
} });

publicShare.post('/location/status', viewerLimit, express.json({ limit: '1kb' }), async (req, res, next) => {
  try {
    if (!object(req.body) || Object.keys(req.body).length !== 1 ||
        typeof req.body.token !== 'string' || !tokenPattern.test(req.body.token)) return ended(res);
    const filter = { tokenHash: hash(req.body.token), ...active() };
    const row = await Share.findOne(filter).select('sessionId userId');
    if (!row) return ended(res);
    // A revoked or expired sign-in also ends anonymous access.
    const [session, account] = await Promise.all([
      Session.exists({ _id: row.sessionId, userId: row.userId, role: 'user', ...active() }),
      User.exists({ _id: row.userId, role: 'user', isActive: true, isVerified: true }),
    ]);
    if (!session || !account) return ended(res);
    const current = await Share.findOne({ ...filter, ...active() }).select('location expiresAt');
    if (!current || current.expiresAt <= new Date()) return ended(res);
    const point = current.location;
    const age = point ? Date.now() - new Date(point.observedAt).getTime() : Infinity;
    res.json({ success: true, data: {
      status: 'active',
      expiresAt: current.expiresAt,
      location: age <= FRESH_MS * 2 ? { lat: point.lat, lng: point.lng } : null,
      lastUpdateAt: point?.observedAt ?? null,
      freshness: age <= FRESH_MS ? 'fresh' : age <= FRESH_MS * 2 ? 'stale' : 'unavailable',
    } });
  } catch (error) { next(error); }
});

module.exports = { router, publicShare };
