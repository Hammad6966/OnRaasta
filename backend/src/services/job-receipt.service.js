const PDFDocument = require('pdfkit');
const Job = require('../models/Job');
const Bid = require('../models/Bid');
const Mechanic = require('../models/Mechanic');
const User = require('../models/User');
const { canViewJob, sameId } = require('./access.service');
const { accounted, pricing, valid } = require('./accounting.service');
const fail = require('../utils/http-error');

const money = amount => {
  if (!Number.isSafeInteger(amount) || amount < 0) return 'Unavailable';
  return `PKR ${Math.floor(amount / 100).toLocaleString('en-PK')}.${String(amount % 100).padStart(2, '0')}`;
};
// Built-in PDF fonts use WinAnsi. Keep unsupported glyphs visible as omissions.
const printable = value => String(value ?? 'Unavailable').replace(/[\u0000-\u001f\u007f]/g, ' ')
  .replace(/[^\x20-\x7e\u00a0-\u00ff]/gu, '?').slice(0, 2000);

async function record(actor, id) {
  const job = await Job.findById(id).select('status userId mechanicId acceptedBidId description completedAt agreedPricing accounting');
  if (!job) throw fail(404, 'Job not found');
  if (!await canViewJob(actor, job)) throw fail(403, 'Job receipt access forbidden');
  if (job.status !== 'completed' || !job.acceptedBidId || !job.mechanicId) throw fail(409, 'A receipt requires a completed assigned job');
  const [bid, driver, mechanic] = await Promise.all([
    Bid.findById(job.acceptedBidId).select('status jobId mechanicId labourCost partsCost totalCost'),
    User.findById(job.userId).select('name'),
    Mechanic.findById(job.mechanicId).select('userId'),
  ]);
  if (!bid || bid.status !== 'accepted' || !sameId(bid.jobId, job._id) || !sameId(bid.mechanicId, job.mechanicId)) {
    throw fail(409, 'Confirmed job and bid records are unavailable');
  }
  const mechanicUser = mechanic ? await User.findById(mechanic.userId).select('name') : null;
  const booked = accounted(job);
  let amounts = booked ? job.accounting : valid(job.agreedPricing, bid._id) ? job.agreedPricing : null;
  let basis = booked ? 'Booked at completion' : 'Agreed price on record';
  if (!amounts && !job.agreedPricing && !job.accounting) {
    try { amounts = pricing(bid); basis = 'Accepted bid on record (legacy job)'; } catch { /* Price unavailable. */ }
  }
  const privileged = ['admin', 'mechanic'].includes(actor.role);
  const completed = job.completedAt && new Date(job.completedAt);
  return {
    id: `OR-${job._id}`, jobId: String(job._id), bidId: String(bid._id),
    completed: completed && Number.isFinite(completed.getTime()) ? completed.toISOString().replace('T', ' ').replace(/\.\d{3}Z$/, ' UTC') : 'Unavailable',
    driver: driver?.name, mechanic: mechanicUser?.name, description: job.description,
    basis: amounts ? basis : 'Price unavailable',
    labour: money(amounts?.labourMinor), parts: money(amounts?.partsMinor), total: money(amounts?.totalMinor),
    ...(privileged ? { commission: money(booked ? amounts.commissionMinor : undefined), net: money(booked ? amounts.netMinor : undefined) } : {}),
  };
}

function pdf(data) {
  return new Promise((resolve, reject) => {
    const doc = new PDFDocument({ size: 'A4', margin: 46, info: { Title: 'OnRaasta service receipt' } });
    const chunks = [];
    doc.on('data', chunk => chunks.push(chunk));
    doc.on('end', () => resolve(Buffer.concat(chunks)));
    doc.on('error', reject);
    doc.fontSize(21).text('OnRaasta service receipt').moveDown(0.6);
    doc.fontSize(11).text('Payment status: Unverified. This statement is not proof of payment or settlement.').moveDown();
    for (const [label, value] of [['Receipt ID', data.id], ['Job', data.jobId], ['Accepted bid', data.bidId],
      ['Completed', data.completed], ['Driver', data.driver], ['Mechanic', data.mechanic], ['Service', data.description],
      ['Pricing basis', data.basis], ['Labour', data.labour], ['Parts', data.parts], ['Total', data.total],
      ...(data.commission ? [['Booked platform commission', data.commission], ['Booked mechanic net', data.net]] : [])]) {
      doc.font('Helvetica-Bold').text(`${label}: `, { continued: true });
      doc.font('Helvetica').text(printable(value)).moveDown(0.45);
    }
    doc.end();
  });
}

async function download(req, res, next) {
  try {
    res.set('Cache-Control', 'private, no-store');
    const data = await record(req.user, req.params.id);
    res.attachment(`onraasta-receipt-${data.jobId}.pdf`).type('pdf').send(await pdf(data));
  } catch (error) { next(error); }
}
module.exports = { download, record };
