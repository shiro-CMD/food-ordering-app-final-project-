// ============================================================
// GATEWAY SERVICE  (the "receptionist / security guard")
// Every customer request enters here first. The gateway:
//   1. checks the JWT token (are you logged in?)
//   2. checks your role (are you allowed to do this?)
//   3. forwards the request to the correct service
// ============================================================

// Load settings from the .env file (PORT, JWT_SECRET, service URLs...)
require('dotenv').config();
// Express = the web framework that receives HTTP requests
const express = require('express');
// jsonwebtoken = library used to check (verify) login tokens
const jwt = require('jsonwebtoken');
// http-proxy-middleware = library that forwards a request to another server
const { createProxyMiddleware } = require('http-proxy-middleware');
// Node built-ins: request ids and writing the access log to the shared volume
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

// Create the app
const app = express(); // no body parser here: bodies are streamed to the services
app.disable('x-powered-by');
// We sit behind the Kubernetes Ingress, so trust X-Forwarded-For for the client IP
app.set('trust proxy', true);

// Fail fast (clear message in `kubectl logs`) if a required setting is missing
const REQUIRED = ['JWT_SECRET', 'REGISTRATION_URL', 'LOGIN_URL', 'MENU_URL', 'ORDER_URL', 'FRONTEND_URL'];
const missing = REQUIRED.filter((k) => !process.env[k]);
if (missing.length) { console.error(`Gateway misconfigured, missing environment variables: ${missing.join(', ')}`); process.exit(1); }

// How long we wait for a backend before answering 504 (milliseconds)
const PROXY_TIMEOUT_MS = Number(process.env.PROXY_TIMEOUT_MS || 15000);

// ---------- 0. SANITISE: a client must never be able to pretend to be someone else ----------
// (the real identity headers are set again by secure() after the token is verified)
app.use((req, res, next) => { delete req.headers['x-user-id']; delete req.headers['x-user-role']; next(); });

// ---------- 1. CORS: which browser origins may call the API ----------
// CORS_ORIGINS = comma separated list (e.g. "http://aupp.com,http://api.aupp.com") or "*".
// Empty = same-origin only (the frontend is served from the same host, so no CORS headers are needed).
const allowedOrigins = (process.env.CORS_ORIGINS || '').split(',').map((o) => o.trim()).filter(Boolean);
app.use((req, res, next) => {
  const origin = req.headers.origin;
  if (origin) {
    const ok = allowedOrigins.includes('*') || allowedOrigins.includes(origin);
    if (ok) {
      res.setHeader('Access-Control-Allow-Origin', allowedOrigins.includes('*') ? '*' : origin);
      res.setHeader('Vary', 'Origin');
      res.setHeader('Access-Control-Expose-Headers', 'X-Served-By, X-Request-Id');
    }
    // Browser "preflight" check: answer it here, BEFORE the token check (preflights carry no token)
    if (req.method === 'OPTIONS') {
      if (!ok) return res.status(403).json({ message: 'Origin not allowed' });
      res.setHeader('Access-Control-Allow-Methods', 'GET,POST,PUT,DELETE,OPTIONS');
      res.setHeader('Access-Control-Allow-Headers', 'Authorization, Content-Type');
      res.setHeader('Access-Control-Max-Age', '600');
      return res.sendStatus(204);
    }
  }
  next();
});

// ---------- 2. REQUEST LOGGING: one JSON line per request (stdout + shared log volume) ----------
// The Authorization header and query string are never logged (they can contain secrets).
const LOG_FILE = process.env.LOG_DIR ? path.join(process.env.LOG_DIR, 'gateway-access.log') : '';
let logWarned = false;
const QUIET = new Set(['/health', '/ready']); // Kubernetes probes every few seconds: keep them out of the log
app.use((req, res, next) => {
  const start = process.hrtime.bigint();
  req.id = crypto.randomUUID();
  res.setHeader('X-Request-Id', req.id);
  res.on('finish', () => {
    const p = req.originalUrl.split('?')[0];
    if (QUIET.has(p)) return;
    const line = JSON.stringify({
      ts: new Date().toISOString(), id: req.id, method: req.method, path: p, status: res.statusCode,
      ms: Number((Number(process.hrtime.bigint() - start) / 1e6).toFixed(1)), ip: req.ip,
      servedBy: res.getHeader('x-served-by') || undefined,
    });
    console.log(line);
    if (LOG_FILE) fs.appendFile(LOG_FILE, line + '\n', (err) => {
      if (err && !logWarned) { logWarned = true; console.warn(`Cannot write ${LOG_FILE}: ${err.message}`); }
    });
  });
  next();
});

