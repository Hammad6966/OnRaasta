const { Schema, model } = require('mongoose');
const schema = new Schema({
  jobId: { type: Schema.Types.ObjectId, ref: 'Job', required: true },
  uploadedBy: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  slot: { type: Number, enum: [0, 1, 2], required: true },
  bytes: { type: Buffer, select: false, required: true,
    validate: value => value.length > 0 && value.length <= 384 * 1024 },
  expiresAt: { type: Date, required: true },
}, { timestamps: true });
schema.index({ jobId: 1, slot: 1 }, { unique: true });
schema.index({ expiresAt: 1 }, { expireAfterSeconds: 0 });
module.exports = model('JobPhoto', schema);
