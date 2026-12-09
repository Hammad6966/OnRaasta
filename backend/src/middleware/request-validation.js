const { body, param, query } = require('express-validator');
const { validateRequest } = require('./validation.middleware');
const { idPattern } = require('../services/access.service');
const { validOtpCode } = require('../services/twilio.service');
const { normalizePhone, loginPhone, plainText, validName, validEmail, registrationPassword } = require('../utils/account-validation');
const object = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const finite = (v, min, max) => typeof v === 'number' && Number.isFinite(v) && v >= min && v <= max;
const money = (v, min, max) => finite(v, min, max) && /^\d+(?:\.\d{1,2})?$/.test(String(v));
const text = (v, min, max) => typeof v === 'string' && v.trim().length >= min && v.length <= max;
const only = (v, keys) => object(v) && Object.keys(v).every(k => keys.includes(k));
function utcTimestamp(value) {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{3})?Z$/.test(value)) return false;
  const date = new Date(value);
  return Number.isFinite(date.getTime()) &&
    date.toISOString() === (value.length === 20 ? value.replace('Z', '.000Z') : value);
}
const coordinates = (v) => object(v) && finite(v.lat, -90, 90) && finite(v.lng, -180, 180);
const faults = require('../utils/fault-classes');
const states = ['pending', 'bidding', 'accepted', 'en_route', 'arrived', 'in_progress', 'disputed', 'completed', 'cancelled'];
function diagnosis(v) {
  if (v == null) return true;
  return only(v, ['fault_class', 'confidence', 'cost_min', 'cost_max', 'skill_required']) &&
    faults.includes(v.fault_class) && finite(v.confidence, 0, 1) &&
    finite(v.cost_min, 0, 1e8) && finite(v.cost_max, v.cost_min, 1e8) && text(v.skill_required, 1, 100);
}
const check = (predicate, message) => [body().custom(v => {
  if (!predicate(v)) throw new Error(message);
  return true;
}), validateRequest];
const phone = v => normalizePhone(v) !== null;
const registrationToken = v => typeof v === 'string' && /^[a-f0-9]{64}$/.test(v);
const vehicle = (v, create) => only(v, ['make', 'model', 'year', 'color', 'plate', 'isPrimary']) && Object.keys(v).length > 0 &&
  (!create || ['make', 'model', 'plate'].every(k => v[k] !== undefined)) &&
  ['make', 'model', 'color'].every(k => v[k] === undefined || plainText(v[k], 1, 80)) &&
  (v.plate === undefined || text(v.plate, 2, 30) && /^[A-Za-z0-9 -]+$/.test(v.plate)) &&
  (v.year === undefined || Number.isInteger(v.year) && finite(v.year, 1900, new Date().getUTCFullYear() + 1)) &&
  (v.isPrimary === undefined || typeof v.isPrimary === 'boolean');
