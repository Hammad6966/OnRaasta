const { Schema, model } = require('mongoose');
const { locationSchema } = require('../services/safety-location');

const schema = new Schema({
  userId: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  jobId: { type: Schema.Types.ObjectId, ref: 'Job' },
  requestId: { type: String, required: true },
  location: { type: locationSchema, default: null },
  locationUnavailable: { type: Boolean, required: true },
  status: { type: String, enum: ['active', 'resolved', 'cancelled'], default: 'active' },
  resolvedAt: Date,
  resolvedBy: { type: Schema.Types.ObjectId, ref: 'User' },
}, { timestamps: true });

schema.index({ userId: 1 }, { unique: true, partialFilterExpression: { status: 'active' } });
schema.index({ userId: 1, requestId: 1 }, { unique: true });
schema.index({ userId: 1, createdAt: -1, _id: -1 });
schema.index({ status: 1, createdAt: -1, _id: -1 });
schema.index({ createdAt: -1, _id: -1 });

module.exports = model('SosAlert', schema);
