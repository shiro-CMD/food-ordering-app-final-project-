// MENU ITEM BLUEPRINT: describes what one food item looks like in MongoDB.

// Mongoose = the library that talks to MongoDB
const mongoose = require('mongoose');

// The list of fields every menu item has
const menuItemSchema = new mongoose.Schema(
  {
    // Food name (e.g. "Pizza"): required, extra spaces removed
    name: { type: String, required: true, trim: true },
    // Short description: optional, empty by default
    description: { type: String, default: '' },
    // Price: required number, cannot be negative
    price: { type: Number, required: true, min: 0 },
    // Category (e.g. Pizza, Drinks): "General" if not given
    category: { type: String, default: 'General' },
    // true = can be ordered, false = hidden / sold out
    available: { type: Boolean, default: true },
  },
  // Automatically add "createdAt" and "updatedAt" dates
  { timestamps: true }
);

// Create the "MenuItem" model, saved in the "menuitems" collection, and share it
module.exports = mongoose.model('MenuItem', menuItemSchema, 'menuitems');
