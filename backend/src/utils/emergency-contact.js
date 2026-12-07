function contactPhone(input) {
  if (typeof input !== 'string' || input.length > 40) return null;
  const compact = input.replace(/[\s()-]/g, '');
  let number;
  if (/^0[1-9]\d{8,9}$/.test(compact)) number = '+92' + compact.slice(1);
  else if (/^3\d{9}$/.test(compact)) number = '+92' + compact;
  else if (compact.startsWith('00')) number = '+' + compact.slice(2);
  else number = compact.startsWith('+') ? compact : '+' + compact;
  return /^\+[1-9]\d{9,14}$/.test(number) ? number : null;
}

module.exports = { contactPhone };
