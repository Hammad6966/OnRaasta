const router = require('express').Router();
const { verifyToken, verifyRole } = require('../middleware/auth.middleware');
const { id } = require('../middleware/request-validation');
const Notification = require('../models/Notification');
const { payload } = require('../services/notification.service');
const fail = require('../utils/http-error');

router.use(verifyToken, verifyRole('user', 'mechanic'));

function paginationNumber(value, fallback, max) {
  if (value === undefined) return fallback;
  if (typeof value !== 'string' || !/^[1-9]\d*$/.test(value) || Number(value) > max) {
    throw fail(400, 'Invalid notification pagination');
  }
  return Number(value);
}

router.get('/', async (req, res, next) => {
  try {
    if (Object.keys(req.query).some(key => !['page', 'limit'].includes(key))) {
      throw fail(400, 'Unsupported notification query');
    }
    const page = paginationNumber(req.query.page, 1, 10000);
    const limit = paginationNumber(req.query.limit, 20, 50);
    const filter = { recipientId: req.user.id };
    const [rows, total, unreadCount] = await Promise.all([
      Notification.find(filter).sort({ createdAt: -1, _id: -1 })
        .skip((page - 1) * limit).limit(limit).lean(),
      Notification.countDocuments(filter),
      Notification.countDocuments({ ...filter, readAt: null }),
    ]);
    res.json({ success: true, data: rows.map(payload), unreadCount,
      pagination: { page, limit, total, hasMore: page * limit < total && page < 10000 } });
  } catch (error) { next(error); }
});

router.patch('/read-all', async (req, res, next) => {
  try {
    const result = await Notification.updateMany({ recipientId: req.user.id, readAt: null },
      { $set: { readAt: new Date() } });
    res.json({ success: true, data: { modifiedCount: result.modifiedCount } });
  } catch (error) { next(error); }
});

router.get('/:id', id, async (req, res, next) => {
  try {
    const row = await Notification.findOne({ _id: req.params.id, recipientId: req.user.id });
    if (!row) throw fail(404, 'Notification not found');
    res.set('Cache-Control', 'no-store');
    res.json({ success: true, data: payload(row) });
  } catch (error) { next(error); }
});

router.patch('/:id/read', id, async (req, res, next) => {
  try {
    const filter = { recipientId: req.user.id, _id: req.params.id };
    const row = await Notification.findOneAndUpdate({ ...filter, readAt: null },
      { $set: { readAt: new Date() } }, { new: true }) || await Notification.findOne(filter);
    if (!row) throw fail(404, 'Notification not found');
    res.json({ success: true, data: payload(row) });
  } catch (error) { next(error); }
});

module.exports = router;
