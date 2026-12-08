const { requestAi } = require('./ai-client.service');
const Job = require('../models/Job');
const Bid = require('../models/Bid');
const presence = require('./presence.service');
const { sameId, idPattern } = require('./access.service');
const { pricing } = require('./accounting.service');
const fail = require('../utils/http-error');
const faults = require('../utils/fault-classes');
const deadlines = require('./job-deadlines.service');
const POLICY = 'weighted_rules_v1';
const legacyScoring = {
  weights: { skillMatch: 0.35, distanceScore: 0.25, ratingScore: 0.25, priceScore: 0.15 },
  distanceScaleKm: 15, priceScaleMinor: 5000000,
};
const components = Object.keys(legacyScoring.weights);
const fullRatingReviewCount = 5;
const unavailable = () => fail(503, 'Recommendations are unavailable. Real bids remain available; please retry.');
const unit = v => typeof v === 'number' && Number.isFinite(v) && v >= 0 && v <= 1;
const close = (a, b) => typeof a === 'number' && Number.isFinite(a) && Math.abs(a - b) <= 1e-9;

function scoringPolicy(value = legacyScoring) {
  if (!value || !value.weights || Object.keys(value.weights).length !== components.length ||
      !components.every(key => unit(value.weights[key])) ||
      !close(components.reduce((sum, key) => sum + value.weights[key], 0), 1) ||
      typeof value.distanceScaleKm !== 'number' || !(value.distanceScaleKm >= 1 && value.distanceScaleKm <= 100) ||
      !Number.isSafeInteger(value.priceScaleMinor) || value.priceScaleMinor < 50000 || value.priceScaleMinor > 20000000000) throw unavailable();
  return { weights: Object.fromEntries(components.map(key => [key, value.weights[key]])),
    distanceScaleKm: value.distanceScaleKm, priceScaleMinor: value.priceScaleMinor };
}
const client = {
  async score(input) {
    try {
      const timeout = process.env.AI_RECOMMEND_TIMEOUT_MS === undefined ? 2000 : Number(process.env.AI_RECOMMEND_TIMEOUT_MS);
      if (!Number.isInteger(timeout) || timeout < 250 || timeout > 5000) throw new Error();
      return await requestAi('/recommend', { data: input, timeout, maxBodyLength: 262144, maxContentLength: 131072 });
    } catch { throw unavailable(); }
  },
};
async function snapshot(jobId, actor) {
  const job = await Job.findById(jobId);
  if (!job) throw fail(404, 'Job not found');
  if (actor.role !== 'user' || !sameId(job.userId, actor.id)) throw fail(403, 'Only job owner may request recommendations');
  if (!deadlines.open(job)) throw fail(409, 'Job is no longer open for recommendations');
  if (!presence.validCoordinates(job.location)) throw fail(400, 'Saved job location is unavailable');
  const eligible = new Map((await presence.nearby(job.location.lat, job.location.lng)).map(item => [String(item.mechanic._id), item]));
  const bids = await Bid.find({ jobId: job._id, status: 'pending', ...deadlines.currentDeadline(new Date()) }).sort({ _id: 1 }).limit(501);
  const candidates = [], observations = new Map(), ratingEvidence = new Map();
  let truncated = bids.length > 500;
  for (const bid of bids.slice(0, 500)) {
    const item = eligible.get(String(bid.mechanicId));
    if (!item || !presence.isOnline(bid.mechanicId) || !presence.current(item.entry) ||
        !presence.validCoordinates(item.entry) ||
        presence.haversine(job.location.lat, job.location.lng, item.entry.lat, item.entry.lng) > item.entry.serviceRadius) continue;
    let quote; try { quote = pricing(bid); } catch { continue; }
    if (!idPattern.test(String(bid._id)) || !idPattern.test(String(bid.mechanicId))) continue;
    const skills = Array.isArray(item.mechanic.skills) ? item.mechanic.skills.filter(s => typeof s === 'string' && s.trim().length && s.length <= 100) : [];
    if (skills.length > 16) continue;
    const reviewCount = Number.isSafeInteger(item.mechanic.reviewCount) && item.mechanic.reviewCount > 0
      ? item.mechanic.reviewCount : 0;
    const savedRating = item.mechanic.rating;
    const rating = reviewCount > 0 && typeof savedRating === 'number' && savedRating >= 1 && savedRating <= 5
      ? savedRating : null;
    const candidate = { bidId: String(bid._id), mechanicId: String(bid.mechanicId),
      skills: [...skills].sort(), rating: rating === null ? null : rating * Math.min(reviewCount / fullRatingReviewCount, 1),
      lat: item.entry.lat, lng: item.entry.lng, serviceRadius: item.entry.serviceRadius,
      labourMinor: quote.labourMinor, partsMinor: quote.partsMinor, totalMinor: quote.totalMinor };
    if (candidates.length === 100) { truncated = true; break; }
    candidates.push(candidate); observations.set(candidate.bidId, new Date(item.entry.updatedAt).toISOString());
    ratingEvidence.set(candidate.bidId, { rating, reviewCount });
  }
  const diagnosis = job.faultClass
    ? { fault_class: job.faultClass }
    : Number.isFinite(job.aiDiagnosis?.confidence) && job.aiDiagnosis.confidence >= 0.65 && job.aiDiagnosis.confidence <= 1
      ? job.aiDiagnosis : null;
  const knownFault = faults.includes(diagnosis?.fault_class) && diagnosis.fault_class !== 'unknown';
  const input = { job: { jobId: String(job._id), location: { lat: job.location.lat, lng: job.location.lng }, aiDiagnosis: knownFault ? {
    fault_class: diagnosis.fault_class,
    ...(typeof diagnosis.skill_required === 'string' ? { skill_required: diagnosis.skill_required } : {}),
  } : null }, mechanics: candidates };
  return { input, observations, ratingEvidence, truncated, signature: JSON.stringify([input, [...ratingEvidence]]) };
}
function validated(raw, input, policy = scoringPolicy(raw?.scoringPolicy), ratingEvidence = new Map()) {
  if (raw?.policyVersion !== POLICY || !Array.isArray(raw.mechanics) || raw.mechanics.length !== input.mechanics.length) throw unavailable();
  const expected = new Map(input.mechanics.map(c => [c.bidId, c])), seen = new Set(), results = [];
  let previous;
  for (const row of raw.mechanics) {
    const c = expected.get(row?.bidId), parts = row?.components;
    if (!c || seen.has(c.bidId) || row.mechanicId !== c.mechanicId || row.totalMinor !== c.totalMinor || !unit(row.score) || !parts ||
        !components.every(k => unit(parts[k])) || ![0, 0.5, 1].includes(parts.skillMatch)) throw unavailable();
    const distance = presence.haversine(input.job.location.lat, input.job.location.lng, c.lat, c.lng);
    if (!close(row.distanceKm, distance) || !close(parts.distanceScore, Math.max(0, 1 - distance / policy.distanceScaleKm)) ||
        !close(parts.ratingScore, (c.rating ?? 0) / 5) || !close(parts.priceScore, Math.max(0, 1 - c.totalMinor / policy.priceScaleMinor)) ||
        !close(row.score, components.reduce((sum, key) => sum + policy.weights[key] * parts[key], 0)) ||
        row.ratingMissing !== (c.rating === null) || !Array.isArray(row.matchedSkills) || row.matchedSkills.length > 16 || row.matchedSkills.some(s => !c.skills.includes(s)) ||
        (parts.skillMatch === 1 && row.matchedSkills.length === 0)) throw unavailable();
    if (previous && (previous.score < row.score || previous.score === row.score && previous.bidId > row.bidId)) throw unavailable();
    previous = row;
    seen.add(c.bidId);
    // Do not let the exposed distance, factor or total reveal the exact fix.
    const distanceKm = Math.max(0.5, Math.ceil(distance * 2) / 2);
    const publicComponents = { skillMatch: parts.skillMatch, distanceScore: Math.max(0, 1 - distanceKm / policy.distanceScaleKm),
      ratingScore: parts.ratingScore, priceScore: parts.priceScore };
    const score = Number(components.reduce((sum, key) => sum + policy.weights[key] * publicComponents[key], 0).toFixed(12));
    results.push({ bidId: c.bidId, mechanicId: c.mechanicId, score, totalMinor: c.totalMinor,
      ...(ratingEvidence.get(c.bidId) ?? { rating: c.rating }), skills: c.skills,
      labourMinor: c.labourMinor, partsMinor: c.partsMinor, distanceKm, ratingMissing: row.ratingMissing,
      matchedSkills: row.matchedSkills, components: publicComponents });
  }
  return results.sort((a, b) => b.score - a.score || a.bidId.localeCompare(b.bidId));
}
async function recommend(req, res, next) {
  try {
    if (Object.keys(req.query).length) throw fail(400, 'Recommendations use the saved job, not client candidates');
    const initial = await snapshot(req.params.id, req.user);
    const raw = initial.input.mechanics.length ? await client.score(initial.input) : { policyVersion: POLICY, mechanics: [] };
    const policy = scoringPolicy(raw?.scoringPolicy);
    const rankings = validated(raw, initial.input, policy, initial.ratingEvidence);
    const latest = await snapshot(req.params.id, req.user);
    if (initial.signature !== latest.signature) throw fail(409, 'Offers or availability changed; refresh recommendations');
    res.set('Cache-Control', 'no-store').json({ success: true, data: { jobId: initial.input.job.jobId, policyVersion: POLICY, weights: policy.weights, generatedAt: new Date().toISOString(),
      locationSource: 'foreground_presence', distanceType: 'straight_line_km', truncated: latest.truncated,
      expiresAt: rankings.length ? new Date(Math.min(...rankings.map(r => Date.parse(latest.observations.get(r.bidId)) + presence.LEASE_MS))).toISOString() : null,
      rankings: rankings.map(r => ({ ...r, presenceUpdatedAt: latest.observations.get(r.bidId) })) } });
  } catch (err) { next(err); }
}
module.exports = { recommend, client, snapshot, validated };