module.exports = {
  vehicleCreate: check(v => vehicle(v, true), 'Invalid vehicle details'),
  vehicleUpdate: check(v => vehicle(v, false), 'Invalid vehicle details'),
  mechanicProfile: check(v => only(v, ['name', 'skills', 'shopAddress', 'serviceRadius']) && (v.name === undefined || validName(v.name)) && Object.keys(v).length > 0 &&
    (v.skills === undefined || Array.isArray(v.skills) && v.skills.length <= 16 && new Set(v.skills).size === v.skills.length && v.skills.every(s => require('../utils/profile-policy').skills.includes(s))) &&
    (v.shopAddress === undefined || text(v.shopAddress, 0, 500)) &&
    (v.serviceRadius === undefined || finite(v.serviceRadius, 1, 100)), 'Invalid mechanic profile'),
  object, coordinates, states,
  id: [param('id').isMongoId(), validateRequest],
  mechanicId: [param('mechanicId').isMongoId(), validateRequest],
  bidQuery: [query('jobId').isMongoId(), validateRequest],
  nearby: [query().custom(v => {
    if (!only(v, ['lat', 'lng']) || typeof v.lat !== 'string' || typeof v.lng !== 'string' ||
        !v.lat.trim() || !v.lng.trim() || !coordinates({ lat: Number(v.lat), lng: Number(v.lng) })) {
      throw new Error('Invalid coordinates');
    }
    return true;
  }), validateRequest],
  register: check(v => only(v, ['name', 'email', 'phone', 'password', 'role']) &&
    validName(v.name) && phone(v.phone) && registrationPassword(v.password) && validEmail(v.email) &&
    (v.role === undefined || ['user', 'mechanic'].includes(v.role)), 'Invalid registration details or role'),
  login: check(v => only(v, ['phone', 'password']) && loginPhone(v.phone) && text(v.password, 1, 128), 'Invalid login details'),
  otp: check(v => only(v, ['phone', 'otp', 'code', 'registrationToken']) && phone(v.phone) &&
    registrationToken(v.registrationToken) && (v.otp === undefined || v.code === undefined) &&
    validOtpCode(v.otp ?? v.code), 'Invalid OTP request'),
  resend: check(v => only(v, ['phone', 'registrationToken']) && phone(v.phone) &&
    registrationToken(v.registrationToken), 'Invalid OTP resend request'),
  refresh: check(v => only(v, ['refreshToken']) && text(v.refreshToken, 1, 4096), 'Invalid refresh request'),
  adminLogin: check(v => only(v, ['email', 'password']) && text(v.email, 3, 254) &&
    /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(v.email) && text(v.password, 1, 128), 'Invalid login details'),
  job: check(v => only(v, ['description', 'location', 'faultClass', 'aiDiagnosis', 'photos', 'vehicleId']) &&
    text(v.description, 1, 2000) && only(v.location, ['lat', 'lng', 'address']) && coordinates(v.location) &&
    (v.location.address === undefined || v.location.address === '' || plainText(v.location.address, 1, 500)) && diagnosis(v.aiDiagnosis) &&
    (v.faultClass === undefined || faults.includes(v.faultClass) && v.aiDiagnosis == null) &&
    (v.photos === undefined || Array.isArray(v.photos) && v.photos.length === 0) &&
    (v.vehicleId === undefined || typeof v.vehicleId === 'string' && idPattern.test(v.vehicleId)), 'Invalid breakdown request'),
  bid: check(v => only(v, ['jobId', 'mechanicId', 'labourCost', 'partsCost', 'totalCost', 'eta', 'estimatedBookingAt']) &&
    (v.estimatedBookingAt === undefined || utcTimestamp(v.estimatedBookingAt) && new Date(v.estimatedBookingAt).getTime() > Date.now()) &&
    typeof v.jobId === 'string' && idPattern.test(v.jobId) &&
    (v.mechanicId === undefined || typeof v.mechanicId === 'string' && idPattern.test(v.mechanicId)) &&
    money(v.labourCost, 500, 1e8) && money(v.partsCost ?? 0, 0, 1e8) &&
    money(v.totalCost, 500, 2e8) && Number.isInteger(v.eta) && finite(v.eta, 1, 1440) &&
    Math.round(v.totalCost * 100) === Math.round(v.labourCost * 100) + Math.round((v.partsCost ?? 0) * 100),
  'Invalid costs or ETA; labour must be at least PKR 500 and total must match components'),
  status: check(v => only(v, ['status', 'expectedStatus', 'expectedVersion', 'reason']) && states.includes(v.status) && v.status !== 'disputed' &&
    (v.reason === undefined || v.status === 'cancelled' && text(v.reason, 3, 500) && !/[\x00-\x1f<>]/.test(v.reason)) &&
    (v.expectedStatus === undefined || states.includes(v.expectedStatus)) &&
    (v.expectedVersion === undefined || Number.isSafeInteger(v.expectedVersion) && v.expectedVersion >= 0), 'Invalid job status'),
  accept: check(v => v === undefined || only(v, []) || v === null, 'Acceptance does not accept assignment fields'),
  review: check(v => only(v, ['stars', 'tags', 'comment']) && Number.isInteger(v.stars) && finite(v.stars, 1, 5) &&
    (v.comment === undefined || text(v.comment, 0, 300)) &&
    (v.tags === undefined || Array.isArray(v.tags) && v.tags.length <= 3 && new Set(v.tags).size === v.tags.length && v.tags.every(t => require('../utils/review-policy').tags.includes(t))), 'Invalid review'),
  verification: check(v => only(v, ['status', 'rejectionReason']) && ['verified', 'rejected'].includes(v.status) &&
    (v.rejectionReason === undefined || text(v.rejectionReason, 0, 500)), 'Invalid verification decision'),
  profile: check(v => only(v, ['name', 'email', 'emergencyContacts']) &&
    (v.name === undefined || validName(v.name)) &&
    (v.email === undefined || validEmail(v.email)) &&
    (v.emergencyContacts === undefined || validContacts(v.emergencyContacts)), 'Invalid profile or emergency contacts'),
};

function validContacts(contacts) {
  const { contactPhone } = require('../utils/emergency-contact');
  return Array.isArray(contacts) && contacts.length <= 5 &&
    contacts.every(c => only(c, ['name', 'phone', 'relationship']) && text(c.name, 1, 100) &&
      contactPhone(c.phone) && (c.relationship === undefined || text(c.relationship, 0, 60))) &&
    new Set(contacts.map(c => contactPhone(c.phone))).size === contacts.length;
}
