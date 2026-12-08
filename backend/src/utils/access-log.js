// Route templates are source-defined; never log request URLs, headers or bodies.
module.exports = (tokens, req, res) => JSON.stringify({
  level: 'info',
  event: 'http_request',
  method: req.method,
  route: typeof req.route?.path === 'string' ? req.route.path : null,
  status: res.statusCode,
  durationMs: Number(tokens['response-time'](req, res)) || null,
});
