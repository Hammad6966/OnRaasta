const Device = require('../models/PushDevice');
const Session = require('../models/RefreshSession');
const User = require('../models/User');
const { liveSession } = require('./push-device.service');

const channelId = 'onraasta_updates';
const invalidTokens = new Set(['messaging/registration-token-not-registered',
  'messaging/invalid-registration-token']);
const MAX_PENDING = 100;
const MAX_WORKERS = 2;
const MAX_AGE_MS = 60000;
let send;
let workers = 0;
const queue = [];

function initialize(env = process.env) {
  if (env.FCM_ENABLED !== 'true' || send) return;
  try {
    const { cert, initializeApp } = require('firebase-admin/app');
    const { getMessaging } = require('firebase-admin/messaging');
    const serviceAccount = JSON.parse(env.FIREBASE_SERVICE_ACCOUNT_JSON);
    const messaging = getMessaging(initializeApp({ credential: cert(serviceAccount) }, 'onraasta-fcm'));
    send = message => messaging.send(message);
    console.info('FCM delivery initialized');
  } catch {
    console.warn('FCM enabled but initialization failed; verify the service-account configuration');
  }
}

async function deliver({ id, recipientId, role }, sender, deadline = Date.now() + MAX_AGE_MS) {
  const devices = await Device.find({ userId: recipientId, expiresAt: { $gt: new Date() } })
    .sort({ updatedAt: -1 }).limit(20).select('+token').lean();
  for (const device of devices) {
    if (Date.now() > deadline) return;
    const binding = { _id: device._id, userId: recipientId, sessionId: device.sessionId,
      bindingId: device.bindingId, expiresAt: { $gt: new Date() } };
    const permissions = await Promise.all([
      User.exists({ _id: recipientId, role, isActive: true, isVerified: true }),
      Session.exists(liveSession(recipientId, role, device.sessionId)),
      Device.exists(binding),
    ]);
    if (permissions.some(value => !value)) continue;
    try {
      await sender({
        token: device.token,
        data: { notificationId: id },
        notification: { title: 'OnRaasta', body: 'You have a new update.' },
        android: {
          ttl: 5 * 60 * 1000,
          priority: 'high',
          notification: {
            channelId,
            tag: id,
            visibility: 'private',
          },
        },
      });
    } catch (error) {
      if (invalidTokens.has(error.code)) {
        try { await Device.deleteOne(binding); }
        catch { console.warn('Invalid push device cleanup failed'); }
      } else {
        console.warn('FCM delivery failed');
      }
    }
  }
}

async function drain() {
  workers++;
  try {
    while (queue.length) {
      const { event, queuedAt } = queue.shift();
      if (Date.now() - queuedAt > MAX_AGE_MS) continue;
      try { await deliver(event, send, queuedAt + MAX_AGE_MS); }
      catch { console.warn('FCM recipient lookup failed'); }
    }
  } finally { workers--; }
}

function enqueue(event) {
  if (!send || queue.length >= MAX_PENDING) return;
  queue.push({ event, queuedAt: Date.now() });
  if (workers < MAX_WORKERS) void drain();
}

module.exports = { initialize, enqueue, deliver };