// Helper that builds a "forwarder" pointing at one target service
const proxy = (target, { stripApi = true } = {}) =>
  createProxyMiddleware({
    // Where to send the request (e.g. the Menu service address)
    target,
    // Rewrite the Host header so the target service accepts the request
    changeOrigin: true,
    // Remove "/api" from the start of the URL: /api/menu becomes /menu
    pathRewrite: stripApi ? { '^/api': '' } : undefined,
    // Give up on a slow backend after PROXY_TIMEOUT_MS
    proxyTimeout: PROXY_TIMEOUT_MS,
    // Pass the request id on, so one request can be followed across services
    onProxyReq: (proxyReq, req) => proxyReq.setHeader('x-request-id', req.id),
    // If the target service is down, reply with a JSON error instead of crashing:
    // 502 = cannot reach it, 504 = it did not answer in time
    onError: (err, req, res) => {
      if (res.headersSent) return res.end();
      const timedOut = err.code === 'ETIMEDOUT' || (err.code === 'ECONNRESET' && req.socket && !req.socket.destroyed);
      console.error(JSON.stringify({ ts: new Date().toISOString(), id: req.id, event: 'UPSTREAM_ERROR', code: err.code, target }));
      res.status(timedOut ? 504 : 502).json({ message: timedOut ? 'Upstream service timed out' : 'Upstream service unavailable' });
    },
  });

// PERMISSION TABLE
// Each row = [HTTP method, URL pattern, roles that are allowed]
// "[^/]+" in a pattern means "any id", e.g. /api/menu/123
// Role rules: [method, path regex, allowed roles]
const rules = [
  // Anyone logged in can view the menu (all items or a single item)
  ['GET',    /^\/api\/menu(\/[^/]+)?$/,          ['ADMIN', 'CUSTOMER']],
  // Only admins can add a menu item
  ['POST',   /^\/api\/menu$/,                    ['ADMIN']],
  // Only admins can edit a menu item
  ['PUT',    /^\/api\/menu\/[^/]+$/,             ['ADMIN']],
  // Only admins can delete a menu item
  ['DELETE', /^\/api\/menu\/[^/]+$/,             ['ADMIN']],
  // Only customers can place an order
  ['POST',   /^\/api\/orders$/,                  ['CUSTOMER']],
  // Customers can view their own orders
  ['GET',    /^\/api\/orders\/my$/,              ['CUSTOMER']],
  // Admins can view all orders
  ['GET',    /^\/api\/orders$/,                  ['ADMIN']],
  // Admins can change an order's status (PREPARING, DELIVERED...)
  ['PUT',    /^\/api\/orders\/[^/]+\/status$/,   ['ADMIN']],
  // Admins can delete an order
  ['DELETE', /^\/api\/orders\/[^/]+$/,           ['ADMIN']],
];

// SECURITY GUARD: runs before protected routes
function secure(req, res, next) {
  // The header looks like "Authorization: Bearer <token>". Split it at the space.
  const [scheme, token] = (req.headers.authorization || '').split(' ');
  // No token or wrong format -> 401 Unauthorized
  if (scheme !== 'Bearer' || !token) return res.status(401).json({ message: 'Missing or malformed token' });

  let payload;
  try {
    // Check the token's signature and expiry. If valid, "payload" holds userId and role.
    payload = jwt.verify(token, process.env.JWT_SECRET);
  } catch (e) {
    // Fake or expired token -> 401 with a clear message
    return res.status(401).json({ message: e.name === 'TokenExpiredError' ? 'Token expired' : 'Invalid token' });
  }

  // Get the URL path without the "?query=..." part
  const path = req.originalUrl.split('?')[0];
  // Find the row in the permission table matching this method + path
  const rule = rules.find(([m, re]) => m === req.method && re.test(path));
  // No matching row -> route doesn't exist -> 404
  if (!rule) return res.status(404).json({ message: 'Route not found' });
  // The user's role is not in the allowed list -> 403 Forbidden
  if (!rule[2].includes(payload.role))
    return res.status(403).json({ message: `Forbidden: ${payload.role} cannot access this route` });

  // Attach the verified user id and role as headers so the next service
  // knows who is calling. This overwrites anything a hacker may have sent.
  // overwrite any client-supplied identity headers
  req.headers['x-user-id'] = String(payload.userId);
  req.headers['x-user-role'] = payload.role;
  // All checks passed, continue to the proxy
  next();
}

