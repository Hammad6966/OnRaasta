const axios = require('axios');

async function requestAi(path, { params, data, timeout, maxBodyLength = 32768, maxContentLength = 16384 }) {
  const raw = process.env.AI_SERVICE_URL;
  const key = process.env.INTERNAL_API_KEY;
  if (!raw || raw.length > 1024 || !/^[A-Za-z0-9_-]{32,128}$/.test(key ?? '')) {
    throw new Error('AI service is not configured');
  }
  const url = new URL(raw);
  const local = ['127.0.0.1', '[::1]', 'localhost'].includes(url.hostname);
  if ((url.protocol !== 'https:' && !(url.protocol === 'http:' && local)) ||
      url.username || url.password || url.search || url.hash) {
    throw new Error('Invalid AI service transport configuration');
  }
  url.pathname = url.pathname.replace(/\/$/, '') + path;
  const options = {
    params, timeout, signal: AbortSignal.timeout(timeout), maxRedirects: 0, proxy: false,
    maxBodyLength, maxContentLength,
    headers: { 'X-Internal-API-Key': key, Accept: 'application/json' },
  };
  const response = data === undefined
    ? await axios.get(url.href, options)
    : await axios.post(url.href, data, options);
  return response.data;
}

module.exports = { requestAi };
