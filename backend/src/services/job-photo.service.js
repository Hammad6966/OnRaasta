const multer = require('multer');
const sharp = require('sharp');
const Job = require('../models/Job');
const Bid = require('../models/Bid');
const JobPhoto = require('../models/JobPhoto');
const User = require('../models/User');
const { transaction } = require('./job-deadlines.service');
const { canViewJob, idPattern, sameId } = require('./access.service');
const fail = require('../utils/http-error');

const retentionMs = 14 * 86400000;
const editable = ['pending', 'bidding', 'accepted', 'en_route', 'arrived', 'in_progress'];
const multipart = multer({ storage: multer.memoryStorage(), limits: {
  fileSize: 5 * 1024 * 1024, files: 1, fields: 0, parts: 2,
} }).single('file');
function upload(req, res, next) {
  req.uploadLimitMiB = 5;
  multipart(req, res, next);
}

async function authorizedJob(actor, id, write = false) {
  const job = await Job.findById(id).select('userId mechanicId status expiresAt acceptedBidId');
  if (!job) throw fail(404, 'Job not found');
  if (write ? actor.role !== 'user' || !sameId(job.userId, actor.id) : !await canViewJob(actor, job)) {
    throw fail(403, 'Job attachment access forbidden');
  }
  if (actor.role === 'mechanic' && (!job.acceptedBidId || !await Bid.exists({
    _id: job.acceptedBidId, jobId: job._id, mechanicId: job.mechanicId, status: 'accepted',
  }))) throw fail(403, 'Confirmed job assignment required');
  return job;
}

let decoding = 0;
async function sanitize(file) {
  if (!file?.buffer?.length) throw fail(400, 'Choose a JPG, PNG or WebP image');
  if (decoding >= 2) throw fail(503, 'Image processing is busy. Please retry.');
  decoding++;
  try {
    const image = sharp(file.buffer, { limitInputPixels: 12000000, failOn: 'warning' });
    const { format, width, height, pages } = await image.metadata();
    if (!['jpeg', 'png', 'webp'].includes(format) || !width || !height ||
        width > 4096 || height > 4096 || (pages ?? 1) !== 1) throw Error('Unsupported image');
    return await image.rotate().resize(1200, 1200, { fit: 'inside', withoutEnlargement: true })
      .flatten({ background: '#ffffff' }).jpeg({ quality: 74 }).toBuffer();
  } catch { throw fail(400, 'Choose a valid still JPG, PNG or WebP image within 4096 pixels per side and 12 megapixels'); }
  finally { decoding--; }
}

async function write(actor, id, work) {
  return transaction(async session => {
    const user = await User.findOneAndUpdate({ _id: actor.id, role: 'user', isActive: true, isVerified: true },
      { $inc: { __v: 1 } }, { session, timestamps: false });
    if (!user) throw fail(403, 'Account unavailable');
    // Serialize attachment edits with job closure, reassignments and other slot writes.
    const job = await Job.findOneAndUpdate({ _id: id, userId: actor.id, status: { $in: editable },
      $or: [{ acceptedBidId: { $ne: null } }, { expiresAt: null }, { expiresAt: { $gt: new Date() } }] },
    { $inc: { __v: 1 } }, { session, timestamps: false });
    if (!job) throw fail(409, 'The job no longer accepts photo changes');
    return work(session);
  });
}

const dto = photo => ({ id: String(photo._id), slot: photo.slot, expiresAt: photo.expiresAt });
const visible = (job) => ({ jobId: job._id, uploadedBy: job.userId, expiresAt: { $gt: new Date() } });
async function list(req, res, next) {
  try {
    const job = await authorizedJob(req.user, req.params.id);
    const rows = await JobPhoto.find(visible(job)).select('slot expiresAt').sort({ slot: 1 }).limit(3);
    res.json({ success: true, data: rows.map(dto) });
  } catch (error) { next(error); }
}
async function put(req, res, next) {
  try {
    const slot = Number(req.params.slot);
    const bytes = await sanitize(req.file);
    if (bytes.length > 384 * 1024) throw fail(413, 'Processed photo exceeds 384 KiB. Choose a smaller image.');
    const result = await write(req.user, req.params.id, async session => {
      const key = { jobId: req.params.id, slot };
      const previous = await JobPhoto.findOne(key).session(session);
      const expiresAt = new Date(Date.now() + retentionMs);
      if (previous) {
        return JobPhoto.findOneAndUpdate(key, { $set: { bytes, expiresAt, uploadedBy: req.user.id } },
          { session, new: true, runValidators: true });
      }
      return (await JobPhoto.create([{ ...key, bytes, expiresAt, uploadedBy: req.user.id }], { session }))[0];
    });
    res.json({ success: true, data: dto(result) });
  } catch (error) { next(error); }
}
async function read(req, res, next) {
  try {
    const job = await authorizedJob(req.user, req.params.id);
    const photo = await JobPhoto.findOne({ ...visible(job), _id: req.params.photoId }).select('+bytes');
    if (!photo) throw fail(404, 'Job photo unavailable');
    res.set('Content-Disposition', `inline; filename="job-photo-${photo._id}.jpg"`);
    res.type('jpeg').send(Buffer.from(photo.bytes));
  } catch (error) { next(error); }
}
async function remove(req, res, next) {
  try {
    await authorizedJob(req.user, req.params.id, true);
    await write(req.user, req.params.id, session =>
      JobPhoto.deleteOne({ _id: req.params.photoId, jobId: req.params.id, uploadedBy: req.user.id }).session(session));
    res.json({ success: true });
  } catch (error) { next(error); }
}
function checkSlot(req, res, next) {
  if (!/^[0-2]$/.test(req.params.slot)) return next(fail(400, 'Choose photo slot 0, 1 or 2'));
  next();
}
function checkPhoto(req, res, next) {
  if (!idPattern.test(req.params.photoId)) return next(fail(400, 'Invalid photo ID'));
  next();
}
async function checkOwner(req, res, next) {
  try { await authorizedJob(req.user, req.params.id, true); next(); }
  catch (error) { next(error); }
}
function privateResponse(req, res, next) {
  res.set('Cache-Control', 'private, no-store');
  next();
}
module.exports = { upload, put, list, read, remove, checkSlot, checkPhoto, checkOwner, privateResponse };
