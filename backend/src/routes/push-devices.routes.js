const router = require('express').Router();
const { verifyToken, verifyRole } = require('../middleware/auth.middleware');
const devices = require('../services/push-device.service');
const fail = require('../utils/http-error');

router.use(verifyToken, verifyRole('user', 'mechanic'));
router.param('installationId', (req, res, next, id) => {
  next(/^[a-f0-9]{32}$/.test(id) ? undefined : fail(400, 'Invalid device installation ID'));
});
router.put('/:installationId', async (req, res, next) => {
  try {
    const { token } = req.body ?? {};
    if (Object.keys(req.body ?? {}).length !== 1 || typeof token !== 'string' ||
        !/^[A-Za-z0-9_:\-]{20,4096}$/.test(token)) throw fail(400, 'Invalid device push token');
    await devices.register(req.user, req.params.installationId, token);
    res.json({ success: true });
  } catch (error) { next(error); }
});
router.delete('/:installationId', async (req, res, next) => {
  try {
    await devices.remove(req.user, req.params.installationId);
    res.json({ success: true });
  } catch (error) { next(error); }
});

module.exports = router;
