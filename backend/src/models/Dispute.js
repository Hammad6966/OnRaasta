const { Schema, model } = require('mongoose');
const reference = (ref, required = false) => ({ type: Schema.Types.ObjectId, ref, required });
const schema = new Schema({
  jobId: reference('Job', true),
  raisedBy: reference('User', true),
  mechanicId: reference('Mechanic', true),
  reason: { type: String, required: true, minlength: 3, maxlength: 120 },
  description: { type: String, required: true, minlength: 3, maxlength: 2000 },
  status: { type: String, required: true, enum: ['open', 'under_review', 'resolved'] },
  reviewedBy: reference('User'),
  reviewStartedAt: Date,
  resolvedBy: reference('User'),
  resolvedAt: Date,
  decision: { type: String, enum: ['driver', 'mechanic'] },
  adminDecision: { type: String, minlength: 3, maxlength: 500 },
}, { timestamps: true });
schema.index({ jobId: 1 }, { unique: true });
schema.index({ status: 1, createdAt: -1, _id: -1 });
schema.index({ createdAt: -1, _id: -1 });
module.exports = model('Dispute', schema);
