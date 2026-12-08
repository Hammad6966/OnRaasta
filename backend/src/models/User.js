const mongoose = require('mongoose');

const userSchema = new mongoose.Schema(
  {
    name: {
      type: String,
      required: true,
      trim: true,
      minlength: 2,
    },
    email: {
      type:      String,
      trim:      true,
      lowercase: true,
      sparse:    true,
      unique:    true,
      default:   undefined,
    },
    phone: {
      type: String,
      required: true,
      unique: true,
      trim: true,
    },
    passwordHash: {
      type: String,
      required: true,
    },
    role: {
      type: String,
      enum: ['user', 'mechanic', 'admin'],
      default: 'user',
    },
    isVerified: { type: Boolean, default: false },
    isActive:   { type: Boolean, default: true  },
    registrationOtp: { type: new mongoose.Schema({
      id: String, proofHash: String, providerSid: String, delivery: String, ready: Boolean,
      expiresAt: Date, resendAt: Date, attempts: Number, checkingUntil: Date,
    }, { _id: false }), select: false },
    photo: { fileId: mongoose.Schema.Types.ObjectId, updatedAt: Date },
    vehicleIds: [{ type: mongoose.Schema.Types.ObjectId, ref: 'Vehicle' }],
    emergencyContacts: [
      {
        name:  { type: String },
        phone: { type: String },
        relationship: { type: String, trim: true, maxlength: 60 },
      },
    ],
    failedLoginAttempts: { type: Number, default: 0 },
    lockoutUntil:        { type: Date },
  },
  { timestamps: true },
);

userSchema.index({ role: 1, createdAt: -1, _id: -1 });
module.exports = mongoose.model('User', userSchema);
