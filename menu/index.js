// ============================================================
// MENU SERVICE  (the "menu board")
// CRUD = Create, Read, Update, Delete food items.
// It does no login checks itself, the gateway already did that.
// ============================================================

// Load settings from the .env file
require('dotenv').config();
// Express = web framework
const express = require('express');
// Mongoose = talks to the MongoDB database
const mongoose = require('mongoose');
// Database helper: retry-connect, readiness state, 503 guard (see db.js)
const { connectWithRetry, isReady, requireDb, isDbDown, DB_DOWN_MESSAGE } = require('./db');
// The MenuItem blueprint (what a food item looks like)
const MenuItem = require('./model');

// Create the app
const app = express();
// Allow the app to read JSON sent in request bodies
app.use(express.json());

// Helper for errors, so we don't repeat this in every route.
// Bad id or bad data -> 400 (user's mistake). Anything else -> 500 (server's mistake).
const fail = (res, e) => isDbDown(e)
  ? res.status(503).json({ message: DB_DOWN_MESSAGE })   // database unreachable -> 503, not a raw driver error
  : res.status(['CastError', 'ValidationError'].includes(e.name) ? 400 : 500).json({ message: e.message });

// Health check: Docker asks "are you alive?"
app.get('/health', (req, res) => res.json({ status: 'ok', service: 'menu' }));

// Readiness check: Kubernetes only sends traffic when the cloud database is connected
app.get('/ready', (req, res) => isReady()
  ? res.json({ status: 'ready', service: 'menu', database: 'connected' })
  : res.status(503).json({ status: 'not-ready', service: 'menu', database: 'disconnected' }));
// Every route below needs the database: answer 503 while it is unavailable
app.use(requireDb);

// CREATE: add a new food item (admin only, enforced by the gateway)
// CREATE
app.post('/menu', async (req, res) => {
  // Save the request body as a new item and reply 201 Created
  try { res.status(201).json(await MenuItem.create(req.body)); } catch (e) { fail(res, e); }
});

// READ ALL: list all items, optionally only one category
// READ all (?category=Pizza)
app.get('/menu', async (req, res) => {
  try {
    // If the URL has ?category=Pizza, filter by it. Otherwise no filter (get everything).
    const filter = req.query.category ? { category: req.query.category } : {};
    // Find the items, newest first
    res.json(await MenuItem.find(filter).sort({ createdAt: -1 }));
  } catch (e) { fail(res, e); }
});

// READ ONE: get a single item by its id
// READ one
app.get('/menu/:id', async (req, res) => {
  try {
    // Look it up by the id in the URL
    const item = await MenuItem.findById(req.params.id);
    // Found -> send it. Not found -> 404.
    item ? res.json(item) : res.status(404).json({ message: 'Menu item not found' });
  } catch (e) { fail(res, e); }
});

// UPDATE: change an item (admin only)
// UPDATE
app.put('/menu/:id', async (req, res) => {
  try {
    // Find by id and apply the changes.
    // new: true = return the updated item. runValidators = re-check the rules (e.g. no negative price).
    const item = await MenuItem.findByIdAndUpdate(req.params.id, req.body, { new: true, runValidators: true });
    // Found -> send the updated item. Not found -> 404.
    item ? res.json(item) : res.status(404).json({ message: 'Menu item not found' });
  } catch (e) { fail(res, e); }
});

// DELETE: remove an item (admin only)
// DELETE
app.delete('/menu/:id', async (req, res) => {
  try {
    // Find by id and remove it
    const item = await MenuItem.findByIdAndDelete(req.params.id);
    // Removed -> "Deleted". Not found -> 404.
    item ? res.json({ message: 'Deleted' }) : res.status(404).json({ message: 'Menu item not found' });
  } catch (e) { fail(res, e); }
});

// Use the port from settings, or 8083 if none is set
const PORT = process.env.PORT || 8083;
// Start listening immediately; connect to the cloud database in the background with retry.
// (Liveness /health stays green; readiness /ready turns green once MongoDB is connected.)
const server = app.listen(PORT, () => console.log(`Menu service on ${PORT}`));
// Kubernetes stops a Pod with SIGTERM. Node as PID 1 ignores it by default, which would make every
// rollout wait 30s for a forced kill. Close the server and exit promptly instead.
for (const sig of ['SIGTERM', 'SIGINT']) process.on(sig, () => { server.close(() => process.exit(0)); setTimeout(() => process.exit(0), 5000).unref(); });
connectWithRetry('menu');
