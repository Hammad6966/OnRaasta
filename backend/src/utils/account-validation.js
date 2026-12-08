function normalizePhone(value) {
  if (typeof value !== 'string' || value.length > 32) return null;
  const compact = value.trim().replace(/[ -]/g, '');
  return /^(?:\+92|0092|92|0)?(3\d{9})$/.exec(compact)?.[1] ?? null;
}
const plainText = (value, min, max) => typeof value === 'string' &&
  value.trim().length >= min && value.length <= max && !/[<>\x00-\x1f\x7f]/.test(value);
const validName = value => plainText(value, 2, 100);
const validEmail = value => typeof value === 'string' && value.length <= 254 &&
  /^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$/.test(value.trim());
const registrationPassword = value => typeof value === 'string' && value.trim().length >= 8 &&
  !value.includes('\0') && Buffer.byteLength(value, 'utf8') <= 72;
const loginPhone = value => normalizePhone(value) ?? (typeof value === 'string' && /^\d{10}$/.test(value) ? value : null);
module.exports = { normalizePhone, loginPhone, plainText, validName, validEmail, registrationPassword };
