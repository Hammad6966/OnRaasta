const Notification = require('../models/Notification');
const User = require('../models/User');

function payload(row) {
  return {
    _id: String(row._id), type: row.type, title: row.title, message: row.message,
    jobId: row.jobId ? String(row.jobId) : null,
    entityId: row.entityId ? String(row.entityId) : null,
    createdAt: row.createdAt, updatedAt: row.updatedAt, readAt: row.readAt ?? null,
  };
}

async function persist(event) {
  const { role, ...record } = event;
  // Inactive accounts may recover their history after reactivation.
  if (!await User.exists({ _id: record.recipientId, role })) return null;
  try {
    return await Notification.create(record);
  } catch (error) {
    if (record.dedupKey && error.code === 11000 && error.keyPattern?.dedupKey) return null;
    throw error;
  }
}

async function afterCommit(work) {
  try {
    await work();
  } catch (error) {
    console.warn('Notification processing failed', error.name, error.code ?? '');
  }
}

async function notify(event) {
  await afterCommit(async () => {
    const row = await persist(event);
    if (!row) return;
    const saved = payload(row);
    await afterCommit(() => {
      require('./fcm.service').enqueue({
        id: saved._id, recipientId: event.recipientId, role: event.role,
      });
    });
    await require('../socket/socket').publishNotification(event.recipientId, event.role, saved);
  });
}

module.exports = { payload, persist, afterCommit, notify };
