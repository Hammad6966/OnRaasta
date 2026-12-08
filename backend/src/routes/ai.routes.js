const express = require('express');
const { createHash } = require('node:crypto');
const { verifyToken, verifyRole } = require('../middleware/auth.middleware');
const { accountLimiter } = require('../middleware/rate-limit.middleware');
const { requestAi } = require('../services/ai-client.service');
const faults = new Set(require('../utils/fault-classes'));
const router = express.Router();
const cache = new Map();
const cacheSize = 128;
const cacheTtlMs = 60_000;
const json = express.json({ limit: 32768, inflate: false });

router.use((req, res, next) => { res.set('Cache-Control', 'no-store'); next(); });
router.use(verifyToken, verifyRole('user'), accountLimiter(30));

function bounds(range) {
  const { min_pkr, max_pkr } = range ?? {};
  if (!Number.isInteger(min_pkr) || !Number.isInteger(max_pkr) ||
      min_pkr < 0 || max_pkr < min_pkr || max_pkr > 100_000_000) {
    throw new Error('Invalid AI cost range');
  }
  return { min_pkr, max_pkr };
}

function diagnosis(result) {
  const { fault_class, confidence, skill_required, cost_range } = result ?? {};
  if (!faults.has(fault_class) || !Number.isFinite(confidence) || confidence < 0 || confidence > 1 ||
      typeof skill_required !== 'string' || !skill_required.trim() || skill_required.length > 100) {
    throw new Error('Invalid AI diagnosis response');
  }
  return { fault_class, confidence, skill_required, cost_range: bounds(cost_range) };
}

const unavailable = res => res.status(503).json({ success: false,
  message: 'AI service unavailable. Please retry or choose a fault manually.' });

router.post('/diagnose/text', (req, res, next) => {
  if (!req.is('application/json')) {
    return res.status(415).json({ success: false, message: 'Send application/json' });
  }
  json(req, res, error => {
    if (error?.status === 415) {
      return res.status(415).json({ success: false, message: 'Send uncompressed UTF-8 JSON' });
    }
    next(error);
  });
}, async (req, res) => {
  const text = req.body?.text;
  if (Object.keys(req.query).length || typeof text !== 'string' || !text.trim() ||
      [...text].length > 2000 || /[\u0000\uD800-\uDFFF]/u.test(text) || Object.keys(req.body).length !== 1) {
    return res.status(400).json({ success: false, message: 'Send a non-blank text string of up to 2000 characters' });
  }
  const description = text.trim();
  const key = createHash('sha256').update(JSON.stringify([req.user.id, description])).digest('hex');
  const previous = cache.get(key);
  if (previous?.expiresAt > Date.now()) return res.json(previous.data);
  cache.delete(key);
  try {
    const data = diagnosis(await requestAi('/diagnose/text', { data: { text: description }, timeout: 8000 }));
    if (cache.size >= cacheSize) cache.delete(cache.keys().next().value);
    cache.set(key, { data, expiresAt: Date.now() + cacheTtlMs });
    return res.json(data);
  } catch { return unavailable(res); }
});

router.get('/estimate', async (req, res) => {
  const fault = req.query.fault_class;
  if (typeof fault !== 'string' || !fault.length || [...fault].length > 64 ||
      /[\u0000\uD800-\uDFFF]/u.test(fault) || Object.keys(req.query).length !== 1) {
    return res.status(400).json({ success: false, message: 'Provide one fault_class of up to 64 characters' });
  }
  try {
    const params = { fault_class: fault };
    const { fault_class, currency, indicative, vehicle_scope, cost_range } =
      await requestAi('/estimate', { params, timeout: 3000 });
    const expected = fault.trim().toLowerCase();
    if (fault_class !== (faults.has(expected) ? expected : 'unknown') ||
        currency !== 'PKR' || indicative !== true || vehicle_scope !== 'generic' ||
        (fault_class === 'unknown' && cost_range !== null)) throw new Error('Invalid AI estimate response');
    return res.json({ fault_class, currency, indicative, vehicle_scope,
      cost_range: fault_class === 'unknown' ? null : bounds(cost_range) });
  } catch { return unavailable(res); }
});

module.exports = router;
