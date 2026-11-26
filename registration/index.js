// ============================================================
// REGISTRATION SERVICE  (the "sign-up desk")
// Creates new user accounts and checks if an email is free.
// ============================================================

// Load settings from the .env file
require('dotenv').config();
// Express = web framework
const express = require('express');
// Mongoose = talks to the MongoDB database
const mongoose = require('mongoose');
// Database helper: retry-connect, readiness state, 503 guard (see db.js)
const { connectWithRetry, isReady, requireDb, isDbDown, DB_DOWN_MESSAGE } = require('./db');
// bcryptjs = scrambles (hashes) passwords before saving
const bcrypt = require('bcryptjs');
// The User blueprint (what a user looks like in the database)
const User = require('./user');

// Create the app
const app = express();
// Allow the app to read JSON sent in request bodies
app.use(express.json());

// Health check: Docker asks "are you alive?"
app.get('/health', (req, res) => res.json({ status: 'ok', service: 'registration' }));

// Readiness check: Kubernetes only sends traffic when the cloud database is connected
app.get('/ready', (req, res) => isReady()
  ? res.json({ status: 'ready', service: 'registration', database: 'connected' })
  : res.status(503).json({ status: 'not-ready', service: 'registration', database: 'disconnected' }));
// Every route below needs the database: answer 503 while it is unavailable
app.use(requireDb);

// SIGN UP: create a new account
// POST /register
app.post('/register', async (req, res) => {
  try {
    // Read the fields from the request body ("|| {}" avoids a crash if empty)
    const { name, email, password, role, adminKey } = req.body || {};
    // name, email and password must all be non-empty text, otherwise 400 Bad Request
    if (typeof name !== 'string' || typeof email !== 'string' || typeof password !== 'string' || !name || !email || !password)
      return res.status(400).json({ message: 'name, email and password are required' });
    // Password must be at least 6 characters
    if (password.length < 6)
      return res.status(400).json({ message: 'Password must be at least 6 characters' });

    // If someone already registered with this email -> 409 Conflict
    if (await User.findOne({ email: email.toLowerCase() }))
      return res.status(409).json({ message: 'Email already registered' });

    // Everyone is a CUSTOMER by default
    let finalRole = 'CUSTOMER';
    // Someone asking to be ADMIN must know the secret admin key
    if (role === 'ADMIN') {
      // Wrong or missing key -> 403 Forbidden (stops random people becoming admin)
      if (!process.env.ADMIN_KEY || adminKey !== process.env.ADMIN_KEY)
        return res.status(403).json({ message: 'Invalid admin key' });
      // Key is correct, so allow ADMIN
      finalRole = 'ADMIN';
    }

    // Save the new user in the database
    const user = await User.create({
      name,
      email,
      // Scramble the password ("10" = how much work the scrambling takes)
      passwordHash: await bcrypt.hash(password, 10),
      role: finalRole,
    });
    // 201 Created. Send back the user info WITHOUT the password.
    res.status(201).json({ id: user._id, name: user.name, email: user.email, role: user.role });
  } catch (e) {
    // Anything unexpected -> 500 Server Error
    isDbDown(e) ? res.status(503).json({ message: DB_DOWN_MESSAGE }) : res.status(500).json({ message: e.message });
  }
});

// CHECK EMAIL: lets the front end warn "email already taken"
// GET /register/check-email?email=a@b.com
app.get('/register/check-email', async (req, res) => {
  try {
    // Read the email from the URL and make it lowercase
    const email = String(req.query.email || '').toLowerCase();
    // No email given -> 400
    if (!email) return res.status(400).json({ message: 'email query param required' });
    // "available" is true if no user has this email yet
    res.json({ email, available: !(await User.exists({ email })) });
  } catch (e) {
    isDbDown(e) ? res.status(503).json({ message: DB_DOWN_MESSAGE }) : res.status(500).json({ message: e.message });
  }
});

// Use the port from settings, or 8081 if none is set
const PORT = process.env.PORT || 8081;
// Start listening immediately; connect to the cloud database in the background with retry.
// (Liveness /health stays green; readiness /ready turns green once MongoDB is connected.)
const server = app.listen(PORT, () => console.log(`Registration service on ${PORT}`));
// Kubernetes stops a Pod with SIGTERM. Node as PID 1 ignores it by default, which would make every
// rollout wait 30s for a forced kill. Close the server and exit promptly instead.
for (const sig of ['SIGTERM', 'SIGINT']) process.on(sig, () => { server.close(() => process.exit(0)); setTimeout(() => process.exit(0), 5000).unref(); });
connectWithRetry('registration');
