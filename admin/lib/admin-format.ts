export function formatMinor(value: string | number | null | undefined) {
  if (value == null || (typeof value === 'number' && !Number.isSafeInteger(value)) ||
      !/^\d+$/.test(String(value))) return 'Unavailable';
  const n = BigInt(value);
  return `PKR ${(n / BigInt(100)).toLocaleString('en-PK')}.${String(n % BigInt(100)).padStart(2, '0')}`;
}

export function formatDate(value: string | null | undefined) {
  const date = value ? new Date(value) : null;
  return date && Number.isFinite(date.getTime()) ? date.toLocaleString() : 'Unavailable';
}
