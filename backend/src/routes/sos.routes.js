const crypto = require('node:crypto');
const mongoose = require('mongoose');
const router = require('express').Router();
const admin = require('express').Router();
const rateLimit = require('express-rate-limit');
const Sos = require('../models/SosAlert');
const Job = require('../models/Job');
const User = require('../models/User');
const AdminLog = require('../models/AdminLog');
const { verifyToken, verifyRole } = require('../middleware/auth.middleware');
const { id, object } = require('../middleware/request-validation');
const { idPattern } = require('../services/access.service');
const { observation } = require('../services/safety-location');
const { actorLock } = require('../services/admin.service');
const fail = require('../utils/http-error');

function privateResponse(req, res, next) {
  res.set('Cache-Control', 'no-store');
  next();
}
router.use(privateResponse, verifyToken, verifyRole('user'));
admin.use(privateResponse, verifyToken, verifyRole('admin'));
const createLimit = rateLimit({ windowMs: 60000, max: 6, keyGenerator: req => req.user.id,
  standardHeaders: true, legacyHeaders: false,
  message: { success: false, message: 'Too many SOS attempts. Use the calling options now or retry shortly.' } });

function output(alert) {
  return {
    _id: String(alert._id), userId: String(alert.userId), status: alert.status,
    jobId: alert.jobId ? String(alert.jobId) : null,
    location: alert.locationUnavailable ? null : alert.location,
    locationUnavailable: alert.locationUnavailable,
    createdAt: alert.createdAt, resolvedAt: alert.resolvedAt ?? null,
    resolvedBy: alert.resolvedBy ? String(alert.resolvedBy) : null,
  };
}

async function publish(alert) {
  try { await require('../socket/socket').publishSos(alert); }
  catch { /* Admins can recover committed updates through the API. */ }
}

router.post('/', createLimit, async (req, res, next) => {
  try {
    const body = req.body;
    if (!object(body) || Object.keys(body).some(key => !['jobId', 'location', 'requestId'].includes(key)) ||
        body.jobId != null && (typeof body.jobId !== 'string' || !idPattern.test(body.jobId)) ||
        body.requestId !== undefined && (typeof body.requestId !== 'string' || !/^[a-zA-Z0-9-]{16,64}$/.test(body.requestId))) {
      throw fail(400, 'Invalid SOS request');
    }
    const userId = req.user.id;
    const requestId = body.requestId ?? crypto.randomUUID();
    const existing = async () => await Sos.findOne({ userId, requestId }) ||
      await Sos.findOne({ userId, status: 'active' });
    let alert = await existing();
    if (alert) return res.json({ success: true, data: output(alert) });
    if (body.jobId && !await Job.exists({ _id: body.jobId, userId })) {
      throw fail(404, 'Associated job is unavailable to this driver');
    }
    const location = body.location == null ? null : observation(body.location);
    try {
      alert = await Sos.create({ userId, requestId, jobId: body.jobId ?? undefined,
        location, locationUnavailable: !location, status: 'active' });
    } catch (error) {
      if (error.code !== 11000) throw error;
      alert = await existing();
      if (!alert) throw fail(409, 'SOS state changed. Refresh and retry.');
      return res.json({ success: true, data: output(alert) });
    }
    await publish(alert);
    res.status(201).json({ success: true, data: output(alert) });
  } catch (error) { next(error); }
});

router.get('/active', async (req, res, next) => {
  try {
    const row = await Sos.findOne({ userId: req.user.id, status: 'active' });
    res.json({ success: true, data: row ? output(row) : null });
  } catch (error) { next(error); }
});

function list(filterFor, serialize) {
  return async (req, res, next) => {
    try {
      const { before, limit = '20', status } = req.query;
      if (Object.keys(req.query).some(key => !['before', 'limit', 'status'].includes(key)) ||
          typeof limit !== 'string' || !/^[1-9]\d?$/.test(limit) || +limit > 50 ||
          before !== undefined && (typeof before !== 'string' || !idPattern.test(before)) ||
          status !== undefined && !['active', 'resolved', 'cancelled'].includes(status)) {
        throw fail(400, 'Invalid SOS history filter');
      }
      const filter = { ...filterFor(req), ...(status ? { status } : {}), ...(before ? { _id: { $lt: before } } : {}) };
      const rows = await Sos.find(filter).sort({ _id: -1 }).limit(+limit + 1);
      const page = rows.slice(0, +limit);
      res.json({ success: true, data: await Promise.all(page.map(serialize)),
        nextBefore: rows.length > +limit ? String(page.at(-1)._id) : null });
    } catch (error) { next(error); }
  };
}

router.get('/', list(req => ({ userId: req.user.id }), output));
router.patch('/:id/cancel', id, async (req, res, next) => {
  try {
    const owned = { _id: req.params.id, userId: req.user.id };
    const saved = await Sos.findOneAndUpdate({ ...owned, status: 'active' },
      { $set: { status: 'cancelled', resolvedAt: new Date() } }, { new: true });
    const row = saved || await Sos.findOne(owned);
    if (!row) throw fail(404, 'SOS alert not found');
    if (saved) await publish(saved);
    res.json({ success: true, data: output(row) });
  } catch (error) { next(error); }
});

async function adminOutput(alert) {
  const driver = await User.findById(alert.userId).select('name phone');
  return { ...output(alert), driver: driver ? { name: driver.name, phone: driver.phone } : null };
}
admin.get('/', list(() => ({}), adminOutput));
admin.get('/active-count', async (req, res, next) => {
  try { res.json({ success: true, data: { count: await Sos.countDocuments({ status: 'active' }) } }); }
  catch (error) { next(error); }
});
admin.get('/:id', id, async (req, res, next) => {
  try {
    const row = await Sos.findById(req.params.id);
    if (!row) throw fail(404, 'SOS alert not found');
    res.json({ success: true, data: await adminOutput(row) });
  } catch (error) { next(error); }
});
admin.patch('/:id/resolve', id, async (req, res, next) => {
  try {
    const reason = req.body?.reason;
    if (!object(req.body) || Object.keys(req.body).length !== 1 || typeof reason !== 'string' ||
        reason.trim().length < 3 || reason.length > 500 || /[\x00-\x1f<>]/.test(reason)) {
      throw fail(400, 'Provide a resolution reason of 3 to 500 characters');
    }
    const session = await mongoose.startSession();
    let saved;
    try {
      saved = await session.withTransaction(async () => {
        await actorLock(req, session);
        const row = await Sos.findOneAndUpdate({ _id: req.params.id, status: 'active' },
          { $set: { status: 'resolved', resolvedAt: new Date(), resolvedBy: req.user.id } },
          { new: true, session });
        if (!row) throw fail(409, 'SOS alert is no longer active');
        await AdminLog.create([{ adminId: req.user.id, targetId: row._id, targetType: 'SosAlert',
          action: 'sos_resolved', previous: { status: 'active' }, next: { status: 'resolved' }, reason: reason.trim() }], { session });
        return row;
      });
    } finally { await session.endSession(); }
    await publish(saved);
    res.json({ success: true, data: output(saved) });
  } catch (error) { next(error); }
});

module.exports = { router, admin };
