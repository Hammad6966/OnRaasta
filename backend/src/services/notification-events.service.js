const Bid = require('../models/Bid');
const Job = require('../models/Job');
const Mechanic = require('../models/Mechanic');
const { sameId } = require('./access.service');
const { notify, afterCommit } = require('./notification.service');
const deadlines = require('./job-deadlines.service');

function jobEvent(role, recipientId, type, title, message, jobId, entityId, key = entityId ?? jobId) {
  return notify({ role, recipientId, type, title, message, jobId, entityId, dedupKey: `${type}:${key}` });
}

const newBid = bid => afterCommit(async () => {
  const job = await Job.findById(bid.jobId);
  if (job) await jobEvent('user', job.userId, 'bid_received', 'New mechanic bid',
    'A mechanic submitted a bid for your request.', job._id, bid._id);
});

const assignment = bid => afterCommit(async () => {
  const job = await Job.findById(bid.jobId);
  if (!job || !sameId(job.acceptedBidId, bid._id) || !sameId(job.mechanicId, bid.mechanicId)) return;
  await jobEvent('user', job.userId, 'assignment_confirmed', 'Mechanic assigned',
    'Your mechanic assignment is confirmed.', job._id, bid._id);
  const winner = await Mechanic.findById(job.mechanicId);
  if (winner) await jobEvent('mechanic', winner.userId, 'bid_accepted', 'Bid accepted',
    'The driver accepted your bid.', job._id, bid._id);
  const closed = await Bid.find({ jobId: job._id, status: { $in: ['declined', 'expired'] } });
  for (const losingBid of closed) {
    await afterCommit(async () => {
      const mechanic = await Mechanic.findById(losingBid.mechanicId);
      if (mechanic && !sameId(mechanic._id, job.mechanicId)) {
        if (losingBid.status === 'expired') {
          await offerClosed(job, losingBid, 'expired', mechanic.userId);
        } else {
          await jobEvent('mechanic', mechanic.userId, 'bid_declined', 'Bid declined',
            'The driver selected another bid.', job._id, losingBid._id);
        }
      }
    });
  }
});

const milestones = {
  en_route: ['Mechanic en route', 'Your mechanic is on the way.'],
  arrived: ['Mechanic arrived', 'Your mechanic has arrived.'],
  in_progress: ['Service started', 'Your mechanic started the service.'],
  completed: ['Service completed', 'Your mechanic marked the service complete.'],
  cancelled: ['Job cancelled', 'The roadside assistance request was cancelled.'],
};

const jobStatus = job => afterCommit(async () => {
  const expired = job.closureReason === 'request_expired';
  const copy = expired ? ['Request expired', 'Your roadside assistance request expired before an assignment.'] : milestones[job.status];
  if (!copy) return;
  const type = expired ? 'job_expired' : `job_${job.status}`;
  await jobEvent('user', job.userId, type, ...copy, job._id);
  if (job.status === 'cancelled' && job.mechanicId && job.acceptedBidId) {
    const mechanic = await Mechanic.findById(job.mechanicId);
    if (mechanic) await jobEvent('mechanic', mechanic.userId, type, ...copy, job._id);
  }
});

async function nearbyRequests(job, dispatch) {
  const presence = require('./presence.service');
  const recipients = await presence.nearby(job.location.lat, job.location.lng);
  await Promise.all(recipients.map(async ({ entry, distance, user }) => {
    if (!deadlines.open(job) || deadlines.dismissed(job, entry.mechanicId) ||
        !presence.isOnline(entry.mechanicId) || !presence.current(entry)) return;
    const saved = jobEvent('mechanic', user.id, 'nearby_request', 'Nearby job request',
      'A driver requested roadside assistance near you.', job._id);
    try { dispatch(entry, distance); }
    finally { await saved; }
  }));
}

const offerClosed = (job, bid, status, mechanicUserId) => afterCommit(async () => {
  if (status === 'withdrawn') {
    await jobEvent('user', job.userId, 'bid_withdrawn', 'Bid withdrawn',
      'A mechanic withdrew their bid.', job._id, bid._id);
  } else if (status === 'expired') {
    if (job.closureReason !== 'request_expired') await jobEvent('user', job.userId, 'bid_expired', 'Bid expired',
      'A mechanic offer is no longer available.', job._id, bid._id);
    if (mechanicUserId) await jobEvent('mechanic', mechanicUserId, 'bid_expired', 'Bid expired',
      'Your bid is no longer open for acceptance.', job._id, bid._id);
  }
});

const chat = (message, actor, assignment) => afterCommit(async () => {
  const fromDriver = actor.role === 'user';
  const recipientId = fromDriver ? assignment.mechanicUserId : assignment.userId;
  if (!recipientId || sameId(recipientId, actor.id)) return;
  if (fromDriver && !await Mechanic.exists({
    _id: assignment.mechanicId, userId: recipientId, isApproved: true,
  })) return;
  await jobEvent(fromDriver ? 'mechanic' : 'user', recipientId, 'chat_message', 'New job message',
    fromDriver ? 'Your assigned driver sent a message.' : 'Your assigned mechanic sent a message.',
    message.jobId, message._id);
});

function documentReview(mechanic) {
  const approved = mechanic.verification.status === 'verified';
  return jobEvent('mechanic', mechanic.userId, approved ? 'documents_approved' : 'documents_rejected',
    approved ? 'Documents approved' : 'Documents rejected',
    approved ? 'Your submitted documents were verified.' : 'Open your documents to see the review decision.',
    undefined, mechanic._id, `${mechanic._id}:${mechanic.__v}`);
}

function approval(mechanic) {
  const status = mechanic.approval.status;
  return jobEvent('mechanic', mechanic.userId, 'approval_changed', 'Account approval updated',
    `Your mechanic approval status is now ${status}.`, undefined, mechanic._id, `${mechanic._id}:${mechanic.__v}`);
}

module.exports = { newBid, assignment, jobStatus, offerClosed, nearbyRequests, chat, documentReview, approval };
