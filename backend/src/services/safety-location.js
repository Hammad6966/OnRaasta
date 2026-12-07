const { Schema } = require('mongoose');
const { coordinates, object } = require('../middleware/request-validation');
const fail = require('../utils/http-error');

const FRESH_MS = 60000;
const locationSchema = new Schema({
  lat: { type: Number, required: true, min: -90, max: 90 },
  lng: { type: Number, required: true, min: -180, max: 180 },
  accuracy: { type: Number, min: 0, max: 10000 },
  observedAt: { type: Date, required: true },
}, { _id: false });

function observation(input, now = Date.now()) {
  if (!object(input) || !coordinates(input) || input.lat === 0 && input.lng === 0 ||
      Object.keys(input).some(key => !['lat', 'lng', 'accuracy', 'observedAt'].includes(key)) ||
      input.accuracy !== undefined && (!Number.isFinite(input.accuracy) || input.accuracy < 0 || input.accuracy > 10000) ||
      typeof input.observedAt !== 'string' ||
      !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?Z$/.test(input.observedAt)) {
    throw fail(400, 'Invalid safety location observation');
  }
  const observedAt = new Date(input.observedAt);
  const age = now - observedAt.getTime();
  if (!(age >= -10000 && age <= FRESH_MS) ||
      observedAt.toISOString().slice(0, 19) !== input.observedAt.slice(0, 19)) {
    throw fail(400, 'Location observation is stale or invalid');
  }
  return { lat: input.lat, lng: input.lng, observedAt, accuracy: input.accuracy };
}

module.exports = { FRESH_MS, locationSchema, observation };
