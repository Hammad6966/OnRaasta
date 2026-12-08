const Bid = require('../models/Bid');
const Job = require('../models/Job');
const Mechanic = require('../models/Mechanic');
const User = require('../models/User');
const { getIo, publishAssignment } = require('../socket/socket');
const { approvedMechanic, sameId, canViewJob, verifiedForNewWork } = require('../services/access.service');
const fail = require('../utils/http-error');
const notifications = require('../services/notification-events.service');
const deadlines = require('../services/job-deadlines.service');
const { cnicStatus } = require('../utils/profile-policy');
const { transaction } = deadlines;
const createBid = async (req, res, next) => {
  try {
    const bid = await transaction(async session => {
      const mechanic = await approvedMechanic(req.user, session);
      if (!verifiedForNewWork(mechanic)) throw fail(403, 'Verify your mechanic documents before bidding');
      if (req.body.mechanicId !== undefined && !sameId(req.body.mechanicId, mechanic._id)) {
        throw fail(403, 'Cannot bid as another mechanic');
      }
      const job = await Job.findById(req.body.jobId).select('+dismissedMechanics').session(session);
      if (!job) throw fail(404, 'Job not found');
      if (!deadlines.open(job) || deadlines.dismissed(job, mechanic._id)) throw fail(409, 'Job is not open for your bid');
      if (await Bid.exists({ jobId: job._id, mechanicId: mechanic._id }).session(session)) {
        throw fail(409, 'You have already bid on this request');
      }
      // Every submission/acceptance writes the same Job: concurrent transactions conflict and retry.
      const now = new Date();
      const updated = await Job.findOneAndUpdate({ _id: job._id, ...deadlines.openFilter(now) },
        { $set: { status: 'bidding' }, $inc: { __v: 1 } }, { new: true, session });
      if (!updated) throw fail(409, 'Job is not open for bids');
      const { labourCost, partsCost = 0, totalCost, eta, estimatedBookingAt } = req.body;
      if (estimatedBookingAt !== undefined && new Date(estimatedBookingAt) <= now) {
        throw fail(400, 'Estimated booking time must be in the future');
      }
      const offerDeadline = deadlines.deadline('JOB_BID_TTL_MINUTES', now);
      const expiresAt = job.expiresAt && (!offerDeadline || job.expiresAt < offerDeadline) ? job.expiresAt : offerDeadline;
      const [created] = await Bid.create([{ jobId: job._id, mechanicId: mechanic._id,
        labourCost, partsCost, totalCost, eta, estimatedBookingAt, status: 'pending', expiresAt }], { session });
      return created;
    });
    await notifications.newBid(bid);
    // Emit only committed records; socket errors never undo a successful bid.
    try {
      const mechanic = await Mechanic.findById(bid.mechanicId);
      const job = await Job.findById(bid.jobId);
      getIo()?.to(`user_${job.userId}`).emit('bid:new', {
        bidId: String(bid._id), jobId: String(bid.jobId), mechanicId: String(bid.mechanicId),
        mechanicName: req.user.name, labourCost: bid.labourCost, partsCost: bid.partsCost,
        totalCost: bid.totalCost, eta: bid.eta, estimatedBookingAt: bid.estimatedBookingAt,
        cnicStatus: cnicStatus(mechanic), status: bid.status, rating: mechanic.rating, reviewCount: mechanic.reviewCount,
        skills: mechanic.skills, isNew: true,
      });
    } catch { /* Clients can reload committed bids. */ }
    res.status(201).json({ success: true, bid });
  } catch (err) { next(err); }
};
const acceptBid = async (req, res, next) => {
  try {
    const bid = await transaction(async session => {
      const owner = await User.findOneAndUpdate({ _id: req.user.id, role: 'user', isActive: true, isVerified: true }, { $inc: { __v: 1 } }, { new: true, session });
      if (!owner) throw fail(403, 'Account is inactive or unverified');
      const current = await Bid.findById(req.params.id).session(session);
      if (!current) throw fail(404, 'Bid not found');
      const job = await Job.findById(current.jobId).session(session);
      if (!job) throw fail(404, 'Job not found');
      if (req.user.role !== 'user' || !sameId(job.userId, req.user.id)) throw fail(403, 'Only job owner may accept a bid');
      if (current.status !== 'pending' || !deadlines.open(job) || deadlines.due(current)) {
        throw fail(409, 'Bid or job is no longer open');
      }
      const mechanic = await Mechanic.findOneAndUpdate({ _id: current.mechanicId, isApproved: true },
        { $inc: { __v: 1 } }, { new: true, session });
      if (!verifiedForNewWork(mechanic) || !await User.exists({ _id: mechanic.userId, isActive: true, isVerified: true, role: 'mechanic' }).session(session)) {
        throw fail(403, 'Mechanic is not eligible');
      }
      const assigned = await Job.findOneAndUpdate({ _id: job._id, ...deadlines.openFilter(new Date()) },
        { $set: { status: 'accepted', mechanicId: current.mechanicId, acceptedBidId: current._id, agreedPricing: require('../services/accounting.service').pricing(current) }, $inc: { __v: 1 } },
        { new: true, session, runValidators: true });
      if (!assigned) throw fail(409, 'Another bid already won');
      const now = new Date();
      if (deadlines.due(job, now)) throw fail(409, 'Request expired before assignment');
      await Bid.updateMany({ jobId: job._id, _id: { $ne: current._id }, status: 'pending', expiresAt: { $lte: now } },
        { $set: { status: 'expired' } }, { session });
      await Bid.updateMany({ jobId: job._id, _id: { $ne: current._id }, status: 'pending' },
        { $set: { status: 'declined' } }, { session });
      const acceptedAt = new Date();
      if (deadlines.due(job, acceptedAt)) throw fail(409, 'Request expired before assignment');
      const accepted = await Bid.findOneAndUpdate({ _id: current._id, status: 'pending', ...deadlines.currentDeadline(acceptedAt) },
        { $set: { status: 'accepted' } }, { new: true, session, runValidators: true });
      if (!accepted) throw fail(409, 'Bid is no longer pending');
      return accepted;
    });
    // withTransaction has committed (including any retries) before publishing.
    // Notifications are hints; a transport/read failure must not turn a committed
    // acceptance into an apparent HTTP failure. Authenticated reads recover it.
    await notifications.assignment(bid);
    try { await publishAssignment(bid); } catch { /* Recover through assignment API. */ }
    res.json({ success: true, data: bid });
  } catch (err) { next(err); }
};
const getBidsByJob = async (req, res, next) => {
  try {
    const job = await Job.findById(req.query.jobId);
    if (!job) throw fail(404, 'Job not found');
    if (!await canViewJob(req.user, job)) throw fail(403, 'Job access forbidden');
    const bids = await Bid.find({ jobId: job._id }).populate({ path: 'mechanicId',
      select: 'userId skills serviceRadius shopAddress isOnline isApproved rating reviewCount totalJobs verification.status verification.reviewedAt verification.files.kind verification.files.fileId',
      populate: { path: 'userId', select: 'name phone' } });
    const data = await Promise.all(bids.map(async bid => {
      const { _id, jobId, mechanicId, labourCost, partsCost, totalCost, eta, estimatedBookingAt, expiresAt, createdAt, updatedAt } = bid;
      const status = bid.status === 'pending' && (deadlines.due(bid) || deadlines.due(job) && !job.acceptedBidId)
        ? 'expired' : bid.status;
      let mechanic = typeof mechanicId === 'string' ? mechanicId : mechanicId?._id ?? null;
      if (mechanicId?.userId) {
        const { _id, userId, skills, serviceRadius, shopAddress, isOnline, isApproved, rating, reviewCount } = mechanicId;
        mechanic = { _id, skills, serviceRadius, shopAddress, isOnline, isApproved, rating, reviewCount, cnicStatus: cnicStatus(mechanicId),
          userId: userId?._id ? { _id: userId._id, name: userId.name, phone: userId.phone }
            : typeof userId === 'string' ? userId : null,
          totalJobs: await Job.countDocuments({ mechanicId: _id, status: 'completed' }) };
      }
      return { _id, jobId, mechanicId: mechanic, labourCost, partsCost, totalCost, eta, estimatedBookingAt, status, expiresAt, createdAt, updatedAt };
    }));
    res.set('Cache-Control', 'no-store').json({ success: true, data });
  } catch (err) { next(err); }
};
module.exports = { createBid, acceptBid, getBidsByJob };
