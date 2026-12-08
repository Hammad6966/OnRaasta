const Job = require('../models/Job');

async function activity(now = new Date()) {
  const start = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() - 29));
  const created = { $gte: start, $lte: now };
  const [data] = await Job.aggregate([
    { $match: { $or: [{ createdAt: created }, { startedAt: created, mechanicId: { $type: 'objectId' } }] } },
    { $facet: {
      days: [
        { $match: { createdAt: created } },
        { $group: { _id: { $dateToString: { date: '$createdAt', format: '%Y-%m-%d', timezone: 'UTC' } }, count: { $sum: 1 } } },
      ],
      activity: [
        { $match: { startedAt: created, mechanicId: { $type: 'objectId' }, acceptedBidId: { $type: 'objectId' } } },
        { $group: { _id: { day: { $dayOfWeek: '$startedAt' }, hour: { $hour: '$startedAt' } }, count: { $sum: 1 } } },
      ],
    } },
  ]).option({ maxTimeMS: 5000 });
  const daily = new Map((data?.days ?? []).map(row => [row._id, row.count]));
  const hourly = new Map((data?.activity ?? []).map(row => [`${row._id.day}:${row._id.hour}`, row.count]));
  return {
    from: start.toISOString(), through: now.toISOString(), timezone: 'UTC',
    days: Array.from({ length: 30 }, (_, i) => {
      const day = new Date(start.getTime() + i * 86400000).toISOString().slice(0, 10);
      return { day, jobs: daily.get(day) ?? 0 };
    }),
    repairStarts: Array.from({ length: 7 }, (_, i) =>
      Array.from({ length: 24 }, (_, hour) => hourly.get(`${i + 1}:${hour}`) ?? 0)),
  };
}

async function getActivity(req, res, next) {
  try { res.json({ success: true, data: await activity() }); }
  catch (error) { next(error); }
}
module.exports = { activity, getActivity };
