const mongoose = require('mongoose');
const { Schema } = mongoose;

const schema = new Schema({
  _id: { type: String, required: true }, // Random installation identifier.
  userId: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  sessionId: { type: Schema.Types.ObjectId, ref: 'RefreshSession', required: true },
  sessionCreatedAt: { type: Date, required: true },
  token: { type: String, select: false, required: true },
  bindingId: { type: String, required: true },
  expiresAt: { type: Date, required: true },
}, { timestamps: true, bufferCommands: false });

schema.index({ token: 1 }, { unique: true });
schema.index({ sessionId: 1 }, { unique: true });
schema.index({ userId: 1, updatedAt: -1 });
schema.index({ expiresAt: 1 }, { expireAfterSeconds: 0 });

module.exports = mongoose.model('PushDevice', schema);
