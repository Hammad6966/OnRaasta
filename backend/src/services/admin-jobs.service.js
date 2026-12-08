const Job = require('../models/Job');
const User = require('../models/User');
const Mechanic = require('../models/Mechanic');
const Bid = require('../models/Bid');
const AdminLog = require('../models/AdminLog');
const { idPattern } = require('./access.service');
const { accounted, valid, pricing } = require('./accounting.service');
const { options } = require('./history.service');
const faults = require('../utils/fault-classes');
const fail = require('../utils/http-error');

const { activeStatuses: active } = require('./assignment.service');
const listingFields = 'userId mechanicId status faultClass aiDiagnosis.fault_class createdAt';
const detailFields = 'description location.address enRouteAt arrivedAt startedAt completedAt cancelledAt statusChangedAt review acceptedBidId agreedPricing accounting disputeId';
const uniqueIds = values => [...new Set(values.filter(Boolean).map(String))];
const indexById = rows => new Map(rows.map(row => [String(row._id), row]));

async function people(jobs, bids = []) {
  const ids = uniqueIds([...jobs, ...bids].map(row => row.mechanicId));
  const profiles = ids.length ? await Mechanic.find({ _id: { $in: ids } }).select('userId').lean() : [];
  const userIds = uniqueIds([...jobs, ...profiles].map(row => row.userId));
  const users = userIds.length ? await User.find({ _id: { $in: userIds } }).select('name').lean() : [];
  const names = indexById(users);
  const mechanics = indexById(profiles);
  const driver = id => id ? { id: String(id), name: names.get(String(id))?.name ?? null } : null;
  const mechanic = id => id ? { id: String(id), name: names.get(String(mechanics.get(String(id))?.userId))?.name ?? null } : null;
  return { driver, mechanic };
}

function jobRow(job, contacts) {
  const fault = job.faultClass ?? job.aiDiagnosis?.fault_class;
  return { _id: String(job._id), status: job.status, createdAt: job.createdAt ?? null,
    fault: faults.includes(fault) && fault !== 'unknown' ? fault : null,
    driver: contacts.driver(job.userId), mechanic: contacts.mechanic(job.mechanicId) };
}

const pagination = (o, total) => ({ page: o.page, limit: o.limit, total, hasMore: o.page * o.limit < total });
function jobOptions(query) {
  const requested = options(query);
  if (requested.page > 200) throw fail(400, 'Narrow the filters to stay within 200 pages');
  return requested;
}
async function list(req, res, next) {
  try {
    const { id, ...query } = req.query;
    const o = jobOptions(query);
    if (id !== undefined && (typeof id !== 'string' || !idPattern.test(id))) throw fail(400, 'Enter a full job ID');
    const filter = { ...(id ? { _id: id } : {}), ...(o.status ? { status: o.status === 'active' ? { $in: active } : o.status } : {}),
      ...(Object.keys(o.range).length ? { createdAt: o.range } : {}) };
    const [total, jobs] = await Promise.all([Job.countDocuments(filter), Job.find(filter).select(listingFields)
      .sort({ createdAt: -1, _id: -1 }).skip((o.page - 1) * o.limit).limit(o.limit).lean()]);
    const contacts = await people(jobs);
    res.json({ success: true, data: jobs.map(job => jobRow(job, contacts)), pagination: pagination(o, total) });
  } catch (error) { next(error); }
}

const priceFields = price => ({ labourMinor: price.labourMinor, partsMinor: price.partsMinor, totalMinor: price.totalMinor });
async function detail(req, res, next) {
  try {
    if (Object.keys(req.query).some(key => !['page', 'limit'].includes(key))) throw fail(400, 'Unsupported bid history query');
    const o = jobOptions(req.query);
    const job = await Job.findById(req.params.id).select(`${listingFields} aiDiagnosis.cost_min aiDiagnosis.cost_max ${detailFields}`).lean();
    if (!job) throw fail(404, 'Job not found');
    const filter = { jobId: job._id };
    const [total, bids, cancelLog] = await Promise.all([Bid.countDocuments(filter),
      Bid.find(filter).select('mechanicId status labourCost partsCost totalCost eta estimatedBookingAt createdAt')
        .sort({ createdAt: -1, _id: -1 }).skip((o.page - 1) * o.limit).limit(o.limit).lean(),
      job.status === 'cancelled' ? AdminLog.findOne({ targetType: 'Job', targetId: job._id, action: 'job_cancelled' })
        .select('adminId reason createdAt').lean() : null]);
    const contacts = await people([job], bids);
    const estimate = job.aiDiagnosis;
    const visibleEstimate = !job.faultClass && faults.includes(estimate?.fault_class) && estimate.fault_class !== 'unknown' &&
      Number.isSafeInteger(estimate.cost_min) && Number.isSafeInteger(estimate.cost_max) &&
      estimate.cost_min >= 0 && estimate.cost_min <= estimate.cost_max ? { minPkr: estimate.cost_min, maxPkr: estimate.cost_max } : null;
    const booked = accounted(job) ? { ...priceFields(job.accounting), commissionMinor: job.accounting.commissionMinor,
      netMinor: job.accounting.netMinor, recordedAt: job.accounting.recordedAt } : null;
    res.json({ success: true, data: { ...jobRow(job, contacts), description: job.description, address: job.location?.address ?? null,
      milestones: { enRouteAt: job.enRouteAt, arrivedAt: job.arrivedAt, startedAt: job.startedAt,
        completedAt: job.completedAt, cancelledAt: job.cancelledAt, statusChangedAt: job.statusChangedAt },
      cancellation: cancelLog ? { adminId: String(cancelLog.adminId), reason: cancelLog.reason, recordedAt: cancelLog.createdAt } : null,
      disputeId: job.disputeId ? String(job.disputeId) : null,
      acceptedBidId: job.acceptedBidId ? String(job.acceptedBidId) : null, currency: 'PKR', paymentBasis: 'not_recorded',
      estimate: visibleEstimate, agreed: valid(job.agreedPricing, job.acceptedBidId) ? priceFields(job.agreedPricing) : null, booked,
      review: job.status === 'completed' && Number.isInteger(job.review?.stars) && job.review.stars >= 1 && job.review.stars <= 5
        ? { stars: job.review.stars, comment: job.review.comment, tags: job.review.tags, createdAt: job.review.createdAt,
            isFlagged: job.review.isFlagged === true } : null,
      bids: bids.map(bid => {
        let price = null;
        try { price = priceFields(pricing(bid)); } catch { /* Legacy inconsistent quote. */ }
        return { _id: String(bid._id), mechanic: contacts.mechanic(bid.mechanicId), status: bid.status,
          price, etaMinutes: Number.isInteger(bid.eta) && bid.eta > 0 ? bid.eta : null,
          estimatedBookingAt: bid.estimatedBookingAt ?? null, createdAt: bid.createdAt ?? null };
      }),
      bidPagination: pagination(o, total),
    } });
  } catch (error) { next(error); }
}
module.exports = { list, detail, active };
