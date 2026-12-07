const { Schema, model } = require('mongoose');
const { locationSchema } = require('../services/safety-location');

const schema = new Schema({
  userId: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  sessionId: { type: Schema.Types.ObjectId, ref: 'RefreshSession', required: true, unique: true },
  grantId: { type: String, required: true, unique: true },
  tokenHash: { type: String, required: true, unique: true, select: false },
  expiresAt: { type: Date, required: true },
  revokedAt: { type: Date, default: null },
  location: { type: locationSchema, default: null },
  receivedAt: { type: Date, default: null },
}, { timestamps: true });
schema.index({ expiresAt: 1 }, { expireAfterSeconds: 0 });

module.exports = model('LocationShare', schema);
