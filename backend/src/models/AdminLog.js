const mongoose = require('mongoose');
const state = new mongoose.Schema({
  isActive: Boolean, isApproved: Boolean,
  approvalStatus: { type: String, enum: ['pending', 'approved', 'rejected', 'revoked'] },
  status: { type: String, enum: ['active', 'resolved', 'cancelled'] },
  jobStatus: { type: String, enum: ['pending', 'bidding', 'accepted', 'en_route', 'arrived', 'in_progress', 'disputed', 'completed', 'cancelled'] },
  disputeStatus: { type: String, enum: ['open', 'under_review', 'resolved'] },
  decision: { type: String, enum: ['driver', 'mechanic'] },
  reviewFlagged: Boolean,
}, { _id: false, strict: 'throw' });
const schema = new mongoose.Schema({
  adminId: { type: mongoose.Schema.Types.ObjectId, ref: 'User', required: true, immutable: true },
  targetId: { type: mongoose.Schema.Types.ObjectId, required: true, immutable: true },
  targetType: { type: String, enum: ['User', 'Mechanic', 'SosAlert', 'Job', 'Dispute'], required: true, immutable: true },
  action: { type: String, enum: ['account_suspended', 'account_reactivated', 'mechanic_approved', 'mechanic_rejected', 'mechanic_revoked', 'sos_resolved', 'job_cancelled', 'dispute_review_started', 'dispute_resolved', 'review_flagged', 'review_unflagged'], required: true, immutable: true },
  previous: { type: state, required: true, immutable: true },
  next: { type: state, required: true, immutable: true },
  reason: { type: String, required: true, minlength: 3, maxlength: 500, immutable: true },
  createdAt: { type: Date, default: Date.now, required: true, immutable: true },
}, { strict: 'throw', versionKey: false });
schema.index({ createdAt: -1, _id: -1 });
schema.index({ targetId: 1, createdAt: -1 });
module.exports = mongoose.model('AdminLog', schema);
