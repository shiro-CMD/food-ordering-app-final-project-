// ============================================================
// FRONTEND LOGIC. Talks ONLY to the API Gateway, through the same host
// ("/api/..."), so the browser never contacts a microservice directly.
// All text is inserted with textContent (never innerHTML) -> no XSS.
// ============================================================
'use strict';
const API = '/api';
const $ = (id) => document.getElementById(id);

// Small DOM helper: el('div', {class:'x'}, 'text', childEl)
function el(tag, attrs = {}, ...kids) {
  const n = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (k === 'class') n.className = v;
    else if (k.startsWith('on')) n.addEventListener(k.slice(2), v);
    else n.setAttribute(k, v);
  }
  for (const kid of kids) n.append(kid instanceof Node ? kid : document.createTextNode(String(kid)));
  return n;
}

// ---------- session (kept only for this browser tab) ----------
const session = {
  get token() { return sessionStorage.getItem('token'); },
  get role() { return sessionStorage.getItem('role'); },
  set(token, role) { sessionStorage.setItem('token', token); sessionStorage.setItem('role', role); },
  clear() { sessionStorage.removeItem('token'); sessionStorage.removeItem('role'); },
};
let menu = [];            // last loaded menu
const cart = new Map();   // menuItemId -> qty

function notice(msg, kind = 'error') {
  const n = $('notice'); n.textContent = msg; n.className = `notice ${kind}`;
  if (kind === 'ok') setTimeout(() => n.classList.add('hidden'), 4000);
}
const clearNotice = () => $('notice').classList.add('hidden');

// ---------- one function for every API call ----------
async function api(method, path, body) {
  const headers = {};
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  if (session.token) headers.Authorization = `Bearer ${session.token}`;
  let res;
  try { res = await fetch(API + path, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) }); }
  catch (e) { throw new Error('Cannot reach the server. Check your connection.'); }
  let data = null;
  try { data = await res.json(); } catch (e) { /* empty body */ }
  if (res.status === 401 && session.token) { logout('Your session expired. Please log in again.'); throw new Error('Session expired'); }
  if (!res.ok) throw new Error((data && data.message) || `Request failed (${res.status})`);
  return data;
}

// ---------- gateway status pill ----------
async function refreshStatus() {
  const pill = $('status');
  try {
    const res = await fetch(`${API}/status`); const d = await res.json();
    pill.textContent = d.status === 'ok' ? 'all services up' : 'degraded';
    pill.className = `pill ${d.status === 'ok' ? 'up' : 'down'}`;
    pill.title = Object.entries(d.services || {}).map(([k, v]) => `${k}: ${v}`).join(', ');
  } catch (e) { pill.textContent = 'gateway unreachable'; pill.className = 'pill down'; }
}

// ---------- auth ----------
function showAuth() { $('auth').classList.remove('hidden'); $('app').classList.add('hidden'); $('logout').classList.add('hidden'); $('who').textContent = ''; }
function logout(msg) { session.clear(); cart.clear(); showAuth(); if (msg) notice(msg, 'error'); else clearNotice(); }

$('logout').addEventListener('click', () => logout());
$('register-form').elements.role.addEventListener('change', (e) => $('adminkey-row').classList.toggle('hidden', e.target.value !== 'ADMIN'));

$('login-form').addEventListener('submit', async (e) => {
  e.preventDefault(); const f = e.target.elements;
  try {
    const d = await api('POST', '/login', { email: f.email.value, password: f.password.value });
    session.set(d.token, d.role); e.target.reset(); clearNotice(); await showApp();
  } catch (err) { notice(err.message); }
});

$('register-form').addEventListener('submit', async (e) => {
  e.preventDefault(); const f = e.target.elements;
  const body = { name: f.name.value, email: f.email.value, password: f.password.value, role: f.role.value };
  if (f.role.value === 'ADMIN') body.adminKey = f.adminKey.value;
  try { await api('POST', '/register', body); e.target.reset(); notice('Account created. You can log in now.', 'ok'); }
  catch (err) { notice(err.message); }
});

// ---------- main view ----------
async function showApp() {
  $('auth').classList.add('hidden'); $('app').classList.remove('hidden'); $('logout').classList.remove('hidden');
  const admin = session.role === 'ADMIN';
  $('who').textContent = `Signed in as ${session.role}`;
  $('admin-menu').classList.toggle('hidden', !admin);
  $('cart-card').classList.toggle('hidden', admin);
  $('orders-title').textContent = admin ? 'All orders' : 'My orders';
  await Promise.all([loadMenu(), loadOrders()]);
}

async function loadMenu() {
  try { menu = await api('GET', '/menu'); renderMenu(); } catch (e) { notice(e.message); }
}