// Health check (liveness): lets Kubernetes ask "is the gateway alive?"
app.get('/health', (req, res) => res.json({ status: 'ok', service: 'gateway' }));
// Readiness check: the gateway is ready once all its settings are present (checked at start-up)
app.get('/ready', (req, res) => res.json({ status: 'ready', service: 'gateway' }));

// AGGREGATED STATUS (public, no secrets): asks every backend's /ready and reports one summary.
// 200 = everything up, 503 = at least one service is down/not ready.
const upstreams = {
  registration: process.env.REGISTRATION_URL, login: process.env.LOGIN_URL,
  menu: process.env.MENU_URL, order: process.env.ORDER_URL,
};
app.get('/api/status', async (req, res) => {
  const services = {};
  await Promise.all(Object.entries(upstreams).map(async ([name, url]) => {
    try { services[name] = (await fetch(`${url}/ready`, { signal: AbortSignal.timeout(2000) })).ok ? 'up' : 'not-ready'; }
    catch (e) { services[name] = 'down'; }
  }));
  const ok = Object.values(services).every((v) => v === 'up');
  res.status(ok ? 200 : 503).json({ gateway: 'up', status: ok ? 'ok' : 'degraded', services });
});

// PUBLIC ROUTES (no token needed, otherwise nobody could sign up or log in)
// public
// Sign up -> Registration service
app.use('/api/register', proxy(process.env.REGISTRATION_URL));
// Log in -> Login service
app.use('/api/login', proxy(process.env.LOGIN_URL));
// Check a token -> Login service
app.use('/api/validate', proxy(process.env.LOGIN_URL));

// PROTECTED ROUTES (token + role required)
// protected
// Run the security guard on every /api/menu and /api/orders request first
app.use(['/api/menu', '/api/orders'], secure);
// Menu requests -> Menu service
app.use('/api/menu', proxy(process.env.MENU_URL));
// Order requests -> the "order" Kubernetes Service, which shares them between the 2 Order Pods
app.use('/api/orders', proxy(process.env.ORDER_URL));

// WEB UI: the gateway is the ONLY entry point, so even the static web page is fetched through it.
// Every GET/HEAD that is not an /api call is forwarded to the internal "frontend" Service.
// (Anything else - POST /, unknown /api/... - falls through to the JSON 404 below.)
const ui = proxy(process.env.FRONTEND_URL, { stripApi: false });
app.use((req, res, next) => (['GET', 'HEAD'].includes(req.method) && !req.path.startsWith('/api') ? ui(req, res, next) : next()));

// Anything else that did not match above -> 404
app.use((req, res) => res.status(404).json({ message: 'Route not found' }));

// Last-resort error handler: always answer JSON, never an HTML stack trace
app.use((err, req, res, next) => {
  console.error(JSON.stringify({ ts: new Date().toISOString(), id: req.id, event: 'GATEWAY_ERROR', message: err.message }));
  if (res.headersSent) return next(err);
  res.status(err.status || 500).json({ message: 'Internal gateway error' });
});

// Use the port from settings, or 8080 if none is set
const PORT = process.env.PORT || 8080;
// Start listening for requests
const server = app.listen(PORT, () => console.log(`Gateway on ${PORT}`));
// Kubernetes stops a Pod with SIGTERM. Node as PID 1 ignores it by default, which would make every
// rollout wait 30s for a forced kill. Close the server and exit promptly instead.
for (const sig of ['SIGTERM', 'SIGINT']) process.on(sig, () => { server.close(() => process.exit(0)); setTimeout(() => process.exit(0), 5000).unref(); });

