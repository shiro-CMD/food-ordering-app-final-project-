// ============================================================
// DATABASE CONNECTION HELPER (cloud MongoDB, e.g. MongoDB Atlas)
// - The connection string comes ONLY from the MONGO_URI environment
//   variable (in Kubernetes it is injected from the "app-secrets" Secret).
// - Keeps retrying with back-off instead of crashing if the database is
//   temporarily unreachable, so the Pod stays "Running but not Ready".
// - Never prints the username/password.
// ============================================================
const mongoose = require('mongoose');

// Remove "user:password@" from any text before it is logged
const redact = (text) => String(text).replace(/(mongodb(?:\+srv)?:\/\/)[^@\s/]+@/gi, '$1***:***@');

// The driver pings the server every few seconds ("heartbeat"). We remember the last result,
// so readiness turns red within seconds when the database becomes unreachable.
let heartbeatFailing = false;
// true only while the driver has a working connection AND the last heartbeat succeeded
const isReady = () => mongoose.connection.readyState === 1 && !heartbeatFailing;

// true if an error means "the database cannot be reached" (not a normal validation/duplicate error)
const DB_DOWN_ERRORS = ['MongoNetworkError', 'MongoNetworkTimeoutError', 'MongoServerSelectionError', 'MongooseServerSelectionError', 'MongoNotConnectedError', 'MongoTopologyClosedError'];
const isDbDown = (e) => !!e && (DB_DOWN_ERRORS.includes(e.name) || /buffering timed out/i.test(e.message || ''));
const DB_DOWN_MESSAGE = 'Database unavailable, please retry shortly';

// Express middleware: answer 503 (not a hang or a 500) while the DB is down.
// /health and /ready are registered BEFORE this middleware, so they still work.
const requireDb = (req, res, next) =>
  isReady() ? next() : res.status(503).json({ message: DB_DOWN_MESSAGE });

// Connect in the background and retry forever (1s, 2s, 4s ... max 30s)
function connectWithRetry(service) {
  const uri = process.env.MONGO_URI;
  if (!uri) {
    // Misconfiguration: fail loudly so `kubectl logs` / CrashLoopBackOff shows the reason
    console.error(`[${service}] MONGO_URI is not set. Create the "app-secrets" Secret (see README).`);
    process.exit(1);
  }
  let attempt = 0;
  const tryConnect = async () => {
    try {
      await mongoose.connect(uri, { serverSelectionTimeoutMS: 5000, heartbeatFrequencyMS: 3000, maxPoolSize: 10 });
      attempt = 0;
      if (!tryConnect.listening) {
        tryConnect.listening = true;
        const client = mongoose.connection.getClient();
        client.on('serverHeartbeatFailed', () => { heartbeatFailing = true; });
        client.on('serverHeartbeatSucceeded', () => { heartbeatFailing = false; });
      }
      console.log(`[${service}] MongoDB connected (db="${mongoose.connection.name}")`);
    } catch (e) {
      attempt += 1;
      const wait = Math.min(30000, 1000 * 2 ** Math.min(attempt, 5));
      console.error(`[${service}] MongoDB connection failed (attempt ${attempt}): ${redact(e.message)} - retrying in ${wait / 1000}s`);
      setTimeout(tryConnect, wait);
    }
  };
  mongoose.connection.on('disconnected', () => console.warn(`[${service}] MongoDB disconnected (driver will reconnect)`));
  mongoose.connection.on('reconnected', () => console.log(`[${service}] MongoDB reconnected`));
  tryConnect();
}

module.exports = { connectWithRetry, isReady, requireDb, redact, isDbDown, DB_DOWN_MESSAGE };
