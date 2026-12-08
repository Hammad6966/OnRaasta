const Dispute = require('../models/Dispute');
const Job = require('../models/Job');
const Bid = require('../models/Bid');
const Mechanic = require('../models/Mechanic');
const User = require('../models/User');
const AdminLog = require('../models/AdminLog');
const { canViewJob, sameId } = require('./access.service');
const { transaction } = require('./job-deadlines.service');
const { withJobLock } = require('./job-tracking.service');
const { finalize, accounted, valid, pricing } = require('./accounting.service');
const { afterCommit, notify } = require('./notification.service');
const fail = require('../utils/http-error');

const statuses = ['open', 'under_review', 'resolved'];
const eligible = job => job.status === 'in_progress' && job.mechanicId && job.acceptedBidId && !job.disputeId && !job.accounting;
const dto = d => ({ id: String(d._id), jobId: String(d.jobId), status: d.status, reason: d.reason,
  description: d.description, createdAt: d.createdAt, updatedAt: d.updatedAt, reviewStartedAt: d.reviewStartedAt,
  resolvedAt: d.resolvedAt, decision: d.decision, explanation: d.adminDecision });

async function lockActor(actor, session) {
  const user = await User.findOneAndUpdate({ _id: actor.id, role: actor.role, isActive: true, isVerified: true },
    { $inc: { __v: 1 } }, { session, timestamps: false });
  if (!user) throw fail(403, 'Account is inactive or unverified');
}

async function confirmedBid(job, session) {
  const query = Bid.findOne({ _id: job.acceptedBidId, jobId: job._id, mechanicId: job.mechanicId, status: 'accepted' });
  return session ? query.session(session) : query;
}

async function participantView(actor, jobId) {
  const job = await Job.findById(jobId);
  if (!job) throw fail(404, 'Job not found');
  if (!await canViewJob(actor, job)) throw fail(403, 'Dispute access forbidden');
  const row = await Dispute.findOne({ jobId: job._id, raisedBy: job.userId, mechanicId: job.mechanicId });
  return { dispute: row ? dto(row) : null, canRaise: !row && actor.role === 'user' && !!eligible(job) && !!await confirmedBid(job) };
}

async function publish({ job, dispute }, jobChanged) {
  const events = [];
  if (jobChanged) events.push(afterCommit(() => require('../socket/socket').publishJobStatus(job)));
  events.push(afterCommit(async () => {
    const mechanic = await Mechanic.findById(dispute.mechanicId).select('userId isApproved');
    const type = `dispute_${dispute.status}`;
    const title = { open: 'Dispute opened', under_review: 'Dispute under review', resolved: 'Dispute resolved' }[dispute.status];
    const event = { type, title, message: 'Open the job dispute to see its current status.',
      jobId: job._id, entityId: dispute._id, dedupKey: `${type}:${dispute._id}` };
    await Promise.all([
      notify({ ...event, recipientId: dispute.raisedBy, role: 'user' }),
      ...(mechanic?.isApproved ? [notify({ ...event, recipientId: mechanic.userId, role: 'mechanic' })] : []),
    ]);
  }));
  await Promise.all(events);
}

async function raise(actor, input) {
  return withJobLock(input.jobId, async () => {
    let result;
    try {
      result = await transaction(async session => {
        await lockActor(actor, session);
        const current = await Job.findById(input.jobId).session(session);
        if (!current) throw fail(404, 'Job not found');
        if (actor.role !== 'user' || !sameId(actor.id, current.userId)) throw fail(403, 'Only the driver who owns this job can raise a dispute');
        if (!eligible(current) || !await confirmedBid(current, session)) throw fail(409, 'Only an in-progress job with a confirmed assignment can be disputed');
        const now = new Date();
        const [dispute] = await Dispute.create([{ jobId: current._id, raisedBy: current.userId, mechanicId: current.mechanicId,
          reason: input.reason.trim(), description: input.description.trim(), status: 'open', createdAt: now, updatedAt: now }], { session });
        const job = await Job.findOneAndUpdate({ _id: current._id, status: 'in_progress', disputeId: null,
          userId: current.userId, acceptedBidId: current.acceptedBidId, mechanicId: current.mechanicId },
        { $set: { status: 'disputed', disputeId: dispute._id, latestMechanicLocation: null, statusChangedAt: now },
          $inc: { statusVersion: 1 } }, { new: true, session, runValidators: true });
        if (!job) throw fail(409, 'Job state changed; reload and try again');
        return { job, dispute };
      });
    } catch (error) {
      if (error.code === 11000 && error.keyPattern?.jobId) throw fail(409, 'A dispute already exists for this job');
      throw error;
    }
    await publish(result, true);
    return dto(result.dispute);
  });
}

