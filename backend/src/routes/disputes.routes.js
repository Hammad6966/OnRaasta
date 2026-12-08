const express = require('express');
const { verifyToken, verifyRole } = require('../middleware/auth.middleware');
const v = require('../middleware/request-validation');
const { idPattern } = require('../services/access.service');
const disputes = require('../services/dispute.service');
const fail = require('../utils/http-error');

const participant = express.Router();
const admin = express.Router();
const plain = (value, max, multiline = false) => typeof value === 'string' && value.trim().length >= 3 &&
  value.length <= max && !(multiline ? /[<>\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/ : /[<>\x00-\x1f\x7f]/).test(value);
function validFields(body, fields) {
  return v.object(body) && Object.keys(body).length === fields.length && fields.every(field => Object.hasOwn(body, field));
}
const route = handler => async (req, res, next) => {
  try { await handler(req, res); } catch (error) { next(error); }
};
const send = (res, data, status = 200) => res.status(status).json({ success: true, data });

participant.use((req, res, next) => { res.set('Cache-Control', 'private, no-store'); next(); });
participant.use(verifyToken, verifyRole('user', 'mechanic'));
participant.post('/', verifyRole('user'), route(async (req, res) => {
  const input = req.body;
  if (!validFields(input, ['jobId', 'reason', 'description']) || typeof input.jobId !== 'string' || !idPattern.test(input.jobId) ||
      !plain(input.reason, 120) || !plain(input.description, 2000, true)) throw fail(400, 'Enter a valid job, reason (3–120 characters), and description (3–2000 characters)');
  send(res, await disputes.raise(req.user, input), 201);
}));
participant.get('/job/:id', v.id, route(async (req, res) => send(res, await disputes.participantView(req.user, req.params.id))));

// Mounted under the existing authenticated Admin router.
admin.get('/', route(async (req, res) => res.json({ success: true, ...await disputes.list(req.query) })));
admin.get('/:id', v.id, route(async (req, res) => send(res, await disputes.detail(req.params.id))));
admin.patch('/:id/review', v.id, v.accept, route(async (req, res) => send(res, await disputes.adjudicate(req.user, req.params.id))));
admin.patch('/:id/resolve', v.id, route(async (req, res) => {
  const input = req.body;
  if (!validFields(input, ['decision', 'explanation']) || !['driver', 'mechanic'].includes(input.decision) ||
      !plain(input.explanation, 500, true)) throw fail(400, 'Select a decision and provide an explanation (3–500 characters)');
  send(res, await disputes.adjudicate(req.user, req.params.id, input));
}));

module.exports = { participant, admin };
