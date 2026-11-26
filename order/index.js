// ============================================================
// ORDER SERVICE  (the "kitchen")
// Places orders, lists orders, updates status, deletes orders.
// This service runs TWICE (order1 and order2); Nginx shares the work.
// It trusts the gateway to have checked the token and role already.
// ============================================================

// Load settings from the .env file
require('dotenv').config();
// Express = web framework
const express = require('express');
// Mongoose = talks to the MongoDB database
const mongoose = require('mongoose');
// Node built-ins used to write order events to the shared log volume
const fs = require('fs');
const path = require('path');
// Database helper: retry-connect, readiness state, 503 guard (see db.js)
const { connectWithRetry, isReady, requireDb, isDbDown, DB_DOWN_MESSAGE } = require('./db');
// The Order blueprint (what an order looks like)
const Order = require('./model');

// Create the app
const app = express();
// Allow the app to read JSON sent in request bodies
app.use(express.json());

// Name of THIS copy ("order-1" or "order-2") and the port it uses
const INSTANCE_ID = process.env.INSTANCE_ID || 'order-1';
const PORT = process.env.PORT || 8085;

// SHARED LOG VOLUME: every instance appends JSON lines to the same file.
// In Kubernetes LOG_DIR is a PersistentVolumeClaim shared by all pods, so the
// separate "log-viewer" pod can read what the order pods write (and the file
// survives pod restarts). Failure to write a log must never break an order.
const LOG_DIR = process.env.LOG_DIR || '';
const LOG_FILE = LOG_DIR ? path.join(LOG_DIR, 'orders.log') : '';
let logWarned = false;
function logEvent(event, data = {}) {
  const line = JSON.stringify({ ts: new Date().toISOString(), instance: INSTANCE_ID, event, ...data });
  console.log(line);
  if (!LOG_FILE) return;
  fs.appendFile(LOG_FILE, line + '\n', (err) => {
    if (err && !logWarned) { logWarned = true; console.warn(`Cannot write ${LOG_FILE}: ${err.message}`); }
  });
}

// MIDDLEWARE: runs on every request before the routes.
// Adds a header to each reply saying which copy answered (great for proving load balancing).
// Shows which load-balanced instance answered
app.use((req, res, next) => {
  res.setHeader('X-Served-By', `${INSTANCE_ID}:${PORT}`);
  // Continue to the matching route
  next();
});

// Helper for errors. Bad id or bad data -> 400. Anything else -> 500.
const fail = (res, e) => isDbDown(e)
  ? res.status(503).json({ message: DB_DOWN_MESSAGE })   // database unreachable -> 503, not a raw driver error
  : res.status(['CastError', 'ValidationError'].includes(e.name) ? 400 : 500).json({ message: e.message });

// Health check: reports which instance is alive
app.get('/health', (req, res) => res.json({ status: 'ok', service: 'order', instance: INSTANCE_ID }));

// Readiness check: Kubernetes only sends traffic when the cloud database is connected
app.get('/ready', (req, res) => isReady()
  ? res.json({ status: 'ready', service: 'order', instance: INSTANCE_ID, database: 'connected' })
  : res.status(503).json({ status: 'not-ready', service: 'order', instance: INSTANCE_ID, database: 'disconnected' }));
// Every route below needs the database: answer 503 while it is unavailable
app.use(requireDb);