function renderMenu() {
  const admin = session.role === 'ADMIN'; const box = $('menu-list'); box.replaceChildren();
  if (!menu.length) box.append(el('p', { class: 'muted' }, 'The menu is empty.'));
  for (const m of menu) {
    const card = el('div', { class: 'item' },
      el('strong', {}, m.name), el('span', { class: 'muted' }, `${m.category} - ${m.description || ''}`),
      el('span', {}, `$${Number(m.price).toFixed(2)}${m.available ? '' : ' (sold out)'}`));
    const row = el('div', { class: 'row' });
    if (admin) {
      row.append(el('button', { class: 'secondary', onclick: () => editItem(m) }, 'Edit'),
                 el('button', { class: 'danger', onclick: () => deleteItem(m._id) }, 'Delete'));
    } else {
      const qty = el('input', { type: 'number', min: '1', value: '1', 'aria-label': `Quantity for ${m.name}` });
      const add = el('button', { onclick: () => addToCart(m._id, Math.max(1, parseInt(qty.value, 10) || 1)) }, 'Add to cart');
      if (!m.available) add.disabled = true;
      row.append(qty, add);
    }
    card.append(row); box.append(card);
  }
}

// ---------- admin: menu CRUD ----------
function editItem(m) {
  const f = $('menu-form').elements; f.id.value = m._id; f.name.value = m.name; f.description.value = m.description || '';
  f.price.value = m.price; f.category.value = m.category; f.available.checked = !!m.available;
  $('menu-form-title').textContent = 'Edit menu item'; window.scrollTo({ top: 0, behavior: 'smooth' });
}
function resetMenuForm() { $('menu-form').reset(); $('menu-form').elements.id.value = ''; $('menu-form-title').textContent = 'Add menu item (admin)'; }
$('menu-cancel').addEventListener('click', resetMenuForm);
$('menu-form').addEventListener('submit', async (e) => {
  e.preventDefault(); const f = e.target.elements;
  const body = { name: f.name.value, description: f.description.value, price: Number(f.price.value), category: f.category.value || 'General', available: f.available.checked };
  try {
    if (f.id.value) await api('PUT', `/menu/${encodeURIComponent(f.id.value)}`, body); else await api('POST', '/menu', body);
    resetMenuForm(); notice('Menu saved.', 'ok'); await loadMenu();
  } catch (err) { notice(err.message); }
});
async function deleteItem(id) {
  if (!confirm('Delete this menu item?')) return;
  try { await api('DELETE', `/menu/${encodeURIComponent(id)}`); await loadMenu(); } catch (err) { notice(err.message); }
}

// ---------- customer: cart and orders ----------
function addToCart(id, qty) { cart.set(id, (cart.get(id) || 0) + qty); renderCart(); }
function renderCart() {
  const list = $('cart-list'); list.replaceChildren(); let total = 0;
  for (const [id, qty] of cart) {
    const m = menu.find((x) => x._id === id); if (!m) continue; total += m.price * qty;
    list.append(el('li', {}, `${m.name} x ${qty} = $${(m.price * qty).toFixed(2)} `, el('button', { class: 'secondary', onclick: () => { cart.delete(id); renderCart(); } }, 'Remove')));
  }
  $('cart-total').textContent = total.toFixed(2); $('place-order').disabled = cart.size === 0;
}
$('place-order').addEventListener('click', async () => {
  const items = [...cart].map(([menuItemId, qty]) => ({ menuItemId, qty }));
  try { await api('POST', '/orders', { items }); cart.clear(); renderCart(); notice('Order placed!', 'ok'); await loadOrders(); }
  catch (err) { notice(err.message); }
});

async function loadOrders() {
  try { renderOrders(await api('GET', session.role === 'ADMIN' ? '/orders' : '/orders/my')); } catch (e) { notice(e.message); }
}
const STATUSES = ['PLACED', 'PREPARING', 'DELIVERED', 'CANCELLED'];
function renderOrders(orders) {
  const admin = session.role === 'ADMIN'; const box = $('orders-list'); box.replaceChildren();
  if (!orders.length) box.append(el('p', { class: 'muted' }, 'No orders yet.'));
  for (const o of orders) {
    const card = el('div', { class: 'order' },
      el('strong', {}, `Order ${o._id.slice(-6)} - ${o.status} - $${Number(o.total).toFixed(2)}`),
      el('span', { class: 'muted' }, `${new Date(o.createdAt).toLocaleString()}${admin ? ` - user ${o.userId.slice(-6)}` : ''}`),
      el('span', {}, o.items.map((i) => `${i.name} x ${i.qty}`).join(', ')));
    if (admin) {
      const sel = el('select', { 'aria-label': 'Order status' }, ...STATUSES.map((s) => { const op = el('option', { value: s }, s); if (s === o.status) op.selected = true; return op; }));
      sel.addEventListener('change', async () => {
        try { await api('PUT', `/orders/${encodeURIComponent(o._id)}/status`, { status: sel.value }); await loadOrders(); } catch (err) { notice(err.message); }
      });
      card.append(el('div', { class: 'row' }, sel, el('button', { class: 'danger', onclick: async () => {
        if (!confirm('Delete this order?')) return;
        try { await api('DELETE', `/orders/${encodeURIComponent(o._id)}`); await loadOrders(); } catch (err) { notice(err.message); }
      } }, 'Delete')));
    }
    box.append(card);
  }
}

// ---------- start ----------
refreshStatus(); setInterval(refreshStatus, 15000);
if (session.token) showApp().catch(() => logout()); else showAuth();
renderCart();
