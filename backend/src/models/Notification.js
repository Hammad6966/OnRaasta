const mongoose = require('mongoose');
const { Schema } = mongoose;

const schema = new Schema({
  recipientId: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  type: { type: String, required: true },
  title: { type: String, required: true },
  message: { type: String, required: true },
  jobId: { type: Schema.Types.ObjectId, ref: 'Job' },
  entityId: Schema.Types.ObjectId,
  readAt: { type: Date, default: null },
  dedupKey: String,
}, { timestamps: true, bufferCommands: false });

schema.index({ recipientId: 1, createdAt: -1, _id: -1 });
schema.index({ recipientId: 1, readAt: 1 });
schema.index({ recipientId: 1, dedupKey: 1 }, {
  unique: true, partialFilterExpression: { dedupKey: { $type: 'string' } },
});

module.exports = mongoose.model('Notification', schema);
