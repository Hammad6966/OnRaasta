'use strict';

const token = window.location.hash.slice(1);
const statusLine = document.getElementById('status');
const updatedLine = document.getElementById('updated');
const map = document.getElementById('map');
let expires = Date.now() + 31 * 60000;
let expiryTimer;
let stopped = false;

function clearPoint(message) {
  statusLine.textContent = message;
  updatedLine.textContent = '';
  map.hidden = true;
  map.removeAttribute('href');
}
function stop() {
  stopped = true;
  clearTimeout(expiryTimer);
  clearPoint('This sharing link has ended or is unavailable.');
}
async function refresh() {
  if (stopped || Date.now() >= expires) return stop();
  if (document.hidden) {
    clearPoint('Checking the location when this page is visible again.');
    setTimeout(refresh, 12000);
    return;
  }
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 8000);
  try {
    const reply = await fetch('/share/location/status', {
      method: 'POST', cache: 'no-store', credentials: 'omit', signal: controller.signal,
      headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ token }),
    });
    if (!reply.ok) throw new Error('Refresh unavailable');
    const { data } = await reply.json();
    if (stopped || data?.status !== 'active') return stop();
    const remaining = Date.parse(data.expiresAt) - Date.now();
    if (!Number.isFinite(remaining) || remaining <= 0) return stop();
    expires = Date.parse(data.expiresAt);
    clearTimeout(expiryTimer);
    expiryTimer = setTimeout(stop, remaining);
    if (!data.location) {
      clearPoint('Location unavailable. Waiting for a driver update.');
    } else {
      statusLine.textContent = data.freshness === 'fresh'
        ? 'Recent location' : 'Stale location. The driver may have moved.';
      updatedLine.textContent = 'Last update ' + new Date(data.lastUpdateAt).toLocaleString();
      const url = new URL('https://www.google.com/maps/search/');
      url.searchParams.set('api', '1');
      url.searchParams.set('query', `${data.location.lat},${data.location.lng}`);
      map.href = url.href;
      map.hidden = false;
    }
  } catch {
    if (!stopped) clearPoint('Location unavailable. Retrying shortly.');
  } finally {
    clearTimeout(timeout);
  }
  if (!stopped) setTimeout(refresh, 12000);
}

if (/^[A-Za-z0-9_-]{43}$/.test(token)) refresh();
else stop();
