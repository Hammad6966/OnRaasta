require('dotenv').config();
const http = require('http');
const mongoose = require('mongoose');
const app = require('./app');
const Bid = require('./models/Bid');
const { initSocket } = require('./socket/socket');
const server = http.createServer(app);
const readOnly = process.env.INFRA_READ_ONLY === 'true';
const startupErrorNames = new Set([
  'Error', 'TypeError', 'RangeError', 'SyntaxError', 'MongooseError',
  'MongooseServerSelectionError', 'MongoServerSelectionError', 'MongoServerError',
  'MongoNetworkError', 'MongoNetworkTimeoutError', 'MongoParseError', 'MongoInvalidArgumentError',
]);
const startupErrorCodes = new Set([
  'MODULE_NOT_FOUND', 'ERR_MODULE_NOT_FOUND', 'ENOTFOUND', 'EAI_AGAIN',
  'ECONNREFUSED', 'ECONNRESET', 'ETIMEDOUT', 'EADDRINUSE', 'EACCES',
]);

async function connectWithRetry(attempt = 1) {
  let stage = 'database_connection';
  try {
    const uri = process.env.MONGODB_URI || process.env.MONGO_URI;
    if (process.env.MONGODB_URI && process.env.MONGO_URI && process.env.MONGODB_URI !== process.env.MONGO_URI) throw new Error('Conflicting MongoDB configuration');
    await mongoose.connect(uri, { autoIndex: !readOnly, autoCreate: !readOnly });
    // Never silently drop indexes or repair existing records during startup.
    if (!readOnly) {
      stage = 'database_indexes';
      await Bid.createIndexes();
      await require('./models/Job').createIndexes();
      await require('./models/Notification').createIndexes();
      await require('./models/SosAlert').createIndexes();
      await require('./models/LocationShare').createIndexes();
      stage = 'push_devices';
      require('./services/push-device.service').prepare().catch(() => console.warn('Push device indexes unavailable'));
      stage = 'firebase';
      require('./services/fcm.service').initialize();
      // Additive initialization: audit writes must not create a collection in a transaction.
      stage = 'database_collections';
      const AdminLog = require('./models/AdminLog');
      await AdminLog.createCollection();
      await AdminLog.createIndexes();
      const Dispute = require('./models/Dispute');
      await Dispute.createCollection();
      await Dispute.createIndexes();
      const JobPhoto = require('./models/JobPhoto');
      await JobPhoto.createCollection();
      await JobPhoto.createIndexes();
      const DocumentReview = require('./models/DocumentReview');
      await DocumentReview.createCollection();
      await DocumentReview.createIndexes();
      // Socket startup includes expired-location cleanup writes. Never run it
      // against the application database during read-only infrastructure probes.
      stage = 'socket_initialization';
      initSocket(server);
    }
    stage = 'http_listener';
    const port = process.env.PORT || 5000;
    const localOtp = process.env.OTP_DELIVERY_MODE === 'development';
    const host = process.env.HOST || (localOtp ? '127.0.0.1' : '0.0.0.0');
    if (localOtp && !['127.0.0.1', '::1'].includes(host)) throw new Error('Development OTP requires a loopback listener');
    server.listen(port, host, () => console.log(`OnRaasta backend running on port ${port}${readOnly ? ' (read-only verification)' : ''}`));
  } catch (err) {
    const code = err?.code;
    console.error(JSON.stringify({
      level: 'error', event: 'backend_startup_failed', attempt, stage,
      errorName: startupErrorNames.has(err?.name) ? err.name : 'Error',
      code: Number.isSafeInteger(code) || startupErrorCodes.has(code) ? code : undefined,
    }));

    if (attempt < 5) {
      setTimeout(() => connectWithRetry(attempt + 1), 5000);
    } else {
      console.error('Backend startup failed after 5 attempts.');
      process.exit(1);
    }
  }
}
connectWithRetry();
