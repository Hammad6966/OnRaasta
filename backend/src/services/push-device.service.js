const { randomUUID } = require('node:crypto');
const Device = require('../models/PushDevice');
const Session = require('../models/RefreshSession');
const fail = require('../utils/http-error');
let indexes;

function prepare() {
  indexes ??= Device.createIndexes().catch(() => {
    indexes = undefined;
    throw fail(503, 'Device registration is temporarily unavailable');
  });
  return indexes;
}

const liveSession = (userId, role, sessionId) => ({
  _id: sessionId, userId, role, revokedAt: null, expiresAt: { $gt: new Date() },
});

async function register(user, installationId, token) {
  if (!user.sid) throw fail(401, 'Sign in again to enable push notifications');
  await prepare();
  const session = await Session.findOne(liveSession(user.id, user.role, user.sid)).select('createdAt');
  if (!session) throw fail(401, 'Session revoked or expired');
  const sessionCreatedAt = session.createdAt;
  const filter = { _id: installationId, $or: [
    { sessionId: user.sid },
    { sessionCreatedAt: { $lt: sessionCreatedAt } },
    { sessionCreatedAt, sessionId: { $lt: user.sid } },
  ] };
  try {
    await Device.findOneAndUpdate(filter, { $set: {
      userId: user.id, sessionId: user.sid, sessionCreatedAt, token,
      bindingId: randomUUID(), expiresAt: new Date(Date.now() + 30 * 86400000),
    } }, { upsert: true, runValidators: true, setDefaultsOnInsert: false });
  } catch (error) {
    if (error.code === 11000) throw fail(409, 'Device registration changed; refresh your push registration');
    throw error;
  }
}

const remove = (user, installationId) => user.sid
  ? Device.deleteOne({ _id: installationId, userId: user.id, sessionId: user.sid })
  : undefined;

async function removeForSession(userId, sessionId) {
  try {
    await Device.deleteOne({ userId, sessionId });
  } catch {
    // Delivery still enforces session revocation if cleanup is unavailable.
    console.warn('Push device cleanup failed');
  }
}

module.exports = { liveSession, prepare, register, remove, removeForSession };
