const mongoose = require('mongoose');
const Bid = require('../models/Bid');
const Job = require('../models/Job');
const Mechanic = require('../models/Mechanic');
const { approvedMechanic, sameId } = require('./access.service');
const fail = require('../utils/http-error');

const openStatuses = ['pending', 'bidding'];
const due = (record, now = new Date()) => record?.expiresAt != null && new Date(record.expiresAt) <= now;
const open = (job, now) => !!job && openStatuses.includes(job.status) && !job.acceptedBidId && !due(job, now);
const dismissed = (job, mechanicId) => job.dismissedMechanics?.some(id => sameId(id, mechanicId)) ?? false;
const currentDeadline = now => ({ $or: [{ expiresAt: null }, { expiresAt: { $gt: now } }] });
const openFilter = now => ({ status: { $in: openStatuses }, acceptedBidId: null, ...currentDeadline(now) });

function deadline(key, now = new Date()) {
  const value = process.env[key]?.trim();
  if (!value) return undefined;
  const ms = Number(value) * 60_000;
  if (!/^\d+$/.test(value) || !Number.isSafeInteger(ms) || ms <= 0 || ms + now.getTime() > 8.64e15) {
    throw fail(503, 'Job expiry configuration is invalid');
  }
  return new Date(now.getTime() + ms);
}

async function transaction(work) {
  const session = await mongoose.startSession();
  try { return await session.withTransaction(() => work(session)); }
  finally { await session.endSession(); }
}

async function closeDueJob(id, now) {
  return transaction(async session => {
    const job = await Job.findOneAndUpdate({ _id: id, status: { $in: openStatuses },
      acceptedBidId: null, mechanicId: null, expiresAt: { $lte: now } },
    { $set: { status: 'cancelled', closureReason: 'request_expired', cancelledAt: now, statusChangedAt: now },
      $inc: { statusVersion: 1 } }, { new: true, session });
    if (!job) return null;
    const bids = await Bid.find({ jobId: id, status: 'pending' }).session(session);
    await Bid.updateMany({ jobId: id, status: 'pending' }, { $set: { status: 'expired' } }, { session });
    return { job, bids };
  });
}

async function closeDueBid(id, jobId, now) {
  return transaction(async session => {
    // Acquire the same Job write used by accepting or submitting an offer.
    const job = await Job.findOneAndUpdate({ _id: jobId, ...openFilter(now) },
      { $inc: { __v: 1 } }, { new: true, session, timestamps: false });
    if (!job) return null;
    const bid = await Bid.findOneAndUpdate({ _id: id, jobId, status: 'pending', expiresAt: { $lte: now } },
      { $set: { status: 'expired' } }, { new: true, session });
    return bid ? { job, bid } : null;
  });
}

async function declineRequest(actor, id) {
  return transaction(async session => {
    const profile = await approvedMechanic(actor, session);
    const job = await Job.findById(id).select('+dismissedMechanics').session(session);
    if (!job) throw fail(404, 'Job not found');
    const now = new Date();
    if (!open(job, now)) throw fail(409, 'Request is no longer open');
    if (dismissed(job, profile._id)) return { job, bid: null };
    const bid = await Bid.findOne({ jobId: job._id, mechanicId: profile._id, status: 'pending' }).session(session);
    if (!bid) {
      const { nearby, current } = require('./presence.service');
      const eligible = await nearby(job.location.lat, job.location.lng);
      if (!eligible.some(({ entry }) => sameId(entry.mechanicId, profile._id) && current(entry))) {
        throw fail(403, 'Only an eligible mechanic can decline this request');
      }
    }
    const saved = await Job.findOneAndUpdate({ _id: job._id, ...openFilter(new Date()) },
      { $set: { dismissedMechanics: [...(job.dismissedMechanics ?? []), profile._id] }, $inc: { __v: 1 } },
      { new: true, session, timestamps: false });
    if (!saved) throw fail(409, 'Request is no longer open');
    const changed = bid && await Bid.findOneAndUpdate({ _id: bid._id, status: 'pending' },
      { $set: { status: due(bid) ? 'expired' : 'withdrawn' } }, { new: true, session });
    return { job, bid: changed || null };
  });
}

async function publishBidChange(job, bid, status) {
  const mechanic = await Mechanic.findById(bid.mechanicId).select('userId');
  const sockets = require('../socket/socket');
  const notices = require('./notification-events.service');
  await Promise.allSettled([
    sockets.publishOfferChange(job, bid, status, mechanic?.userId),
    notices.offerClosed(job, bid, status, mechanic?.userId),
  ]);
}

let sweeping = false;
async function sweep(now = new Date()) {
  if (sweeping) return;
  sweeping = true;
  try {
    const jobs = await Job.find({ status: { $in: openStatuses }, acceptedBidId: null,
      mechanicId: null, expiresAt: { $lte: now } }).select('_id').limit(50);
    for (const { _id } of jobs) {
      const result = await closeDueJob(_id, now);
      if (!result) continue;
      const { job, bids } = result;
      const sockets = require('../socket/socket');
      const notices = require('./notification-events.service');
      await Promise.allSettled([sockets.publishJobStatus(job), sockets.publishExpiredOpportunity(job), notices.jobStatus(job),
        ...bids.map(bid => publishBidChange(job, bid, 'expired'))]);
    }
    const offers = await Bid.find({ status: 'pending', expiresAt: { $lte: now } }).select('_id jobId').limit(50);
    for (const { _id, jobId } of offers) {
      const result = await closeDueBid(_id, jobId, now);
      if (result) await publishBidChange(result.job, result.bid, 'expired');
    }
  } finally { sweeping = false; }
}

module.exports = { deadline, due, open, dismissed, openFilter, currentDeadline, transaction, declineRequest,
  publishBidChange, sweep, closeDueJob, closeDueBid };
