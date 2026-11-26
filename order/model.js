// ORDER BLUEPRINT: describes what one order looks like in MongoDB.

// Mongoose = the library that talks to MongoDB
const mongoose = require('mongoose');

// The list of fields every order has
const orderSchema = new mongoose.Schema(
  {
    // Who placed the order. "index: true" makes searching by user faster.
    userId: { type: String, required: true, index: true },
    // The food lines in this order (a list)
    items: [
      {
        // Which menu item was ordered
        menuItemId: { type: String, required: true },
        // Name and price are COPIED here, so later menu changes don't alter old orders
        name: String,
        price: Number,
        // How many were ordered (at least 1)
        qty: { type: Number, required: true, min: 1 },
      },
    ],
    // The final price of the whole order
    total: { type: Number, required: true },
    // Order progress. Starts as PLACED.
    status: { type: String, enum: ['PLACED', 'PREPARING', 'DELIVERED', 'CANCELLED'], default: 'PLACED' },
  },
  // Automatically add "createdAt" and "updatedAt" dates
  { timestamps: true }
);

// Create the "Order" model, saved in the "orders" collection, and share it
module.exports = mongoose.model('Order', orderSchema, 'orders');
