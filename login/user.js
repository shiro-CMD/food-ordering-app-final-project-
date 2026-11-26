// USER BLUEPRINT: describes what one user looks like in MongoDB.
// (Login and Registration both use the same "users" collection.)

// Mongoose = the library that talks to MongoDB
const mongoose = require('mongoose');

// The list of fields every user has
const userSchema = new mongoose.Schema(
  {
    // User's name: required text, extra spaces removed
    name: { type: String, required: true, trim: true },
    // Email: required, must be unique (no duplicates), saved in lowercase
    email: { type: String, required: true, unique: true, lowercase: true, trim: true },
    // The scrambled (hashed) password. The real password is never stored.
    passwordHash: { type: String, required: true },
    // Role: only ADMIN or CUSTOMER. Default is CUSTOMER.
    role: { type: String, enum: ['ADMIN', 'CUSTOMER'], default: 'CUSTOMER' },
  },
  // Automatically add "createdAt" and "updatedAt" dates
  { timestamps: true }
);

// Create the "User" model, saved in the "users" collection, and share it with other files
module.exports = mongoose.model('User', userSchema, 'users');