async function adjudicate(actor, id, resolution) {
  const before = await Dispute.findById(id).select('jobId');
  if (!before) throw fail(404, 'Dispute not found');
  return withJobLock(String(before.jobId), async () => {
    const result = await transaction(async session => {
      await lockActor(actor, session);
      const expected = resolution ? 'under_review' : 'open';
      const status = resolution ? 'resolved' : 'under_review';
      const current = await Dispute.findOne({ _id: id, status: expected }).session(session);
      if (!current) throw fail(409, 'Dispute state changed; reload before taking action');
      let job = await Job.findOne({ _id: current.jobId, disputeId: current._id, status: 'disputed',
        userId: current.raisedBy, mechanicId: current.mechanicId }).session(session);
      if (!job || job.accounting || !await confirmedBid(job, session)) throw fail(409, 'Disputed assignment is inconsistent');
      const now = new Date();
      const reason = resolution ? resolution.explanation.trim() : 'Administrative review started';
      const updates = resolution ? { decision: resolution.decision, adminDecision: reason, resolvedBy: actor.id, resolvedAt: now }
        : { reviewedBy: actor.id, reviewStartedAt: now };
      const dispute = await Dispute.findOneAndUpdate({ _id: id, status: expected }, { $set: { status, ...updates } },
        { new: true, session, runValidators: true });
      if (!dispute) throw fail(409, 'Dispute state changed; reload before taking action');
      if (resolution) {
        const mechanicWins = resolution.decision === 'mechanic';
        const outcome = mechanicWins ? { status: 'completed', completedAt: now, accounting: await finalize(job, session, now) }
          : { status: 'cancelled', cancelledAt: now, closureReason: 'dispute_resolved' };
        job = await Job.findOneAndUpdate({ _id: job._id, status: 'disputed', disputeId: dispute._id, acceptedBidId: job.acceptedBidId },
          { $set: { ...outcome, statusChangedAt: now, latestMechanicLocation: null }, $inc: { statusVersion: 1 } },
          { new: true, session, runValidators: true });
        if (!job) throw fail(409, 'Job state changed; reload before taking action');
      }
      await AdminLog.create([{ adminId: actor.id, targetId: dispute._id, targetType: 'Dispute',
        action: resolution ? 'dispute_resolved' : 'dispute_review_started',
        previous: { disputeStatus: expected, jobStatus: 'disputed' },
        next: { disputeStatus: status, jobStatus: job.status, ...(resolution ? { decision: resolution.decision } : {}) },
        reason, createdAt: now }], { session });
      return { job, dispute };
    });
    await publish(result, !!resolution);
    return dto(result.dispute);
  });
}

async function list(query) {
  if (Object.keys(query).some(key => !['status', 'page', 'limit'].includes(key)) ||
      query.status !== undefined && !statuses.includes(query.status)) throw fail(400, 'Invalid dispute filter');
  const integer = (raw, fallback, max) => {
    if (raw === undefined) return fallback;
    if (typeof raw !== 'string' || !/^[1-9]\d*$/.test(raw) || Number(raw) > max) throw fail(400, 'Invalid pagination');
    return Number(raw);
  };
  const page = integer(query.page, 1, 200), limit = integer(query.limit, 20, 50);
  const filter = query.status ? { status: query.status } : {};
  const [total, rows] = await Promise.all([Dispute.countDocuments(filter),
    Dispute.find(filter).select('jobId status reason createdAt').sort({ createdAt: -1, _id: -1 }).skip((page - 1) * limit).limit(limit)]);
  return { data: rows.map(dto), pagination: { total, page, limit, hasMore: page * limit < total } };
}

async function detail(id) {
  const row = await Dispute.findById(id);
  if (!row) throw fail(404, 'Dispute not found');
  const [job, driver, mechanic, audit] = await Promise.all([
    Job.findById(row.jobId).select('status description userId mechanicId acceptedBidId agreedPricing accounting'),
    User.findById(row.raisedBy).select('name'),
    Mechanic.findById(row.mechanicId).select('userId'),
    AdminLog.find({ targetId: row._id, targetType: 'Dispute' }).sort({ createdAt: 1, _id: 1 }),
  ]);
  const [bid, mechanicUser] = await Promise.all([
    job && sameId(job.userId, row.raisedBy) && sameId(job.mechanicId, row.mechanicId) ? confirmedBid(job) : null,
    mechanic ? User.findById(mechanic.userId).select('name') : null,
  ]);
  let bidTotalMinor;
  if (bid) {
    try { bidTotalMinor = pricing(bid).totalMinor; } catch { /* Legacy malformed price. */ }
  }
  return { ...dto(row), job: bid ? { status: job.status, description: job.description,
    agreedTotalMinor: valid(job.agreedPricing, bid._id) ? job.agreedPricing.totalMinor : undefined,
    bookedCommissionMinor: accounted(job) ? job.accounting.commissionMinor : undefined,
    bid: { id: String(bid._id), status: bid.status, totalMinor: bidTotalMinor } } : null,
  driver: { id: String(row.raisedBy), name: driver?.name },
  mechanic: { id: String(row.mechanicId), name: mechanicUser?.name },
  audit: audit.map(entry => ({ id: String(entry._id), adminId: String(entry.adminId), action: entry.action,
    reason: entry.reason, at: entry.createdAt, previous: entry.previous, next: entry.next })) };
}

module.exports = { participantView, raise, adjudicate, list, detail };
