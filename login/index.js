// ============================================================
// LOGIN SERVICE  (the "ID checker")
// Checks email + password and hands back a JWT token (a digital
// wristband the user shows on every later request).
// ============================================================

// Load settings from the .env file
require('dotenv').config();
// Express = web framework
const express = require('express');
// Mongoose = talks to the MongoDB database
const mongoose = require('mongoose');
// Database helper: retry-connect, readiness state, 503 guard (see db.js)
const { connectWithRetry, isReady, requireDb, isDbDown, DB_DOWN_MESSAGE } = require('./db');
// bcryptjs = compares a typed password with the scrambled (hashed) one
const bcrypt = require('bcryptjs');
// jsonwebtoken = creates and checks tokens
const jwt = require('jsonwebtoken');
// The User blueprint (what a user looks like in the database)
const User = require('./user');

// Create the app
const app = express();
// Allow the app to read JSON sent in request bodies
app.use(express.json());

// Health check: Docker asks "are you alive?"
app.get('/health', (req, res) => res.json({ status: 'ok', service: 'login' }));

// Readiness check: Kubernetes only sends traffic when the cloud database is connected
app.get('/ready', (req, res) => isReady()
  ? res.json({ status: 'ready', service: 'login', database: 'connected' })
  : res.status(503).json({ status: 'not-ready', service: 'login', database: 'disconnected' }));
// Every route below needs the database: answer 503 while it is unavailable
app.use(requireDb);

// LOG IN: user sends email + password, gets a token back
// POST /login  -> JWT
app.post('/login', async (req, res) => {
  try {
    // Read email and password from the request body ("|| {}" avoids a crash if empty)
    const { email, password } = req.body || {};
    // Both must be text, otherwise 400 Bad Request
    if (typeof email !== 'string' || typeof password !== 'string')
      return res.status(400).json({ message: 'email and password are required' });

    // Look for the user in the database (emails are stored in lowercase)
    const user = await User.findOne({ email: email.toLowerCase() });
    // User not found OR password doesn't match -> 401.
    // The message is vague on purpose so attackers can't tell which part was wrong.
    if (!user || !(await bcrypt.compare(password, user.passwordHash)))
      return res.status(401).json({ message: 'Invalid email or password' });

    // Create the token: stores userId and role, signed with the secret, expires in 1 hour
    const token = jwt.sign({ userId: user._id, role: user.role }, process.env.JWT_SECRET, { expiresIn: '1h' });
    // Send the token back to the user
    res.json({ token, role: user.role, expiresIn: '1h' });
  } catch (e) {
    // Anything unexpected -> 500 Server Error
    isDbDown(e) ? res.status(503).json({ message: DB_DOWN_MESSAGE }) : res.status(500).json({ message: e.message });
  }
});

// CHECK A TOKEN: tells you whether a token is real and not expired
// POST /validate  (body.token or Authorization: Bearer)
app.post('/validate', (req, res) => {
  // Read the Authorization header (may be empty)
  const header = req.headers.authorization || '';
  // Take the token from the body, or from "Bearer <token>" ("slice(7)" cuts off "Bearer ")
  const token = (req.body && req.body.token) || (header.startsWith('Bearer ') ? header.slice(7) : null);
  // No token given -> 400
  if (!token) return res.status(400).json({ message: 'token required' });
  try {
    // verify() checks the signature and expiry. Valid -> return the contents.
    res.json({ valid: true, payload: jwt.verify(token, process.env.JWT_SECRET) });
  } catch (e) {
    // Invalid or expired -> 401
    res.status(401).json({ valid: false, message: e.name === 'TokenExpiredError' ? 'Token expired' : 'Invalid token' });
  }
});

// Use the port from settings, or 8082 if none is set
const PORT = process.env.PORT || 8082;
// Start listening immediately; connect to the cloud database in the background with retry.
// (Liveness /health stays green; readiness /ready turns green once MongoDB is connected.)
const server = app.listen(PORT, () => console.log(`Login service on ${PORT}`));
// Kubernetes stops a Pod with SIGTERM. Node as PID 1 ignores it by default, which would make every
// rollout wait 30s for a forced kill. Close the server and exit promptly instead.
for (const sig of ['SIGTERM', 'SIGINT']) process.on(sig, () => { server.close(() => process.exit(0)); setTimeout(() => process.exit(0), 5000).unref(); });
connectWithRetry('login');
