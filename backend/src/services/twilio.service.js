const twilio = require('twilio');
const { timingSafeEqual } = require('node:crypto');
const fail = require('../utils/http-error');

function deliveryMode() {
  if (process.env.OTP_DELIVERY_MODE === 'development' &&
      process.env.NODE_ENV === 'development' && /^\d{6}$/.test(process.env.DEV_OTP ?? '')) {
    return 'development';
  }
  if (process.env.OTP_DELIVERY_MODE === 'twilio' && process.env.TWILIO_ACCOUNT_SID &&
      process.env.TWILIO_AUTH_TOKEN && process.env.TWILIO_VERIFY_SERVICE_SID) return 'twilio';
  throw fail(503, 'Phone verification is unavailable');
}

const verifyService = () => twilio(process.env.TWILIO_ACCOUNT_SID, process.env.TWILIO_AUTH_TOKEN,
  { timeout: 8000 }).verify.v2.services(process.env.TWILIO_VERIFY_SERVICE_SID);

async function sendOtp(phone, previousSid) {
  const delivery = deliveryMode();
  if (delivery === 'development') return { delivery };
  const service = verifyService();
  if (previousSid) {
    try { await service.verifications(previousSid).update({ status: 'canceled' }); }
    catch (error) { if (error.status !== 404) throw fail(503, 'Unable to replace verification code'); }
  }
  try {
    const result = await service.verifications.create({ to: `+92${phone}`, channel: 'sms' });
    if (result.status !== 'pending' || !/^VE[0-9a-f]{32}$/i.test(result.sid) || previousSid === result.sid) {
      throw new Error('Invalid verification response');
    }
    return { delivery, providerSid: result.sid };
  } catch { throw fail(503, 'Unable to start phone verification'); }
}

async function verifyOtp(challenge, code) {
  const delivery = deliveryMode();
  if (delivery !== challenge.delivery) throw fail(503, 'Verification configuration changed. Request a new code.');
  if (delivery === 'development') {
    const bytes = Buffer.from(code);
    return bytes.length === 6 && timingSafeEqual(bytes, Buffer.from(process.env.DEV_OTP)) ? 'approved' : 'rejected';
  }
  try {
    const result = await verifyService().verificationChecks.create({ verificationSid: challenge.providerSid, code });
    return result.status === 'approved' && result.sid === challenge.providerSid ? 'approved' : 'rejected';
  } catch (error) {
    if (Number(error.code) === 60202) return 'locked';
    if (error.status === 404) return 'ended';
    throw fail(503, 'Unable to check verification code');
  }
}

module.exports = { deliveryMode, sendOtp, verifyOtp };