// PLACE AN ORDER (customers only, enforced by the gateway)
// POST /orders  (CUSTOMER)  body: { items: [{ menuItemId, qty }] }
app.post('/orders', async (req, res) => {
  try {
    // Who is ordering? The gateway put the user id in this header after checking the token.
    const userId = req.headers['x-user-id'];
    // The list of food the customer wants
    const { items } = req.body || {};
    // Must be a non-empty list, otherwise 400
    if (!Array.isArray(items) || items.length === 0)
      return res.status(400).json({ message: 'items array required' });

    // "lines" will hold the checked order lines; "total" is the running price
    const lines = [];
    let total = 0;
    // Check each requested item one by one
    for (const it of items) {
      // Quantity as a number
      const qty = Number(it.qty);
      // Needs a menu item id and a whole-number quantity of at least 1
      if (!it.menuItemId || !Number.isInteger(qty) || qty < 1)
        return res.status(400).json({ message: 'Each item needs menuItemId and integer qty >= 1' });

      // SERVICE-TO-SERVICE CALL: ask the Menu service for this item's real details
      // (5s timeout; if the Menu service is down or slow we answer 503 instead of a generic 500)
      let r;
      try {
        r = await fetch(`${process.env.MENU_URL}/menu/${encodeURIComponent(it.menuItemId)}`, { signal: AbortSignal.timeout(5000) });
      } catch (e) {
        logEvent('MENU_SERVICE_UNAVAILABLE', { reason: e.name });
        return res.status(503).json({ message: 'Menu service unavailable, please retry shortly' });
      }
      // Menu service itself is failing (5xx) -> 503
      if (r.status >= 500) return res.status(503).json({ message: 'Menu service unavailable, please retry shortly' });
      // Menu says not found -> 400
      if (!r.ok) return res.status(400).json({ message: `Menu item ${it.menuItemId} not found` });
      // Read the item's details (name, price, available...)
      const m = await r.json();
      // Sold out / hidden -> 400
      if (!m.available) return res.status(400).json({ message: `${m.name} is not available` });

      // Save the REAL price from the menu (never trust a price sent by the client)
      lines.push({ menuItemId: it.menuItemId, name: m.name, price: m.price, qty });
      // Add price x quantity to the total
      total += m.price * qty;
    }
    // Save the order in the database and reply 201 Created
    const created = await Order.create({ userId, items: lines, total });
    logEvent('ORDER_CREATED', { orderId: String(created._id), userId, total, lines: lines.length });
    res.status(201).json(created);
  } catch (e) { fail(res, e); }
});

// MY ORDERS: a customer sees only their own orders
// GET /orders/my  (CUSTOMER)
app.get('/orders/my', async (req, res) => {
  // Find orders for this user id, newest first
  try { res.json(await Order.find({ userId: req.headers['x-user-id'] }).sort({ createdAt: -1 })); }
  catch (e) { fail(res, e); }
});

// ALL ORDERS: an admin sees everyone's orders
// GET /orders  (ADMIN)
app.get('/orders', async (req, res) => {
  // No filter = everything, newest first
  try { res.json(await Order.find().sort({ createdAt: -1 })); } catch (e) { fail(res, e); }
});

// CHANGE STATUS: admin moves an order along (PREPARING, DELIVERED...)
// PUT /orders/:id/status  (ADMIN)  body: { status }
app.put('/orders/:id/status', async (req, res) => {
  try {
    // Change ONLY the status. runValidators rejects values outside the allowed list.
    const order = await Order.findByIdAndUpdate(
      req.params.id, { status: req.body.status }, { new: true, runValidators: true }
    );
    // Found -> send the updated order. Not found -> 404.
    if (order) logEvent('ORDER_STATUS_UPDATED', { orderId: String(order._id), status: order.status });
    order ? res.json(order) : res.status(404).json({ message: 'Order not found' });
  } catch (e) { fail(res, e); }
});

// DELETE AN ORDER: admin only
// DELETE /orders/:id  (ADMIN)
app.delete('/orders/:id', async (req, res) => {
  try {
    // Find by id and remove it
    const order = await Order.findByIdAndDelete(req.params.id);
    // Removed -> "Deleted". Not found -> 404.
    if (order) logEvent('ORDER_DELETED', { orderId: String(order._id) });
    order ? res.json({ message: 'Deleted' }) : res.status(404).json({ message: 'Order not found' });
  } catch (e) { fail(res, e); }
});

// Start listening immediately; connect to the cloud database in the background with retry.
// (Liveness /health stays green; readiness /ready turns green once MongoDB is connected.)
const server = app.listen(PORT, () => { console.log(`Order service ${INSTANCE_ID} on ${PORT}`); logEvent('SERVICE_STARTED', { port: Number(PORT) }); });
// Kubernetes stops a Pod with SIGTERM. Node as PID 1 ignores it by default, which would make every
// rollout wait 30s for a forced kill. Close the server and exit promptly instead.
for (const sig of ['SIGTERM', 'SIGINT']) process.on(sig, () => { logEvent('SERVICE_STOPPING', { signal: sig }); server.close(() => process.exit(0)); setTimeout(() => process.exit(0), 5000).unref(); });
connectWithRetry('order');
