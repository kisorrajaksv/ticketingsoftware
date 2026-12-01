import express from 'express';
import cors from 'cors';
import dotenv from 'dotenv';
import bcrypt from 'bcryptjs';
import jwt from 'jsonwebtoken';
import pool from './db.js';
import {
  sendWelcomeEmail,
  sendProjectAssignmentEmail,
  sendPasswordResetEmail,
  sendVerificationCodeEmail,
  generateTemporaryPassword,
  checkEmailStatus,
  dispatchEmail
} from './services/emailService.js';
import { initDatabase } from './init-db.js';
import path from 'path';
import fs from 'fs';
import crypto from 'crypto';
import { fileURLToPath } from 'url';
import { registerWorkflowRoutes, getUserFromReq, invalidateUserAuthCache, sendInAppNotification, saveBase64Media } from './services/leadDevWorkflow.js';
import { countWrittenTestCasesByProject, syncProjectTestCasesCount } from './services/sheetMetrics.js';
import { createServer } from 'http';
import { Server } from 'socket.io';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const documentsUploadsDir = path.join(__dirname, 'uploads', 'documents');
if (!fs.existsSync(documentsUploadsDir)) {
  fs.mkdirSync(documentsUploadsDir, { recursive: true });
}

dotenv.config({ path: path.join(__dirname, '.env') });

const app = express();
const httpServer = createServer(app);
const io = new Server(httpServer, {
  cors: {
    origin: '*',
    methods: ['GET', 'POST', 'PUT', 'DELETE'],
    credentials: true
  },
  transports: ['polling', 'websocket'],
  allowEIO3: true
});
const PORT = process.env.PORT || 5000;
const JWT_SECRET = process.env.JWT_SECRET || 'supersecretkey_change_in_production';

// Protected inbuilt system emails that cannot be edited or deleted
const PROTECTED_SYSTEM_EMAILS = ['admin@gmail.com'];
const DEFAULT_USER_PASSWORD = 'Welcome@123';

// Middleware
app.use(cors());
app.use(express.json({ limit: '150mb' }));
app.use(express.urlencoded({ limit: '150mb', extended: true }));
app.use('/uploads', express.static(path.join(__dirname, 'uploads')));

// Global Real-Time Sync Broadcaster for any successful mutating API request
app.use('/api', (req, res, next) => {
  if (!['POST', 'PUT', 'PATCH', 'DELETE'].includes(req.method)) {
    return next();
  }
  const reqPath = req.path || '';
  if (reqPath === '/login' || reqPath.startsWith('/forgot-password')) {
    return next();
  }

  res.on('finish', () => {
    if (res.statusCode < 200 || res.statusCode >= 400) return;

    const modules = new Set(['dashboard']);
    if (
      reqPath.includes('/projects') ||
      reqPath.includes('/sheets') ||
      reqPath.includes('/lead') ||
      reqPath.includes('/developers') ||
      reqPath.includes('/documents') ||
      reqPath.includes('/links') ||
      reqPath.includes('/testing-request')
    ) {
      modules.add('projects');
      modules.add('sheets');
      modules.add('reports');
      modules.add('tickets');
    }
    if (reqPath.includes('/tickets')) {
      modules.add('tickets');
      modules.add('projects');
      modules.add('reports');
    }
    if (reqPath.includes('/users')) {
      modules.add('users');
      modules.add('reports');
    }
    if (reqPath.includes('/approvals')) {
      modules.add('approvals');
      modules.add('projects');
    }
    if (reqPath.includes('/deployments')) {
      modules.add('deployments');
      modules.add('projects');
    }
    if (reqPath.includes('/roles')) {
      modules.add('roles');
      modules.add('users');
    }
    if (reqPath.includes('/notifications')) {
      modules.add('notifications');
    }

    io.emit('workspace_sync', {
      modules: Array.from(modules),
      path: reqPath,
      method: req.method,
      timestamp: Date.now()
    });
  });

  next();
});

// Root health probe route for hosting platforms (Render / load balancers)
app.get('/', (req, res) => {
  res.json({ status: 'ok', service: 'QA Software Ticketing API' });
});

// Basic test & health check routes
app.get(['/api/test', '/api/health'], async (req, res) => {
  try {
    const result = await pool.query('SELECT NOW()');
    res.json({ status: 'ok', message: 'Backend is running!', db_time: result.rows[0].now });
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: 'Database connection failed' });
  }
});

// Login endpoint
app.post('/api/login', async (req, res) => {
  const { email, password } = req.body || {};

  if (!email || !password) {
    return res.status(400).json({ error: 'Email and password are required.' });
  }

  const normalizedEmail = String(email).trim().toLowerCase();

  try {
    // 1. Check if the user exists in the database (case-insensitive)
    const userQuery = await pool.query('SELECT * FROM users WHERE LOWER(email) = $1', [normalizedEmail]);
    if (userQuery.rows.length === 0) {
      return res.status(401).json({ error: 'You are not a registered user.' });
    }

    const user = userQuery.rows[0];

    if (String(user.status || 'Active').toLowerCase() === 'inactive') {
      return res.status(403).json({ error: 'Your account is currently inactive. Please contact your administrator.' });
    }

    // 2. Compare the entered password with the encrypted password in DB
    const isPasswordValid = await bcrypt.compare(password, user.password);
    
    if (!isPasswordValid) {
      return res.status(401).json({ error: 'Incorrect password. Please try again.' });
    }

    // 3. Generate the JWT Token (valid for 7 days)
    const token = jwt.sign(
      { userId: user.id, email: user.email }, // Data packed inside the token
      JWT_SECRET,                 // The secret key to sign it
      { expiresIn: '7d' }                     // Token expires in 7 days
    );

    // 4. Send the token and user details back to React
    res.json({ 
      message: 'Login successful', 
      token: token,
      user: { 
        id: user.id, 
        email: user.email,
        full_name: user.full_name,
        role: user.role,
        emp_id: user.emp_id,
        department: user.department,
        phone: user.phone || '',
        avatar: user.avatar || null,
        bio: user.bio || '',
        theme: user.theme === 'dark' ? 'dark' : 'light'
      }
    });

  } catch (error) {
    console.error('Login error:', error);
    res.status(500).json({ error: error.message || 'Internal server error' });
  }
});

// In-memory verification code store for password reset: email -> { code, expiresAt, userId }
const resetCodeStore = new Map();

// 1. Send Verification Code Endpoint
app.post(['/api/forgot-password/send-code', '/api/auth/forgot-password/send-code'], async (req, res) => {
  const { email } = req.body || {};

  if (!email || typeof email !== 'string') {
    return res.status(400).json({ error: 'Please enter your registered email address.' });
  }

  const cleanEmail = email.trim().toLowerCase();
  const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
  if (!emailRegex.test(cleanEmail)) {
    return res.status(400).json({ error: 'Please enter a valid email format.' });
  }

  try {
    const userQuery = await pool.query(
      'SELECT id, email, full_name FROM users WHERE LOWER(email) = $1',
      [cleanEmail]
    );

    if (userQuery.rows.length === 0) {
      return res.status(404).json({ error: 'No account was found with this registered email address.' });
    }

    const user = userQuery.rows[0];
    const code = Math.floor(100000 + Math.random() * 900000).toString();
    const expiresAt = Date.now() + 15 * 60 * 1000; // 15 mins

    // Store in memory
    resetCodeStore.set(cleanEmail, { code, expiresAt, userId: user.id });

    // Persist in DB (safe check)
    try {
      await pool.query(`
        CREATE TABLE IF NOT EXISTS password_reset_codes (
          id SERIAL PRIMARY KEY,
          email VARCHAR(255) NOT NULL,
          code VARCHAR(10) NOT NULL,
          expires_at TIMESTAMP NOT NULL,
          created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        );
      `);
      await pool.query(
        `INSERT INTO password_reset_codes (email, code, expires_at)
         VALUES ($1, $2, NOW() + INTERVAL '15 minutes')`,
        [cleanEmail, code]
      );
    } catch (dbErr) {
      console.warn('DB reset code table check:', dbErr.message);
    }

    // Send verification email
    const emailResult = await sendVerificationCodeEmail({
      to: user.email,
      fullName: user.full_name,
      code
    });

    return res.json({
      success: true,
      message: `Verification code sent to ${user.email}. Please check your inbox.`,
      email: user.email
    });
  } catch (error) {
    console.error('Send verification code error:', error);
    res.status(500).json({ error: 'Failed to send verification code. Please try again later.' });
  }
});

function validateStrongPassword(password, label = 'New password') {
  if (!password || typeof password !== 'string') {
    return `${label} is required.`;
  }
  if (password.length < 8) {
    return `${label} must be at least 8 characters long.`;
  }
  if (password.length > 128) {
    return `${label} must be 128 characters or fewer.`;
  }
  if (!/[A-Z]/.test(password)) {
    return `${label} must include at least one uppercase letter (A-Z).`;
  }
  if (!/[a-z]/.test(password)) {
    return `${label} must include at least one lowercase letter (a-z).`;
  }
  if (!/[0-9]/.test(password)) {
    return `${label} must include at least one number (0-9).`;
  }
  if (!/[^A-Za-z0-9]/.test(password)) {
    return `${label} must include at least one special character (e.g. !@#$%^&*).`;
  }
  return '';
}

// 1b. Verify OTP Code Only (before Set New Password step)
app.post(['/api/forgot-password/verify-code', '/api/auth/forgot-password/verify-code'], async (req, res) => {
  const { email, code } = req.body || {};
  if (!email || typeof email !== 'string') {
    return res.status(400).json({ error: 'Please enter your registered email address.' });
  }
  const cleanEmail = email.trim().toLowerCase();
  const cleanCode = String(code || '').trim();
  if (!cleanCode || cleanCode.length !== 6) {
    return res.status(400).json({ error: 'Please enter the 6-digit verification code.' });
  }

  let isCodeValid = false;
  const inMemoryRecord = resetCodeStore.get(cleanEmail);
  if (inMemoryRecord && inMemoryRecord.code === cleanCode && inMemoryRecord.expiresAt > Date.now()) {
    isCodeValid = true;
  } else {
    try {
      const dbCheck = await pool.query(
        `SELECT id FROM password_reset_codes
         WHERE LOWER(email) = $1 AND code = $2 AND expires_at > NOW()
         ORDER BY created_at DESC LIMIT 1`,
        [cleanEmail, cleanCode]
      );
      if (dbCheck.rows.length > 0) {
        isCodeValid = true;
      }
    } catch (e) {}
  }

  if (!isCodeValid) {
    return res.status(400).json({ error: 'Invalid or expired verification code. Please request a new code.' });
  }

  return res.json({ verified: true, message: 'OTP verified successfully.' });
});

// 2. Verify Code & Change Password Endpoint
app.post(['/api/forgot-password/verify', '/api/auth/forgot-password/verify'], async (req, res) => {
  const { email, code, new_password, confirm_password } = req.body || {};

  if (!email || typeof email !== 'string') {
    return res.status(400).json({ error: 'Please enter your registered email address.' });
  }

  const cleanEmail = email.trim().toLowerCase();
  const cleanCode = (code || '').trim();

  if (!cleanCode) {
    return res.status(400).json({ error: 'Please enter the 6-digit verification code.' });
  }

  const pwdErr = validateStrongPassword(new_password, 'New password');
  if (pwdErr) {
    return res.status(400).json({ error: pwdErr });
  }

  if (confirm_password !== undefined && new_password !== String(confirm_password)) {
    return res.status(400).json({ error: 'New password and confirm password do not match.' });
  }

  // Check code in memory or DB
  let isCodeValid = false;
  const inMemoryRecord = resetCodeStore.get(cleanEmail);
  if (inMemoryRecord && inMemoryRecord.code === cleanCode && inMemoryRecord.expiresAt > Date.now()) {
    isCodeValid = true;
  } else {
    try {
      const dbCheck = await pool.query(
        `SELECT id FROM password_reset_codes
         WHERE LOWER(email) = $1 AND code = $2 AND expires_at > NOW()
         ORDER BY created_at DESC LIMIT 1`,
        [cleanEmail, cleanCode]
      );
      if (dbCheck.rows.length > 0) {
        isCodeValid = true;
      }
    } catch (e) {}
  }

  if (!isCodeValid) {
    return res.status(400).json({ error: 'Invalid or expired verification code. Please request a new code.' });
  }

  try {
    const userQuery = await pool.query(
      'SELECT id, email FROM users WHERE LOWER(email) = $1',
      [cleanEmail]
    );

    if (userQuery.rows.length === 0) {
      return res.status(404).json({ error: 'User account not found.' });
    }

    const salt = await bcrypt.genSalt(10);
    const hashedPassword = await bcrypt.hash(new_password, salt);

    await pool.query('UPDATE users SET password = $1 WHERE id = $2', [hashedPassword, userQuery.rows[0].id]);

    // Cleanup code
    resetCodeStore.delete(cleanEmail);
    try {
      await pool.query('DELETE FROM password_reset_codes WHERE LOWER(email) = $1', [cleanEmail]);
    } catch (e) {}

    return res.json({
      success: true,
      message: 'Password has been changed successfully! You can now sign in with your new password.',
      email: cleanEmail
    });
  } catch (error) {
    console.error('Verify and change password error:', error);
    res.status(500).json({ error: 'Failed to update password. Please try again later.' });
  }
});

// Authenticated User Profile Endpoint
app.get('/api/auth/me', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    const decoded = jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
    const userQuery = await pool.query(
      `SELECT id, email, full_name, emp_id, department, role, phone, status, avatar, bio, COALESCE(theme, 'light') as theme, created_at
       FROM users
       WHERE id = $1`,
      [decoded.userId]
    );

    if (userQuery.rows.length === 0) {
      return res.status(401).json({ error: 'Account session is no longer valid. Please sign in again.' });
    }

    res.json({ user: userQuery.rows[0] });
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }
});

const handleUpdateMyProfile = async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  let decoded;
  try {
    decoded = jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  try {
    const existingRes = await pool.query(
      `SELECT id, email, full_name, emp_id, department, role, phone, status, avatar, bio, COALESCE(theme, 'light') as theme
       FROM users WHERE id = $1`,
      [decoded.userId]
    );
    if (existingRes.rows.length === 0) {
      return res.status(404).json({ error: 'User not found' });
    }
    const existing = existingRes.rows[0];

    const { full_name, phone, bio, avatar, theme } = req.body || {};

    let nextFullName = existing.full_name;
    if (full_name !== undefined) {
      const trimmedName = String(full_name).trim();
      if (!trimmedName) {
        return res.status(400).json({ error: 'Full name cannot be empty.' });
      }
      if (trimmedName.length > 150) {
        return res.status(400).json({ error: 'Full name must be 150 characters or fewer.' });
      }
      nextFullName = trimmedName;
    }

    let nextPhone = existing.phone || '';
    if (phone !== undefined) {
      const trimmedPhone = String(phone || '').trim();
      if (trimmedPhone.length > 30) {
        return res.status(400).json({ error: 'Phone number must be 30 characters or fewer.' });
      }
      nextPhone = trimmedPhone;
    }

    let nextBio = existing.bio || '';
    if (bio !== undefined) {
      const bioStr = String(bio || '').trim();
      if (bioStr.length > 1000) {
        return res.status(400).json({ error: 'Bio must be 1000 characters or fewer.' });
      }
      nextBio = bioStr;
    }

    let nextAvatar = existing.avatar;
    if (avatar !== undefined) {
      if (avatar === null || avatar === '') {
        nextAvatar = null;
      } else {
        const avatarStr = String(avatar);
        if (avatarStr.length > 2 * 1024 * 1024) {
          return res.status(400).json({ error: 'Profile image is too large (max 1.5 MB).' });
        }
        nextAvatar = avatarStr;
      }
    }

    let nextTheme = existing.theme === 'dark' ? 'dark' : 'light';
    if (theme !== undefined) {
      if (theme !== 'light' && theme !== 'dark') {
        return res.status(400).json({ error: 'Theme must be "light" or "dark".' });
      }
      nextTheme = theme;
    }

    const updated = await pool.query(
      `UPDATE users
       SET full_name = $1,
           phone = $2,
           bio = $3,
           avatar = $4,
           theme = $5
       WHERE id = $6
       RETURNING id, email, full_name, emp_id, department, role, phone, status, avatar, bio, COALESCE(theme, 'light') as theme, created_at`,
      [nextFullName, nextPhone, nextBio, nextAvatar, nextTheme, decoded.userId]
    );

    invalidateUserAuthCache(decoded.userId);

    res.json({
      message: 'Profile updated successfully.',
      user: updated.rows[0]
    });
  } catch (error) {
    console.error('Error updating profile:', error);
    res.status(500).json({ error: 'Failed to update profile.' });
  }
};

app.put('/api/auth/profile', handleUpdateMyProfile);
app.put('/api/auth/me', handleUpdateMyProfile);

app.put('/api/auth/theme', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    const decoded = jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
    const { theme } = req.body || {};
    if (theme !== 'light' && theme !== 'dark') {
      return res.status(400).json({ error: 'Theme must be "light" or "dark".' });
    }

    await pool.query('UPDATE users SET theme = $1 WHERE id = $2', [theme, decoded.userId]);
    res.json({ message: 'Theme updated.', theme });
  } catch (error) {
    if (error instanceof jwt.JsonWebTokenError) {
      return res.status(401).json({ error: 'Invalid or expired token' });
    }
    console.error('Error updating user theme:', error);
    res.status(500).json({ error: 'Failed to update theme.' });
  }
});

// Change Password for Logged-In User
app.put('/api/auth/change-password', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  let decoded;
  try {
    decoded = jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  try {
    const { current_password, new_password, confirm_password } = req.body || {};

    if (!current_password || typeof current_password !== 'string') {
      return res.status(400).json({ error: 'Current password is required.' });
    }
    const pwdErr = validateStrongPassword(new_password, 'New password');
    if (pwdErr) {
      return res.status(400).json({ error: pwdErr });
    }
    if (confirm_password !== undefined && new_password !== String(confirm_password)) {
      return res.status(400).json({ error: 'New password and confirm password do not match.' });
    }

    const userRes = await pool.query('SELECT id, password FROM users WHERE id = $1', [decoded.userId]);
    if (userRes.rows.length === 0) {
      return res.status(404).json({ error: 'User not found.' });
    }

    const isMatch = await bcrypt.compare(current_password, userRes.rows[0].password);
    if (!isMatch) {
      return res.status(400).json({ error: 'Current password is incorrect.' });
    }

    if (current_password === new_password) {
      return res.status(400).json({ error: 'New password must be different from your current password.' });
    }

    const salt = await bcrypt.genSalt(10);
    const hashedPassword = await bcrypt.hash(new_password, salt);

    await pool.query('UPDATE users SET password = $1 WHERE id = $2', [hashedPassword, decoded.userId]);

    res.json({ message: 'Password updated successfully.' });
  } catch (error) {
    console.error('Error changing password:', error);
    res.status(500).json({ error: 'Failed to update password.' });
  }
});

// Admin Dashboard Stats Endpoint
app.get('/api/admin/dashboard-stats', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    if (error instanceof jwt.JsonWebTokenError) {
      return res.status(401).json({ error: 'Invalid or expired token' });
    }
    console.error('Error verifying dashboard token:', error);
    return res.status(500).json({ error: 'Authentication service unavailable' });
  }

  try {
    // Fetch all workspace counts in a single database round-trip
    const statsRes = await pool.query(`
      SELECT
        (SELECT COUNT(*) FROM users)::int AS total_users,
        (SELECT COUNT(*) FROM projects)::int AS total_projects,
        (SELECT COUNT(*) FROM tickets)::int AS total_tickets,
        (SELECT COUNT(*) FROM approvals WHERE status = 'Pending')::int AS pending_approvals
    `);
    const row = statsRes.rows[0] || {};

    res.json({
      totalProjects: row.total_projects || 0,
      totalTickets: row.total_tickets || 0,
      totalUsers: row.total_users || 0,
      pendingApprovals: row.pending_approvals || 0
    });
  } catch (error) {
    console.error('Error fetching stats:', error);
    res.status(500).json({ error: 'Failed to fetch dashboard stats' });
  }
});

// Admin Users: Get all users
app.get('/api/admin/users', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  try {
    const result = await pool.query(
      `SELECT id, emp_id, full_name, email, department, role, phone, status, avatar, bio, created_at 
       FROM users 
       ORDER BY emp_id ASC NULLS LAST, id ASC`
    );
    res.json(result.rows);
  } catch (error) {
    console.error('Error fetching users:', error);
    res.status(500).json({ error: 'Failed to fetch users from database' });
  }
});

// Admin Users: Create a new user
app.post('/api/admin/users', async (req, res) => {
  const requester = await getUserFromReq(req);
  if (!requester) {
    return res.status(401).json({ error: 'Invalid or expired authentication token.' });
  }

  const requesterRoleLower = String(requester.role || '').trim().toLowerCase();
  const allowedCreators = ['admin', 'super admin', 'administrator', 'manager', 'qa lead'];
  if (!allowedCreators.includes(requesterRoleLower)) {
    return res.status(403).json({ error: 'Access denied. You do not have permission to create users.' });
  }

  const { emp_id, full_name, email, password, department, role, phone, status, avatar } = req.body || {};

  if (!email || !full_name) {
    return res.status(400).json({ error: 'Full name and email are required fields.' });
  }

  const normalizedEmail = String(email).toLowerCase().trim();
  const cleanFullName = String(full_name).trim();
  const cleanRole = (role && String(role).trim()) || 'QA Member';
  const cleanDept = (department && String(department).trim()) || 'Quality Assurance';
  const cleanPhone = phone && String(phone).trim() ? String(phone).trim() : null;
  const cleanStatus = status === 'Inactive' ? 'Inactive' : 'Active';

  // Block creating users with protected emails
  if (PROTECTED_SYSTEM_EMAILS.includes(normalizedEmail)) {
    return res.status(400).json({ error: 'This email is reserved for an inbuilt system account.' });
  }

  const isRequesterAdmin = ['admin', 'super admin', 'administrator'].includes(requesterRoleLower);
  if (!isRequesterAdmin && ['manager', 'admin', 'super admin', 'administrator'].includes(cleanRole.toLowerCase())) {
    return res.status(403).json({
      error: 'Only a System Administrator can create Manager or Admin accounts.'
    });
  }

  if (requesterRoleLower === 'qa lead' && cleanRole.toLowerCase() === 'qa lead') {
    return res.status(403).json({
      error: 'A QA Lead cannot create another QA Lead account.'
    });
  }

  try {
    // Single query checks existing email + fetches existing EMP-XXX IDs simultaneously
    const requestedEmpId = emp_id && String(emp_id).trim() ? String(emp_id).trim() : null;
    const lookupRes = await pool.query(
      `SELECT id, LOWER(email) AS email_lower, emp_id FROM users WHERE LOWER(email) = $1 OR emp_id ~ '^EMP-[0-9]+$' OR ($2::text IS NOT NULL AND emp_id = $2)`,
      [normalizedEmail, requestedEmpId]
    );

    if (lookupRes.rows.some((r) => r.email_lower === normalizedEmail)) {
      return res.status(400).json({ error: 'A user with this email address already exists.' });
    }

    let maxEmpNum = 0;
    let exactEmpCollision = false;
    for (const row of lookupRes.rows) {
      if (requestedEmpId && row.emp_id === requestedEmpId) {
        exactEmpCollision = true;
      }
      if (row.emp_id && /^EMP-[0-9]+$/i.test(row.emp_id)) {
        const num = parseInt(String(row.emp_id).replace(/^EMP-/i, ''), 10);
        if (!Number.isNaN(num) && num > maxEmpNum) {
          maxEmpNum = num;
        }
      }
    }

    let resolvedEmpId = requestedEmpId;
    if (!resolvedEmpId || (exactEmpCollision && /^EMP-\d+$/i.test(resolvedEmpId))) {
      resolvedEmpId = `EMP-${String(maxEmpNum + 1).padStart(3, '0')}`;
    } else if (exactEmpCollision) {
      return res.status(400).json({ error: 'A user with this Employee ID already exists.' });
    }

    if (password !== undefined && password !== null && String(password).length > 0) {
      const pwdErr = validateStrongPassword(String(password), 'Password');
      if (pwdErr) {
        return res.status(400).json({ error: pwdErr });
      }
    }
    const generatedPlainPassword = password || generateTemporaryPassword();
    const salt = await bcrypt.genSalt(10);
    const hashedPassword = await bcrypt.hash(generatedPlainPassword, salt);

    const result = await pool.query(
      `INSERT INTO users (emp_id, full_name, email, password, department, role, phone, status, avatar)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
       RETURNING id, emp_id, full_name, email, department, role, phone, status, avatar, created_at`,
      [
        resolvedEmpId,
        cleanFullName,
        normalizedEmail,
        hashedPassword,
        cleanDept,
        cleanRole,
        cleanPhone,
        cleanStatus,
        avatar || null
      ]
    );

    const newUser = result.rows[0];

    // Trigger welcome email with bounded timeout so request completes fast even if SMTP is slow
    let emailStatus = { success: false, simulated: false };
    try {
      emailStatus = await sendWelcomeEmail({
        to: newUser.email,
        fullName: newUser.full_name,
        empId: newUser.emp_id,
        role: newUser.role,
        department: newUser.department,
        password: generatedPlainPassword
      });
    } catch (emailErr) {
      console.error('Welcome email dispatch error:', emailErr);
      emailStatus = { success: false, error: emailErr.message };
    }

    res.status(201).json({
      message: emailStatus.success
        ? (emailStatus.simulated ? 'User created. Credentials logged to server console (live SMTP not configured).' : 'User created and credentials email successfully delivered!')
        : 'User created, but email delivery failed: ' + (emailStatus.error || 'Unknown error'),
      user: newUser,
      email_status: emailStatus,
      temporary_password: generatedPlainPassword
    });
  } catch (error) {
    console.error('Error creating user:', error);
    if (error.code === '23505') {
      return res.status(400).json({ error: 'A user with this email or Employee ID already exists.' });
    }
    res.status(500).json({ error: 'Failed to create user in database.' });
  }
});

// Admin Users: Resend Invitation & Credentials Email
app.post('/api/admin/users/:id/resend-invite', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  const { id } = req.params;
  try {
    const userRes = await pool.query('SELECT * FROM users WHERE id = $1', [id]);
    if (userRes.rows.length === 0) {
      return res.status(404).json({ error: 'User not found' });
    }

    const targetUser = userRes.rows[0];
    const temporaryPassword = generateTemporaryPassword();
    const salt = await bcrypt.genSalt(10);
    const hashedPassword = await bcrypt.hash(temporaryPassword, salt);

    await pool.query('UPDATE users SET password = $1 WHERE id = $2', [hashedPassword, id]);

    const emailStatus = await sendWelcomeEmail({
      to: targetUser.email,
      fullName: targetUser.full_name,
      empId: targetUser.emp_id,
      role: targetUser.role,
      department: targetUser.department,
      password: temporaryPassword
    });

    if (emailStatus.success) {
      return res.json({
        message: emailStatus.simulated
          ? 'Credentials generated and logged to console (SMTP unconfigured).'
          : 'Credentials email successfully resent to ' + targetUser.email,
        email_status: emailStatus,
        temporary_password: temporaryPassword
      });
    } else {
      return res.status(200).json({
        message: 'Password reset in database, but email delivery failed: ' + (emailStatus.error || 'SMTP delivery error'),
        email_status: emailStatus,
        temporary_password: temporaryPassword
      });
    }
  } catch (err) {
    console.error('Error resending invite:', err);
    res.status(500).json({ error: 'Failed to resend credentials: ' + err.message });
  }
});

// Admin: Check Email System Configuration & Health
app.get('/api/admin/email-status', async (req, res) => {
  try {
    const status = await checkEmailStatus();
    res.json(status);
  } catch (err) {
    res.status(500).json({ error: 'Failed to check email status: ' + err.message });
  }
});

// Admin: Dispatch Test Email to verify live SMTP delivery
app.post('/api/admin/test-email', async (req, res) => {
  const { to } = req.body || {};
  if (!to || !to.includes('@')) {
    return res.status(400).json({ error: 'Please enter a valid recipient email address.' });
  }

  try {
    const emailResult = await dispatchEmail({
      to: to.trim(),
      fullName: 'Test Recipient',
      subject: '✅ QA Software Workspace - Email Configuration Test',
      text: `Hello!\n\nThis is a test email sent from QA Software Workspace to verify that your email dispatch system is operational.\n\nTimestamp: ${new Date().toISOString()}`,
      html: `
        <div style="font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif; padding: 24px; color: #1e293b; max-width: 500px; margin: 0 auto; border: 1px solid #e2e8f0; border-radius: 12px; background: #ffffff;">
          <h2 style="color: #2563eb; margin: 0 0 12px;">✅ QA Software Workspace</h2>
          <p style="font-size: 15px; color: #334155;">This is a test email confirming that your email service is successfully configured and delivering live messages.</p>
          <div style="background: #f1f5f9; padding: 12px 16px; border-radius: 8px; font-size: 13px; color: #475569; margin: 16px 0;">
            <strong>Recipient:</strong> ${to}<br />
            <strong>Timestamp:</strong> ${new Date().toLocaleString()}
          </div>
          <p style="font-size: 12px; color: #94a3b8; margin: 0;">QA Software Workspace Automation</p>
        </div>
      `
    });

    res.json({
      success: emailResult.success,
      email_status: emailResult,
      previewUrl: emailResult.previewUrl || null,
      message: emailResult.success
        ? `Test email delivered successfully to ${to} (Provider: ${emailResult.provider || 'SMTP'})!`
        : `Email delivery failed: ${emailResult.error || 'Check server logs'}`
    });
  } catch (err) {
    console.error('Test email dispatch error:', err);
    res.status(500).json({ error: 'Failed to send test email: ' + err.message });
  }
});

// Admin Users: Update user (Protected accounts cannot be edited)
app.put('/api/admin/users/:id', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  const { id } = req.params;
  const { emp_id, full_name, email, department, role, phone, status, avatar } = req.body;

  try {
    const userCheck = await pool.query('SELECT * FROM users WHERE id = $1', [id]);
    if (userCheck.rows.length === 0) {
      return res.status(404).json({ error: 'User not found' });
    }

    const existingUser = userCheck.rows[0];
    const requester = await getUserFromReq(req);
    const requesterRoleLower = String(requester?.role || '').trim().toLowerCase();
    const isSelf = Boolean(requester && Number(requester.id) === Number(existingUser.id));

    // Non-Admin users (including QA Lead, Manager, Project Lead, Developer) cannot modify Manager or Admin accounts
    if (requester?.role !== 'Admin' && requester?.role !== 'Super Admin') {
      if (existingUser.role === 'Manager' || existingUser.role === 'Admin' || existingUser.role === 'Super Admin') {
        return res.status(403).json({
          error: 'Only a System Administrator can modify accounts with the Manager or Admin role.'
        });
      }
      if (role === 'Manager' || role === 'Admin' || role === 'Super Admin') {
        return res.status(403).json({
          error: 'Only a System Administrator can grant Manager or Admin access.'
        });
      }
    }

    // QA Lead cannot modify other QA Lead accounts, promote users to QA Lead, or change their own role
    if (requesterRoleLower === 'qa lead') {
      if (!isSelf && String(existingUser.role || '').trim().toLowerCase() === 'qa lead') {
        return res.status(403).json({
          error: 'A QA Lead cannot modify another QA Lead account.'
        });
      }
      if (!isSelf && role && String(role).trim().toLowerCase() === 'qa lead') {
        return res.status(403).json({
          error: 'A QA Lead cannot assign the QA Lead role to another user.'
        });
      }
      if (isSelf && role && String(role).trim().toLowerCase() !== 'qa lead') {
        return res.status(403).json({
          error: 'You cannot change your own QA Lead role.'
        });
      }
    }

    // Root admin email cannot be changed by anyone
    if (existingUser.email.toLowerCase() === 'admin@gmail.com' && email && email.toLowerCase().trim() !== 'admin@gmail.com') {
      return res.status(403).json({
        error: 'The primary System Administrator email cannot be modified.'
      });
    }

    // Inbuilt protected accounts (admin@gmail.com) cannot have their email changed by non-admins
    if (PROTECTED_SYSTEM_EMAILS.includes(existingUser.email.toLowerCase()) && requester?.role !== 'Admin' && requester?.role !== 'Super Admin') {
      return res.status(403).json({
        error: `Inbuilt system user (${existingUser.email}) is protected and cannot be edited.`
      });
    }

    // Ensure they don't change another account's email to a protected email
    if (email && email.toLowerCase().trim() !== existingUser.email.toLowerCase()) {
      if (PROTECTED_SYSTEM_EMAILS.includes(email.toLowerCase().trim())) {
        return res.status(400).json({ error: 'Cannot assign a reserved inbuilt system email address.' });
      }
      const conflict = await pool.query('SELECT id FROM users WHERE LOWER(email) = LOWER($1) AND id != $2', [email.trim(), id]);
      if (conflict.rows.length > 0) {
        return res.status(400).json({ error: 'A user with this email address already exists.' });
      }
    }

    const updated = await pool.query(
      `UPDATE users
       SET emp_id = COALESCE($1, emp_id),
           full_name = COALESCE($2, full_name),
           email = COALESCE($3, email),
           department = COALESCE($4, department),
           role = COALESCE($5, role),
           phone = COALESCE($6, phone),
           status = COALESCE($7, status),
           avatar = COALESCE($8, avatar)
       WHERE id = $9
       RETURNING id, emp_id, full_name, email, department, role, phone, status, avatar, created_at`,
      [
        emp_id !== undefined ? emp_id : existingUser.emp_id,
        full_name ? full_name.trim() : existingUser.full_name,
        email ? email.toLowerCase().trim() : existingUser.email,
        department || existingUser.department,
        role || existingUser.role,
        phone !== undefined ? phone : existingUser.phone,
        status || existingUser.status,
        avatar !== undefined ? avatar : existingUser.avatar,
        id
      ]
    );

    res.json({
      message: 'User updated successfully',
      user: updated.rows[0]
    });
    invalidateUserAuthCache(id);
  } catch (error) {
    console.error('Error updating user:', error);
    res.status(500).json({ error: 'Failed to update user in database.' });
  }
});

// Admin Users: Delete user (Protected accounts cannot be deleted)
app.delete('/api/admin/users/:id', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  const { id } = req.params;

  try {
    const userCheck = await pool.query('SELECT * FROM users WHERE id = $1', [id]);
    if (userCheck.rows.length === 0) {
      return res.status(404).json({ error: 'User not found' });
    }

    const targetUser = userCheck.rows[0];
    const requester = await getUserFromReq(req);
    const requesterRoleLower = String(requester?.role || '').trim().toLowerCase();

    // Prevent any user (including QA Lead) from deleting their own account
    if (requester && Number(requester.id) === Number(targetUser.id)) {
      return res.status(403).json({
        error: 'You cannot delete your own account.'
      });
    }

    // QA Lead cannot delete another QA Lead account
    if (requesterRoleLower === 'qa lead' && String(targetUser.role || '').trim().toLowerCase() === 'qa lead') {
      return res.status(403).json({
        error: 'A QA Lead cannot delete another QA Lead account.'
      });
    }

    // Non-Admin users (including QA Lead, Manager, Project Lead, Developer) cannot delete Manager or Admin accounts
    if (requester?.role !== 'Admin' && requester?.role !== 'Super Admin') {
      if (targetUser.role === 'Manager' || targetUser.role === 'Admin' || targetUser.role === 'Super Admin') {
        return res.status(403).json({
          error: 'Only a System Administrator can delete accounts with the Manager or Administrator role.'
        });
      }
    }

    // Root Admin account cannot be deleted by anyone
    if (targetUser.email.toLowerCase() === 'admin@gmail.com') {
      return res.status(403).json({
        error: 'The primary System Administrator account is protected and cannot be deleted.'
      });
    }

    // Inbuilt protected accounts cannot be deleted by non-admins
    if (PROTECTED_SYSTEM_EMAILS.includes(targetUser.email.toLowerCase()) && requester?.role !== 'Admin' && requester?.role !== 'Super Admin') {
      return res.status(403).json({
        error: `Inbuilt system user (${targetUser.email}) is protected and cannot be deleted.`
      });
    }

    await pool.query('DELETE FROM users WHERE id = $1', [id]);
    invalidateUserAuthCache(id);

    res.json({
      message: 'User deleted successfully',
      deletedId: id
    });
  } catch (error) {
    console.error('Error deleting user:', error);
    res.status(500).json({ error: 'Failed to delete user from database.' });
  }
});

// Admin Projects: Get potential project leads (all active users except manager, qa member, admin)
app.get('/api/admin/project-leads', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  try {
    const result = await pool.query(
      `SELECT id, emp_id, full_name, email, department, role 
       FROM users 
       WHERE LOWER(role) NOT IN ('admin', 'manager', 'super admin', 'qa member')
         AND LOWER(email) NOT LIKE '%admin%'
         AND status = 'Active'
       ORDER BY full_name ASC`
    );
    res.json(result.rows);
  } catch (error) {
    console.error('Error fetching project leads:', error);
    res.status(500).json({ error: 'Failed to fetch project leads' });
  }
});

// Admin Projects: Get all projects (Role-filtered)
app.get('/api/admin/projects', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    let query = `
      SELECT p.id, p.project_code, p.name, p.description, p.lead_name, p.project_lead_id, p.client_name,
             p.department, p.status, p.priority, p.progress, p.start_date, p.end_date, p.created_at,
             COALESCE(p.test_cases, 0) as test_cases,
             COALESCE(p.documents, 0) as documents,
             COALESCE(p.tickets_count, 0) as tickets_count,
             COALESCE(p.team_members, 0) as team_members,
             COALESCE(p.folder_color, 'blue') as folder_color,
             COALESCE(p.folder_icon, 'folder') as folder_icon,
             COALESCE(p.application_url, '') as application_url,
             COALESCE(p.application_github_link, '') as application_github_link,
             COALESCE(p.links_locked, FALSE) as links_locked,
             p.links_locked_by, p.links_locked_at,
             COALESCE(p.documents_locked, FALSE) as documents_locked,
             p.documents_locked_by, p.documents_locked_at,
             COALESCE((SELECT COUNT(*) FROM project_developer_assignments WHERE project_id = p.id AND status = 'Active'), 0) as assigned_devs_count
      FROM projects p
    `;
    const params = [];
    const userName = (user.full_name || '').trim();
    const userEmail = (user.email || '').trim();

    if (user.role === 'Project Lead') {
      params.push(user.id, userName, userEmail);
      query += ` WHERE (
        p.project_lead_id = $1
        OR LOWER(TRIM(p.lead_name)) = LOWER(TRIM($2))
        OR LOWER(TRIM(p.lead_name)) = LOWER(TRIM($3))
        OR p.id IN (
          SELECT project_id FROM project_lead_assignments 
          WHERE (project_lead_id = $1 OR LOWER(TRIM(lead_email)) = LOWER(TRIM($3)) OR LOWER(TRIM(lead_name)) = LOWER(TRIM($2))) 
          AND status != 'Removed'
        )
        OR p.id IN (
          SELECT project_id FROM project_developer_assignments 
          WHERE (developer_id = $1 OR LOWER(TRIM(developer_email)) = LOWER(TRIM($3)) OR LOWER(TRIM(developer_name)) = LOWER(TRIM($2))) 
          AND status = 'Active'
        )
        OR p.id IN (
          SELECT project_id FROM tickets 
          WHERE (assigned_developer_id = $1 OR LOWER(TRIM(assigned_to)) = LOWER(TRIM($2)) OR LOWER(TRIM(assigned_to)) = LOWER(TRIM($3)))
          AND project_id IS NOT NULL
        )
      )`;
    } else if (user.role === 'Developer') {
      params.push(user.id, userName, userEmail);
      query += ` WHERE (
        p.id IN (
          SELECT project_id FROM project_developer_assignments 
          WHERE (developer_id = $1 OR LOWER(TRIM(developer_email)) = LOWER(TRIM($3)) OR LOWER(TRIM(developer_name)) = LOWER(TRIM($2))) 
          AND status = 'Active'
        )
        OR p.id IN (
          SELECT project_id FROM tickets 
          WHERE (assigned_developer_id = $1 OR LOWER(TRIM(assigned_to)) = LOWER(TRIM($2)) OR LOWER(TRIM(assigned_to)) = LOWER(TRIM($3)))
          AND project_id IS NOT NULL
        )
      )`;
    }
    // Note: Manager, QA Lead, QA Member, Admin, Super Admin can view and work on all projects

    query += ` ORDER BY p.id ASC`;

    const result = await pool.query(query, params);
    const tcCountMap = await countWrittenTestCasesByProject(
      pool,
      result.rows.map((project) => project.id)
    );
    const enrichedProjects = result.rows.map((project) => ({
      ...project,
      test_cases: tcCountMap.get(project.id) ?? 0
    }));
    res.json(enrichedProjects);
  } catch (error) {
    console.error('Error fetching projects:', error);
    res.status(500).json({ error: 'Failed to fetch projects from database.' });
  }
});

// Admin Projects: Create new project
app.post('/api/admin/projects', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }
  if (user.role === 'Developer' || user.role === 'QA Member' || user.role === 'Project Lead') {
    return res.status(403).json({ error: 'You do not have permission to create projects.' });
  }

  let { project_code, name, description, lead_name, project_lead_id, client_name, department, status, priority, progress, start_date, end_date, team_members } = req.body;

  if (!name || !name.trim()) {
    return res.status(400).json({ error: 'Project Name is required.' });
  }

  try {
    // If project_code is missing or empty, auto-generate sequential PRJ-KSV-001, PRJ-KSV-002, etc.
    if (!project_code || !project_code.trim()) {
      const codeRes = await pool.query("SELECT project_code FROM projects WHERE project_code ~* '^PRJ-KSV-[0-9]+$'");
      let maxNum = 0;
      codeRes.rows.forEach((r) => {
        const match = (r.project_code || '').trim().match(/^PRJ-KSV-([0-9]+)$/i);
        if (match) {
          const num = parseInt(match[1], 10);
          if (!isNaN(num) && num > maxNum) maxNum = num;
        }
      });
      project_code = `PRJ-KSV-${String(maxNum + 1).padStart(3, '0')}`;
    }

    const existing = await pool.query('SELECT * FROM projects WHERE project_code = $1', [project_code.trim()]);
    if (existing.rows.length > 0) {
      return res.status(400).json({ error: 'A project with this Project Code already exists.' });
    }

    // Default progress based on status if not explicitly passed
    let calcProgress = progress !== undefined && progress !== null ? parseInt(progress, 10) : NaN;
    if (isNaN(calcProgress)) {
      if (status === 'Completed') calcProgress = 100;
      else if (status === 'In Progress') calcProgress = 30;
      else calcProgress = 0;
    }

    const cleanStartDate = start_date && start_date.toString().trim() !== ''
      ? start_date.toString().trim()
      : new Date().toISOString().split('T')[0];

    const cleanEndDate = end_date && end_date.toString().trim() !== ''
      ? end_date.toString().trim()
      : null;

    const cleanTeamMembers = team_members !== undefined && team_members !== null && !isNaN(parseInt(team_members, 10))
      ? Math.min(Math.max(1, parseInt(team_members, 10)), 9)
      : 4;

    let resolvedLeadName = lead_name || 'Admin User';
    let leadAssignedAt = null;
    let leadAssignedBy = null;
    let leadId = project_lead_id ? parseInt(project_lead_id, 10) : null;

    if (leadId) {
      const leadUserRes = await pool.query('SELECT full_name, email FROM users WHERE id = $1', [leadId]);
      if (leadUserRes.rows.length > 0) {
        resolvedLeadName = leadUserRes.rows[0].full_name || resolvedLeadName;
        leadAssignedAt = new Date();
        leadAssignedBy = 'Admin';
      }
    }

    const result = await pool.query(
      `INSERT INTO projects (project_code, name, description, lead_name, project_lead_id, client_name, lead_assigned_at, lead_assigned_by, department, status, priority, progress, start_date, end_date, team_members)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15)
       RETURNING *`,
      [
        project_code.trim(),
        name.trim(),
        description || '',
        resolvedLeadName,
        leadId,
        client_name || '',
        leadAssignedAt,
        leadAssignedBy,
        department || 'Quality Assurance',
        status || 'In Progress',
        priority || 'Medium',
        calcProgress,
        cleanStartDate,
        cleanEndDate,
        cleanTeamMembers
      ]
    );

    const createdProject = result.rows[0];

    if (leadId) {
      try {
        const leadUserRes = await pool.query('SELECT id, full_name, email FROM users WHERE id = $1', [leadId]);
        const leadUser = leadUserRes.rows[0];
        const assignedByName = user?.full_name || user?.email || 'Manager';
        await pool.query(
          `INSERT INTO project_lead_assignments (project_id, project_lead_id, lead_name, lead_email, assigned_by, notes)
           VALUES ($1, $2, $3, $4, $5, $6)`,
          [
            createdProject.id,
            leadId,
            leadUser?.full_name || resolvedLeadName,
            leadUser?.email || '',
            assignedByName,
            'Assigned during project creation'
          ]
        );

        // Send in-app notification to lead
        await sendInAppNotification(
          leadId,
          'Project Assigned',
          `A new project has been assigned to you by ${assignedByName}. Project: "${createdProject.name}" (${createdProject.project_code}).`,
          'project_assigned',
          `/admin/projects/${createdProject.id}`
        );

        // Dispatch lead assignment email asynchronously so project creation returns immediately
        if (leadUser?.email) {
          setImmediate(() => {
            sendProjectAssignmentEmail({
              to: leadUser.email,
              userName: leadUser.full_name,
              managerName: assignedByName,
              projectName: createdProject.name,
              projectCode: createdProject.project_code
            }).catch((mailErr) => {
              console.warn('Failed to send project assignment email to lead:', mailErr.message);
            });
          });
        }
      } catch (histErr) {
        console.warn('Could not record initial lead assignment history or email:', histErr.message);
      }
    }

    res.status(201).json({
      message: 'Project created successfully',
      project: createdProject
    });
  } catch (error) {
    console.error('Error creating project:', error);
    res.status(500).json({ error: error.message || 'Failed to create project in database.' });
  }
});

// Admin Projects: Delete project
// Admin Projects: Update project
app.put('/api/admin/projects/:id', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }
  if (user.role === 'Developer' || user.role === 'QA Member') {
    return res.status(403).json({ error: 'You do not have permission to edit projects.' });
  }

  const { id } = req.params;
  const {
    name,
    description,
    lead_name,
    project_lead_id,
    client_name,
    department,
    status,
    priority,
    progress,
    start_date,
    end_date,
    test_cases,
    documents,
    tickets_count,
    team_members,
    folder_color,
    folder_icon
  } = req.body;

  try {
    const projCheck = await pool.query('SELECT * FROM projects WHERE id = $1', [id]);
    if (projCheck.rows.length === 0) {
      return res.status(404).json({ error: 'Project not found' });
    }

    const cur = projCheck.rows[0];

    // Clean dates safely: convert empty string "" or null to null for optional end_date
    const cleanStartDate = (start_date !== undefined && start_date !== null && String(start_date).trim() !== '')
      ? String(start_date).trim()
      : cur.start_date;

    const cleanEndDate = end_date !== undefined
      ? (end_date !== null && String(end_date).trim() !== '' ? String(end_date).trim() : null)
      : cur.end_date;

    // Clean project lead id and lead name
    let leadId = cur.project_lead_id;
    if (project_lead_id !== undefined) {
      leadId = (project_lead_id !== null && String(project_lead_id).trim() !== '')
        ? parseInt(project_lead_id, 10)
        : null;
    }

    let resolvedLeadName = lead_name !== undefined ? (lead_name ? String(lead_name).trim() : '') : cur.lead_name;
    if (leadId && (!resolvedLeadName || resolvedLeadName.trim() === '')) {
      const leadUserRes = await pool.query('SELECT full_name, email FROM users WHERE id = $1', [leadId]);
      if (leadUserRes.rows.length > 0) {
        resolvedLeadName = leadUserRes.rows[0].full_name || leadUserRes.rows[0].email;
      }
    }

    const cleanClientName = client_name !== undefined
      ? (client_name ? String(client_name).trim() : '')
      : cur.client_name;

    const cleanTeamMembers = (team_members !== undefined && team_members !== null && String(team_members).trim() !== '' && !isNaN(parseInt(team_members, 10)))
      ? Math.min(Math.max(1, parseInt(team_members, 10)), 9)
      : cur.team_members;

    const cleanProgress = progress !== undefined && progress !== null && !isNaN(parseInt(progress, 10))
      ? parseInt(progress, 10)
      : cur.progress;

    const updated = await pool.query(
      `UPDATE projects SET 
        name = COALESCE($1, name),
        description = COALESCE($2, description),
        lead_name = COALESCE($3, lead_name),
        project_lead_id = $4,
        client_name = COALESCE($5, client_name),
        department = COALESCE($6, department),
        status = COALESCE($7, status),
        priority = COALESCE($8, priority),
        progress = COALESCE($9, progress),
        start_date = COALESCE($10, start_date),
        end_date = $11,
        test_cases = COALESCE($12, test_cases),
        documents = COALESCE($13, documents),
        tickets_count = COALESCE($14, tickets_count),
        team_members = COALESCE($15, team_members),
        folder_color = COALESCE($16, folder_color),
        folder_icon = COALESCE($17, folder_icon)
       WHERE id = $18
       RETURNING *`,
      [
        name !== undefined ? (name ? name.trim() : cur.name) : cur.name,
        description !== undefined ? description : cur.description,
        resolvedLeadName || cur.lead_name,
        leadId,
        cleanClientName,
        department !== undefined ? (department ? department.trim() : cur.department) : cur.department,
        status !== undefined ? (status ? status.trim() : cur.status) : cur.status,
        priority !== undefined ? (priority ? priority.trim() : cur.priority) : cur.priority,
        cleanProgress,
        cleanStartDate,
        cleanEndDate,
        test_cases !== undefined ? parseInt(test_cases, 10) : cur.test_cases,
        documents !== undefined ? parseInt(documents, 10) : cur.documents,
        tickets_count !== undefined ? parseInt(tickets_count, 10) : cur.tickets_count,
        cleanTeamMembers,
        folder_color ?? cur.folder_color,
        folder_icon ?? cur.folder_icon,
        id
      ]
    );

    // If project lead changed, log assignment in project_lead_assignments
    if (leadId && leadId !== cur.project_lead_id) {
      try {
        const leadUserRes = await pool.query('SELECT id, full_name, email FROM users WHERE id = $1', [leadId]);
        const leadUser = leadUserRes.rows[0];
        const assignedByName = user?.full_name || user?.email || 'Manager';
        await pool.query(
          `INSERT INTO project_lead_assignments (project_id, project_lead_id, lead_name, lead_email, assigned_by)
           VALUES ($1, $2, $3, $4, $5)`,
          [
            id,
            leadId,
            leadUser?.full_name || resolvedLeadName,
            leadUser?.email || '',
            assignedByName
          ]
        );
        await pool.query(
          `UPDATE projects SET lead_assigned_at = CURRENT_TIMESTAMP, lead_assigned_by = $1 WHERE id = $2`,
          [assignedByName, id]
        );

        // Send in-app notification to new lead
        await sendInAppNotification(
          leadId,
          'Project Assigned',
          `A new project has been assigned to you by ${assignedByName}. Project: "${cur.name}" (${cur.project_code}).`,
          'project_assigned',
          `/admin/projects/${id}`
        );

        // Dispatch lead assignment email asynchronously so project update returns immediately
        if (leadUser?.email) {
          setImmediate(() => {
            sendProjectAssignmentEmail({
              to: leadUser.email,
              userName: leadUser.full_name,
              managerName: assignedByName,
              projectName: cur.name,
              projectCode: cur.project_code
            }).catch((mailErr) => {
              console.warn('Failed to send project assignment email to lead:', mailErr.message);
            });
          });
        }
      } catch (leadAssignErr) {
        console.warn('Could not record lead assignment history during project update:', leadAssignErr.message);
      }
    }

    const liveTestCases = await syncProjectTestCasesCount(pool, id);

    res.json({
      message: 'Project updated successfully',
      project: {
        ...updated.rows[0],
        test_cases: liveTestCases
      }
    });
  } catch (error) {
    console.error('Error updating project:', error);
    res.status(500).json({ error: error.message || 'Failed to update project' });
  }
});

app.delete('/api/admin/projects/:id', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }
  if (user.role === 'Developer' || user.role === 'QA Member') {
    return res.status(403).json({ error: 'You do not have permission to delete projects.' });
  }

  const { id } = req.params;

  try {
    const projCheck = await pool.query('SELECT * FROM projects WHERE id = $1', [id]);
    if (projCheck.rows.length === 0) {
      return res.status(404).json({ error: 'Project not found' });
    }

    const docFilesRes = await pool.query(
      'SELECT file_url FROM project_documents WHERE project_id = $1',
      [id]
    );

    await pool.query('DELETE FROM projects WHERE id = $1', [id]);

    for (const row of docFilesRes.rows) {
      deleteDocumentFileFromDisk(row.file_url);
    }

    res.json({
      message: 'Project deleted successfully',
      deletedId: id
    });
  } catch (error) {
    console.error('Error deleting project:', error);
    res.status(500).json({ error: 'Failed to delete project from database.' });
  }
});

// ==========================================
// PROJECT SHEETS (Spreadsheet Module API)
// ==========================================

// Helper for default starter sheets: clean sheet with no predefined dummy rows
const generateDefaultSheets = (project) => {
  return [
    {
      sheet_name: 'Test Execution Sheet',
      columns: [
        { id: 'col_id', label: 'TC ID', width: 110, type: 'text' },
        { id: 'col_title', label: 'Test Case Title', width: 260, type: 'text' },
        { id: 'col_module', label: 'Module', width: 140, type: 'text' },
        { id: 'col_priority', label: 'Priority', width: 120, type: 'priority' },
        { id: 'col_steps', label: 'Test Steps / Precondition', width: 280, type: 'text' },
        { id: 'col_expected', label: 'Expected Result', width: 240, type: 'text' },
        { id: 'col_status', label: 'Status', width: 130, type: 'status' },
        { id: 'col_screenshot', label: 'Screenshot / Proof', width: 170, type: 'image' },
        { id: 'col_assigned', label: 'Assigned QA', width: 160, type: 'text' },
        { id: 'col_date', label: 'Execution Date', width: 130, type: 'date' }
      ],
      rows: []
    }
  ];
};

// GET /api/admin/projects/:id/sheets
app.get('/api/admin/projects/:id/sheets', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  const { id } = req.params;

  const user = await getUserFromReq(req);
  if (!user) return res.status(401).json({ error: 'Authentication required' });

  try {
    // RBAC: Developers can only view sheets for projects they are actively assigned to (read-only)
    if (user.role === 'Developer') {
      const devAssignment = await pool.query(
        "SELECT 1 FROM project_developer_assignments WHERE project_id = $1 AND developer_id = $2 AND status = 'Active' LIMIT 1",
        [id, user.id]
      );
      if (devAssignment.rows.length === 0) {
        return res.status(403).json({ error: 'You are not assigned to this project.' });
      }
    }

    // 1. Check if project exists
    const projRes = await pool.query('SELECT * FROM projects WHERE id = $1', [id]);
    const project = projRes.rows[0];

    // 2. Fetch existing sheets
    const sheetsRes = await pool.query(
      'SELECT id, project_id, sheet_name, tab_color, columns, rows, formatting, created_at, updated_at FROM project_sheets WHERE project_id = $1 ORDER BY id ASC',
      [id]
    );

    if (sheetsRes.rows.length > 0) {
      const liveTestCases = await syncProjectTestCasesCount(pool, id);
      const enrichedProject = project ? { ...project, test_cases: liveTestCases } : { id, name: 'Project', test_cases: liveTestCases };
      return res.json({
        project: enrichedProject,
        sheets: sheetsRes.rows
      });
    }

    // 3. If no sheets exist for this project, auto-seed default starter sheets
    const defaultSheets = generateDefaultSheets(project);
    const createdSheets = [];

    for (const sheet of defaultSheets) {
      const insertRes = await pool.query(
        `INSERT INTO project_sheets (project_id, sheet_name, tab_color, columns, rows, formatting, updated_at)
         VALUES ($1, $2, $3, $4, $5, $6, CURRENT_TIMESTAMP)
         RETURNING id, project_id, sheet_name, tab_color, columns, rows, formatting, created_at, updated_at`,
        [id, sheet.sheet_name, sheet.tab_color || '#0F9D58', JSON.stringify(sheet.columns), JSON.stringify(sheet.rows), JSON.stringify(sheet.formatting || {})]
      );
      createdSheets.push(insertRes.rows[0]);
    }

    const liveTestCases = await syncProjectTestCasesCount(pool, id);
    const enrichedProject = project ? { ...project, test_cases: liveTestCases } : { id, name: 'Project', test_cases: liveTestCases };

    res.json({
      project: enrichedProject,
      sheets: createdSheets
    });
  } catch (error) {
    console.error('Error fetching project sheets:', error);
    res.status(500).json({ error: 'Failed to fetch project sheets.' });
  }
});

const SHEET_EDIT_ROLES = ['QA Lead', 'QA Member', 'Manager', 'Admin', 'Super Admin'];
const canEditProjectSheets = (user) => Boolean(user && SHEET_EDIT_ROLES.includes(user.role));

// POST /api/admin/projects/:id/sheets - Create a new sheet tab
app.post('/api/admin/projects/:id/sheets', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  const user = await getUserFromReq(req);
  if (!user) return res.status(401).json({ error: 'Authentication required' });
  if (!canEditProjectSheets(user)) {
    return res.status(403).json({ error: 'Read-only access: only the QA team can edit or manage project sheets.' });
  }

  const { id } = req.params;
  const { sheet_name, columns, rows, formatting, tab_color } = req.body;

  const finalName = sheet_name?.trim() || 'New Sheet';
  const defaultCols = columns && Array.isArray(columns) && columns.length > 0 ? columns : [
    { id: 'col_a', label: 'Column A', width: 140, type: 'text' },
    { id: 'col_b', label: 'Column B', width: 220, type: 'text' },
    { id: 'col_c', label: 'Column C', width: 160, type: 'text' },
    { id: 'col_status', label: 'Status', width: 130, type: 'status' }
  ];
  const defaultRows = rows && Array.isArray(rows) ? rows : [];

  try {
    const insertRes = await pool.query(
      `INSERT INTO project_sheets (project_id, sheet_name, tab_color, columns, rows, formatting, updated_at)
       VALUES ($1, $2, $3, $4, $5, $6, CURRENT_TIMESTAMP)
       RETURNING id, project_id, sheet_name, tab_color, columns, rows, formatting, created_at, updated_at`,
      [id, finalName, tab_color || '#0F9D58', JSON.stringify(defaultCols), JSON.stringify(defaultRows), JSON.stringify(formatting || {})]
    );

    const totalTestCases = await syncProjectTestCasesCount(pool, id);
    res.status(201).json({
      ...insertRes.rows[0],
      project_test_cases: totalTestCases
    });
  } catch (error) {
    console.error('Error creating sheet tab:', error);
    res.status(500).json({ error: 'Failed to create sheet tab.' });
  }
});

// PUT /api/admin/projects/:id/sheets/:sheetId - Update sheet content or name
app.put('/api/admin/projects/:id/sheets/:sheetId', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  const user = await getUserFromReq(req);
  if (!user) return res.status(401).json({ error: 'Authentication required' });
  if (!canEditProjectSheets(user)) {
    return res.status(403).json({ error: 'Read-only access: only the QA team can edit or manage project sheets.' });
  }

  const { id, sheetId } = req.params;
  const { sheet_name, columns, rows, formatting, tab_color } = req.body;

  try {
    const existing = await pool.query(
      'SELECT * FROM project_sheets WHERE id = $1 AND project_id = $2',
      [sheetId, id]
    );

    if (existing.rows.length === 0) {
      return res.status(404).json({ error: 'Sheet tab not found.' });
    }

    // Stamp tester identity & execution date whenever a row's status transitions to a tested state
    let processedRows = rows;
    if (Array.isArray(rows)) {
      const existingSheet = existing.rows[0];
      const prevRowsList = Array.isArray(existingSheet.rows) ? existingSheet.rows : [];
      const prevRowsById = new Map();
      prevRowsList.forEach((pr) => {
        if (pr && pr.id) prevRowsById.set(pr.id, pr);
      });

      const activeCols = Array.isArray(columns)
        ? columns
        : (Array.isArray(existingSheet.columns) ? existingSheet.columns : []);
      const statusCol = activeCols.find(
        (c) =>
          c.type === 'status' ||
          c.id?.toLowerCase().includes('status') ||
          c.id?.toLowerCase().includes('signoff') ||
          c.id?.toLowerCase().includes('coverage')
      );
      const statusColId = statusCol ? statusCol.id : 'col_status';
      const testedStatuses = new Set([
        'pass', 'passed', 'fail', 'failed', 'recommendation', 'rec',
        'in progress', 'progress', 'working', 'blocked', 'skipped'
      ]);
      const todayIso = new Date().toISOString().split('T')[0];

      processedRows = rows.map((row) => {
        if (!row || typeof row !== 'object') return row;
        const newStatus = String(row[statusColId] || row.status || row.col_status || '').trim().toLowerCase();
        const prevRow = row.id ? prevRowsById.get(row.id) : null;
        const prevStatus = prevRow
          ? String(prevRow[statusColId] || prevRow.status || prevRow.col_status || '').trim().toLowerCase()
          : '';

        if (testedStatuses.has(newStatus)) {
          const statusChanged = newStatus !== prevStatus;
          const hasExistingTester =
            (prevRow && (prevRow.tested_by_id || prevRow.tested_by || prevRow.col_assigned)) ||
            row.tested_by_id ||
            row.tested_by ||
            row.col_assigned;

          if (statusChanged || !hasExistingTester) {
            const updated = {
              ...row,
              tested_by: user.full_name,
              tested_by_id: user.id,
              executed_by: user.full_name,
              execution_date: row.execution_date || row.col_date || todayIso
            };
            if (!String(updated.col_assigned || '').trim() && user.role === 'QA Member') {
              updated.col_assigned = user.full_name;
            }
            return updated;
          }

          // Preserve tester metadata from prevRow when frontend auto-save sends stale row object
          if (prevRow) {
            return {
              ...row,
              tested_by: row.tested_by || prevRow.tested_by,
              tested_by_id: row.tested_by_id ?? prevRow.tested_by_id,
              executed_by: row.executed_by || prevRow.executed_by,
              execution_date: row.execution_date || row.col_date || prevRow.execution_date,
              col_assigned: String(row.col_assigned || '').trim() ? row.col_assigned : (prevRow.col_assigned || '')
            };
          }
        }
        return row;
      });
    }

    const updateRes = await pool.query(
      `UPDATE project_sheets SET
        sheet_name = COALESCE($1, sheet_name),
        columns = COALESCE($2, columns),
        rows = COALESCE($3, rows),
        formatting = COALESCE($4, formatting),
        tab_color = COALESCE($5, tab_color),
        updated_at = CURRENT_TIMESTAMP
       WHERE id = $6 AND project_id = $7
       RETURNING id, project_id, sheet_name, tab_color, columns, rows, formatting, created_at, updated_at`,
      [
        sheet_name !== undefined ? sheet_name.trim() : null,
        columns !== undefined ? JSON.stringify(columns) : null,
        processedRows !== undefined ? JSON.stringify(processedRows) : null,
        formatting !== undefined ? JSON.stringify(formatting) : null,
        tab_color !== undefined ? tab_color : null,
        sheetId,
        id
      ]
    );

    const totalTestCases = await syncProjectTestCasesCount(pool, id);
    res.json({
      ...updateRes.rows[0],
      project_test_cases: totalTestCases
    });
  } catch (error) {
    console.error('Error updating sheet:', error);
    res.status(500).json({ error: 'Failed to update sheet.' });
  }
});

// DELETE /api/admin/projects/:id/sheets/:sheetId - Delete a sheet tab
app.delete('/api/admin/projects/:id/sheets/:sheetId', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  const user = await getUserFromReq(req);
  if (!user) return res.status(401).json({ error: 'Authentication required' });
  if (!canEditProjectSheets(user)) {
    return res.status(403).json({ error: 'Read-only access: only the QA team can edit or manage project sheets.' });
  }

  const { id, sheetId } = req.params;

  try {
    const delRes = await pool.query(
      'DELETE FROM project_sheets WHERE id = $1 AND project_id = $2 RETURNING id',
      [sheetId, id]
    );

    if (delRes.rows.length === 0) {
      return res.status(404).json({ error: 'Sheet tab not found.' });
    }

    const totalTestCases = await syncProjectTestCasesCount(pool, id);
    res.json({
      message: 'Sheet deleted successfully',
      deletedId: sheetId,
      project_test_cases: totalTestCases
    });
  } catch (error) {
    console.error('Error deleting sheet:', error);
    res.status(500).json({ error: 'Failed to delete sheet.' });
  }
});

const normalizeSafeUrl = (rawValue) => {
  const trimmed = typeof rawValue === 'string' ? rawValue.trim() : '';
  if (!trimmed) return { valid: true, value: '' };
  if (/^(javascript|vbscript|data):/i.test(trimmed)) {
    return { valid: false, error: 'Only http:// and https:// URLs are allowed.' };
  }
  const candidate = /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(trimmed) ? trimmed : `https://${trimmed}`;
  try {
    const parsed = new URL(candidate);
    const validHost = parsed.hostname === 'localhost' || parsed.hostname.includes('.');
    if (!['http:', 'https:'].includes(parsed.protocol) || !validHost) {
      return { valid: false, error: 'Please enter a valid URL (e.g. https://example.com).' };
    }
    return { valid: true, value: /^https?:\/\//i.test(trimmed) ? trimmed : parsed.toString() };
  } catch {
    return { valid: false, error: 'Please enter a valid URL (e.g. https://example.com).' };
  }
};

const parseCustomLinks = (rawLinks) => {
  let list = rawLinks;
  if (typeof list === 'string') {
    try {
      list = JSON.parse(list);
    } catch {
      list = [];
    }
  }
  if (!Array.isArray(list)) return [];
  return list
    .filter((item) => item && typeof item === 'object')
    .map((item, idx) => ({
      id: item.id || `link-${idx + 1}`,
      name: typeof item.name === 'string' ? item.name.trim() : '',
      url: typeof item.url === 'string' ? item.url.trim() : '',
      details: typeof item.details === 'string' ? item.details.trim() : ''
    }));
};

const validateCustomLinksPayload = (rawLinks) => {
  if (!Array.isArray(rawLinks)) {
    return { valid: true, value: [] };
  }
  const cleaned = [];
  for (let i = 0; i < rawLinks.length; i += 1) {
    const entry = rawLinks[i] || {};
    const name = typeof entry.name === 'string' ? entry.name.trim() : '';
    const urlRaw = typeof entry.url === 'string' ? entry.url.trim() : '';
    const details = typeof entry.details === 'string' ? entry.details.trim() : '';

    if (!name && !urlRaw && !details) continue;
    if (!name) {
      return { valid: false, error: `Link #${i + 1}: Link name is required.` };
    }
    if (name.length > 120) {
      return { valid: false, error: `Link #${i + 1}: Link name cannot exceed 120 characters.` };
    }
    if (!urlRaw) {
      return { valid: false, error: `Link "${name}": URL is required.` };
    }
    const urlCheck = normalizeSafeUrl(urlRaw);
    if (!urlCheck.valid) {
      return { valid: false, error: `Link "${name}": ${urlCheck.error}` };
    }
    if (details.length > 300) {
      return { valid: false, error: `Link "${name}": Details cannot exceed 300 characters.` };
    }
    cleaned.push({
      id: entry.id || `link-${Date.now()}-${i}`,
      name,
      url: urlCheck.value,
      details
    });
  }
  return { valid: true, value: cleaned };
};

const findProjectWithRoles = async (projectIdOrCode, user) => {
  const projRes = await pool.query(
    `SELECT id, project_code, name, project_lead_id, lead_name,
            COALESCE(application_url, '') as application_url,
            COALESCE(application_github_link, '') as application_github_link,
            COALESCE(custom_links, '[]'::jsonb) as custom_links,
            COALESCE(links_locked, FALSE) as links_locked,
            links_locked_by, links_locked_at,
            COALESCE(documents_locked, FALSE) as documents_locked,
            documents_locked_by, documents_locked_at
     FROM projects
     WHERE id::text = $1 OR project_code = $1`,
    [projectIdOrCode]
  );
  if (projRes.rows.length === 0) return null;

  const proj = projRes.rows[0];
  const isManager = ['Manager', 'Super Admin', 'Admin'].includes(user.role);
  const isQALead = user.role === 'QA Lead';
  const isAssignedLead = Boolean(
    (proj.project_lead_id && String(proj.project_lead_id) === String(user.id)) ||
    (proj.lead_name && user.full_name && proj.lead_name.trim().toLowerCase() === user.full_name.trim().toLowerCase()) ||
    (proj.lead_name && user.email && proj.lead_name.trim().toLowerCase() === user.email.trim().toLowerCase())
  );
  const isProjectLead = user.role === 'Project Lead' && (isAssignedLead || (!proj.project_lead_id && !proj.lead_name));
  const isQAMember = user.role === 'QA Member';
  const isDeveloper = user.role === 'Developer';

  return {
    proj,
    isManager,
    isProjectLead,
    isQALead,
    isQAMember,
    isDeveloper,
    canLockOrRequest: isManager || isProjectLead || isQALead,
    canEditDocsAndLinks: !isQAMember
  };
};

const VIDEO_DOCUMENT_EXTENSIONS = ['mp4', 'webm', 'mov', 'm4v', 'ogg', 'ogv', 'mkv', 'avi'];
const ALLOWED_DOCUMENT_EXTENSIONS = [
  'pdf',
  'doc', 'docx', 'odt', 'rtf',
  'xls', 'xlsx', 'csv', 'tsv', 'ods',
  'ppt', 'pptx', 'odp',
  'txt', 'md', 'json', 'xml', 'log', 'yaml', 'yml', 'html', 'css', 'js',
  'png', 'jpg', 'jpeg', 'webp', 'gif', 'svg', 'bmp',
  ...VIDEO_DOCUMENT_EXTENSIONS,
  'mp3', 'wav', 'm4a', 'aac',
  'apk', 'zip'
];
const DOCUMENT_ALLOWED_MESSAGE = 'Invalid file type. Allowed formats: Images, Video, Audio, PDF, Word, Excel/CSV, PowerPoint, Text/Code, ZIP, and APK.';
const DOCUMENT_MIME_TYPES = {
  pdf: 'application/pdf',
  doc: 'application/msword',
  docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  odt: 'application/vnd.oasis.opendocument.text',
  rtf: 'application/rtf',
  xls: 'application/vnd.ms-excel',
  xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  csv: 'text/csv',
  tsv: 'text/tab-separated-values',
  ods: 'application/vnd.oasis.opendocument.spreadsheet',
  ppt: 'application/vnd.ms-powerpoint',
  pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  odp: 'application/vnd.oasis.opendocument.presentation',
  txt: 'text/plain',
  md: 'text/markdown',
  json: 'application/json',
  xml: 'application/xml',
  log: 'text/plain',
  yaml: 'text/yaml',
  yml: 'text/yaml',
  html: 'text/html',
  css: 'text/css',
  js: 'text/javascript',
  png: 'image/png',
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
  webp: 'image/webp',
  gif: 'image/gif',
  svg: 'image/svg+xml',
  bmp: 'image/bmp',
  mp4: 'video/mp4',
  webm: 'video/webm',
  mov: 'video/quicktime',
  m4v: 'video/x-m4v',
  ogg: 'video/ogg',
  ogv: 'video/ogg',
  mkv: 'video/x-matroska',
  avi: 'video/x-msvideo',
  mp3: 'audio/mpeg',
  wav: 'audio/wav',
  m4a: 'audio/mp4',
  aac: 'audio/aac',
  apk: 'application/vnd.android.package-archive',
  zip: 'application/zip'
};

const getDocumentMaxBytes = (ext) =>
  (ext === 'apk' || ext === 'zip' || VIDEO_DOCUMENT_EXTENSIONS.includes(ext))
    ? 100 * 1024 * 1024
    : 25 * 1024 * 1024;

const formatDocumentByteSize = (bytes) => {
  if (!Number.isFinite(bytes) || bytes <= 0) return '0 B';
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${Math.max(1, Math.round(bytes / 1024))} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
};

const resolveDiskDocPath = (fileUrl) => {
  if (typeof fileUrl !== 'string' || !fileUrl.startsWith('/uploads/documents/')) return null;
  const safeBase = path.basename(fileUrl);
  if (!safeBase || safeBase === '.' || safeBase === '..') return null;
  return path.join(documentsUploadsDir, safeBase);
};

const deleteDocumentFileFromDisk = (fileUrl) => {
  const diskPath = resolveDiskDocPath(fileUrl);
  if (!diskPath) return;
  try {
    if (fs.existsSync(diskPath)) {
      fs.unlinkSync(diskPath);
    }
  } catch (err) {
    console.warn('Could not delete document file from disk:', err.message);
  }
};

const extractDataUrlBuffer = (dataUrl) => {
  if (typeof dataUrl !== 'string' || !dataUrl.startsWith('data:')) return null;
  const commaIdx = dataUrl.indexOf(',');
  if (commaIdx === -1) return null;
  const header = dataUrl.slice(0, commaIdx);
  const payload = dataUrl.slice(commaIdx + 1).trim();
  const mimeMatch = header.match(/^data:([^;]*)/i);
  const mime = mimeMatch && mimeMatch[1] ? mimeMatch[1] : 'application/octet-stream';
  const buffer = payload
    ? (header.includes(';base64')
      ? Buffer.from(payload, 'base64')
      : Buffer.from(decodeURIComponent(payload), 'utf8'))
    : Buffer.alloc(0);
  return { mime, buffer };
};

const buildStoredDocumentFilename = (originalName, ext) => {
  const rawBase = path.basename(originalName || 'document', `.${ext}`);
  const safeBase = rawBase.replace(/[^a-zA-Z0-9._-]/g, '_').slice(0, 60) || 'document';
  return `${Date.now()}-${crypto.randomBytes(6).toString('hex')}-${safeBase}.${ext}`;
};

const enrichDocumentRow = (row) => {
  if (!row) return row;
  const { db_byte_size, ...cleanRow } = row;
  const dbSize = Number(db_byte_size) || 0;
  if (dbSize > 0) {
    return { ...cleanRow, byte_size: dbSize, is_empty: false };
  }
  const diskPath = resolveDiskDocPath(cleanRow.file_url);
  if (diskPath) {
    try {
      const stat = fs.statSync(diskPath);
      return { ...cleanRow, byte_size: stat.size, is_empty: stat.size === 0 };
    } catch {
      return { ...cleanRow, byte_size: 0, is_empty: true };
    }
  }
  if (typeof cleanRow.file_url === 'string' && cleanRow.file_url.startsWith('data:')) {
    const commaIdx = cleanRow.file_url.indexOf(',');
    const payloadLen = commaIdx === -1 ? 0 : cleanRow.file_url.slice(commaIdx + 1).trim().length;
    return { ...cleanRow, is_empty: payloadLen === 0 };
  }
  return { ...cleanRow, is_empty: !cleanRow.file_url };
};

const insertProjectDocumentRecord = async ({ projId, title, name, fileUrl, fileSize, fileType, fileBuffer = null, user }) => {
  const cleanName = name.trim();
  const cleanTitle = (typeof title === 'string' && title.trim()) ? title.trim() : cleanName;
  const byteSize = Buffer.isBuffer(fileBuffer) ? fileBuffer.length : null;
  const result = await pool.query(
    `INSERT INTO project_documents (project_id, title, name, file_url, file_size, file_type, uploaded_by, uploaded_by_id, file_data, byte_size)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
     RETURNING id, project_id, COALESCE(NULLIF(title, ''), name) as title, name, file_url, file_size, file_type, uploaded_by, uploaded_by_id, uploaded_at, COALESCE(is_locked, FALSE) as is_locked, locked_by, locked_at, COALESCE(octet_length(file_data), byte_size, 0)::bigint as db_byte_size`,
    [
      projId,
      cleanTitle,
      cleanName,
      fileUrl,
      fileSize || 'Unknown',
      fileType,
      user.full_name || 'Admin',
      user.id,
      fileBuffer,
      byteSize
    ]
  );

  await pool.query(
    `UPDATE projects 
     SET documents = (SELECT COUNT(*) FROM project_documents WHERE project_id = $1)
     WHERE id = $1`,
    [projId]
  );

  return enrichDocumentRow(result.rows[0]);
};

// GET /api/admin/projects/:id/documents - Get project documents
app.get('/api/admin/projects/:id/documents', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  const { id } = req.params;

  try {
    const projRes = await pool.query(
      'SELECT id FROM projects WHERE id::text = $1 OR project_code = $1',
      [id]
    );
    if (projRes.rows.length === 0) {
      return res.status(404).json({ error: 'Project not found.' });
    }
    const projId = projRes.rows[0].id;

    const docsRes = await pool.query(
      `SELECT id, project_id, COALESCE(NULLIF(title, ''), name) as title, name, file_url, file_size, file_type, uploaded_by, uploaded_by_id, uploaded_at,
              COALESCE(is_locked, FALSE) as is_locked, locked_by, locked_at,
              COALESCE(octet_length(file_data), 0)::bigint as db_byte_size
       FROM project_documents 
       WHERE project_id = $1 
       ORDER BY uploaded_at DESC`,
      [projId]
    );
    res.setHeader('Cache-Control', 'no-store');
    res.json(docsRes.rows.map(enrichDocumentRow));
  } catch (error) {
    console.error('Error fetching project documents:', error);
    res.status(500).json({ error: 'Failed to fetch project documents.' });
  }
});

// GET /api/admin/projects/:id/documents/:docId/download - Stream binary download/preview cleanly
app.get('/api/admin/projects/:id/documents/:docId/download', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  const { id, docId } = req.params;

  try {
    const projRes = await pool.query(
      'SELECT id FROM projects WHERE id::text = $1 OR project_code = $1',
      [id]
    );
    if (projRes.rows.length === 0) {
      return res.status(404).json({ error: 'Project not found.' });
    }
    const projId = projRes.rows[0].id;

    const docRes = await pool.query(
      'SELECT id, project_id, name, file_url, file_type, file_data FROM project_documents WHERE id = $1 AND project_id = $2',
      [docId, projId]
    );
    if (docRes.rows.length === 0) {
      return res.status(404).json({ error: 'Document not found.' });
    }

    const doc = docRes.rows[0];
    const ext = doc.name?.split('.').pop()?.toLowerCase() || '';
    const dispositionType = req.query.inline === '1' ? 'inline' : 'attachment';
    const fallbackName = (doc.name || 'download').replace(/[^\x20-\x7E]/g, '_').replace(/["\\]/g, '_');

    const diskPath = resolveDiskDocPath(doc.file_url);
    if (diskPath && fs.existsSync(diskPath)) {
      const stat = fs.statSync(diskPath);
      if (stat.size > 0) {
        const mimeType = DOCUMENT_MIME_TYPES[ext] || 'application/octet-stream';
        res.setHeader('Content-Type', mimeType);
        res.setHeader('Content-Length', stat.size);
        res.setHeader('Content-Disposition', `${dispositionType}; filename="${fallbackName}"; filename*=UTF-8''${encodeURIComponent(doc.name || 'download')}`);
        res.setHeader('Cache-Control', 'no-store');
        return fs.createReadStream(diskPath).pipe(res);
      }
    }

    if (Buffer.isBuffer(doc.file_data) && doc.file_data.length > 0) {
      if (diskPath) {
        try {
          fs.writeFileSync(diskPath, doc.file_data);
        } catch {
          // ignore disk cache restore errors
        }
      }
      const mimeType = DOCUMENT_MIME_TYPES[ext] || 'application/octet-stream';
      res.setHeader('Content-Type', mimeType);
      res.setHeader('Content-Length', doc.file_data.length);
      res.setHeader('Content-Disposition', `${dispositionType}; filename="${fallbackName}"; filename*=UTF-8''${encodeURIComponent(doc.name || 'download')}`);
      res.setHeader('Cache-Control', 'no-store');
      return res.send(doc.file_data);
    }

    if (typeof doc.file_url === 'string' && doc.file_url.startsWith('data:')) {
      const decoded = extractDataUrlBuffer(doc.file_url);
      if (!decoded || decoded.buffer.length === 0) {
        return res.status(422).json({ error: `Document "${doc.name}" contains 0 bytes because an empty file was uploaded earlier. Please delete it and upload a non-empty file.` });
      }
      const mimeType = DOCUMENT_MIME_TYPES[ext] || decoded.mime || 'application/octet-stream';
      res.setHeader('Content-Type', mimeType);
      res.setHeader('Content-Length', decoded.buffer.length);
      res.setHeader('Content-Disposition', `${dispositionType}; filename="${fallbackName}"; filename*=UTF-8''${encodeURIComponent(doc.name || 'download')}`);
      res.setHeader('Cache-Control', 'no-store');
      return res.send(decoded.buffer);
    }

    if (diskPath) {
      return res.status(422).json({ error: `Document "${doc.name}" is empty (0 bytes) or missing from storage. Please delete and re-upload a valid file.` });
    }

    return res.status(400).json({ error: 'Direct download is only available for uploaded files.' });
  } catch (error) {
    console.error('Error downloading document:', error);
    if (!res.headersSent) {
      res.status(500).json({ error: 'Failed to download document.' });
    }
  }
});

// POST /api/admin/projects/:id/documents/upload - Binary document upload persisted to PostgreSQL + disk cache
app.post(
  '/api/admin/projects/:id/documents/upload',
  express.raw({ type: '*/*', limit: '105mb' }),
  async (req, res) => {
    const user = await getUserFromReq(req);
    if (!user) {
      return res.status(401).json({ error: 'Authentication required' });
    }

    const { id } = req.params;
    const rawNameHeader = req.headers['x-file-name'] || req.query.filename || '';
    let fileName = '';
    try {
      fileName = decodeURIComponent(String(rawNameHeader)).trim();
    } catch {
      fileName = String(rawNameHeader).trim();
    }

    const rawTitleHeader = req.headers['x-document-title'] || req.query.title || '';
    let docTitle = '';
    try {
      docTitle = decodeURIComponent(String(rawTitleHeader)).trim();
    } catch {
      docTitle = String(rawTitleHeader).trim();
    }

    if (!fileName) {
      return res.status(400).json({ error: 'File name is required.' });
    }

    const fileExt = fileName.includes('.') ? fileName.split('.').pop()?.toLowerCase() : 'bin';

    try {
      const ctx = await findProjectWithRoles(id, user);
      if (!ctx) {
        return res.status(404).json({ error: 'Project not found.' });
      }
      if (!ctx.canEditDocsAndLinks) {
        return res.status(403).json({ error: 'Access denied. You do not have permission to upload project documents.' });
      }
      if (ctx.proj.documents_locked) {
        return res.status(423).json({ error: 'Uploaded documents are locked (read-only). Ask a Project Lead or Manager to unlock them first.' });
      }

      const fileBuffer = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
      if (fileBuffer.length === 0) {
        return res.status(400).json({ error: 'Cannot upload an empty (0 B) file. Please select a valid non-empty file.' });
      }

      const maxBytes = getDocumentMaxBytes(fileExt);
      const maxSizeMb = Math.round(maxBytes / (1024 * 1024));
      if (fileBuffer.length > maxBytes) {
        return res.status(413).json({ error: `File is too large. Maximum allowed size is ${maxSizeMb} MB.` });
      }

      const storedFilename = buildStoredDocumentFilename(fileName, fileExt);
      const destPath = path.join(documentsUploadsDir, storedFilename);
      try {
        fs.writeFileSync(destPath, fileBuffer);
      } catch (diskErr) {
        console.warn('Could not write local disk cache for document:', diskErr.message);
      }

      const fileUrl = `/uploads/documents/${storedFilename}`;
      const fileSize = String(req.headers['x-file-size'] || '').trim() || formatDocumentByteSize(fileBuffer.length);
      const fileType = String(req.headers['x-file-type'] || '').trim() || fileExt.toUpperCase();

      const doc = await insertProjectDocumentRecord({
        projId: ctx.proj.id,
        title: docTitle || fileName,
        name: fileName,
        fileUrl,
        fileSize,
        fileType,
        fileBuffer,
        user
      });

      res.status(201).json(doc);
    } catch (error) {
      console.error('Error saving document upload:', error);
      res.status(error.statusCode || 500).json({ error: error.message || 'Failed to upload document.' });
    }
  }
);

// POST /api/admin/projects/:id/documents - Upload document via JSON (All roles except QA Member, unless locked)
app.post('/api/admin/projects/:id/documents', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  const { id } = req.params;
  const { title, name, file_url, file_size, file_type } = req.body;

  if (!name || !file_url) {
    return res.status(400).json({ error: 'Document name and file data are required.' });
  }

  const fileExt = name.includes('.') ? name.split('.').pop()?.toLowerCase() : 'bin';

  try {
    const ctx = await findProjectWithRoles(id, user);
    if (!ctx) {
      return res.status(404).json({ error: 'Project not found.' });
    }

    if (!ctx.canEditDocsAndLinks) {
      return res.status(403).json({ error: 'Access denied. You do not have permission to upload project documents.' });
    }

    if (ctx.proj.documents_locked) {
      return res.status(423).json({ error: 'Uploaded documents are locked (read-only). Ask a Manager or QA Lead to unlock them first.' });
    }

    let finalFileUrl = file_url;
    let finalFileSize = file_size;
    let fileBuffer = null;

    if (typeof file_url === 'string' && file_url.startsWith('data:')) {
      const decoded = extractDataUrlBuffer(file_url);
      if (!decoded || decoded.buffer.length === 0) {
        return res.status(400).json({ error: 'Cannot upload an empty (0 B) file. Please select a valid non-empty file.' });
      }
      const maxBytes = getDocumentMaxBytes(fileExt);
      if (decoded.buffer.length > maxBytes) {
        return res.status(413).json({ error: `File is too large. Maximum allowed size is ${Math.round(maxBytes / (1024 * 1024))} MB.` });
      }
      fileBuffer = decoded.buffer;
      const storedFilename = buildStoredDocumentFilename(name, fileExt);
      try {
        fs.writeFileSync(path.join(documentsUploadsDir, storedFilename), decoded.buffer);
      } catch (diskErr) {
        console.warn('Could not write local disk cache for document:', diskErr.message);
      }
      finalFileUrl = `/uploads/documents/${storedFilename}`;
      finalFileSize = file_size || formatDocumentByteSize(decoded.buffer.length);
    }

    const doc = await insertProjectDocumentRecord({
      projId: ctx.proj.id,
      title: title || name,
      name,
      fileUrl: finalFileUrl,
      fileSize: finalFileSize,
      fileType: file_type || fileExt.toUpperCase(),
      fileBuffer,
      user
    });

    res.status(201).json(doc);
  } catch (error) {
    console.error('Error uploading document:', error);
    res.status(500).json({ error: 'Failed to upload document.' });
  }
});

// DELETE /api/admin/projects/:id/documents/:docId - Delete document (All except QA Member, when unlocked)
app.delete('/api/admin/projects/:id/documents/:docId', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  const { id, docId } = req.params;

  try {
    const ctx = await findProjectWithRoles(id, user);
    if (!ctx) {
      return res.status(404).json({ error: 'Project not found.' });
    }

    if (!ctx.canEditDocsAndLinks) {
      return res.status(403).json({ error: 'Access denied. You do not have permission to delete project documents.' });
    }

    const docRes = await pool.query(
      'SELECT id, file_url, COALESCE(is_locked, FALSE) as is_locked FROM project_documents WHERE id = $1 AND project_id = $2',
      [docId, ctx.proj.id]
    );
    if (docRes.rows.length === 0) {
      return res.status(404).json({ error: 'Document not found.' });
    }

    if (ctx.proj.documents_locked || docRes.rows[0].is_locked) {
      return res.status(423).json({ error: 'This document is locked (read-only). Ask a Manager or QA Lead to unlock it first.' });
    }

    await pool.query(
      'DELETE FROM project_documents WHERE id = $1 AND project_id = $2',
      [docId, ctx.proj.id]
    );
    deleteDocumentFileFromDisk(docRes.rows[0].file_url);

    // Sync projects.documents count
    await pool.query(
      `UPDATE projects 
       SET documents = (SELECT COUNT(*) FROM project_documents WHERE project_id = $1)
       WHERE id = $1`,
      [ctx.proj.id]
    );

    res.json({ message: 'Document deleted successfully', deletedId: docId });
  } catch (error) {
    console.error('Error deleting document:', error);
    res.status(500).json({ error: 'Failed to delete document.' });
  }
});

// PUT /api/admin/projects/:id/documents/:docId/lock - Lock/Unlock an individual document (Project Lead & Manager only)
app.put('/api/admin/projects/:id/documents/:docId/lock', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) return res.status(401).json({ error: 'Authentication required' });

  const { id, docId } = req.params;
  const nextLocked = Boolean(req.body?.locked);

  try {
    const ctx = await findProjectWithRoles(id, user);
    if (!ctx) return res.status(404).json({ error: 'Project not found.' });

    if (!ctx.canLockOrRequest) {
      return res.status(403).json({ error: 'Access denied. Only Manager, QA Lead, and Project Lead can lock or unlock files.' });
    }

    const lockerName = nextLocked ? (user.full_name || user.email || user.role) : null;
    const lockedAt = nextLocked ? new Date() : null;

    const updated = await pool.query(
      `UPDATE project_documents
       SET is_locked = $1, locked_by = $2, locked_at = $3
       WHERE id = $4 AND project_id = $5
       RETURNING id, project_id, name, file_url, file_size, file_type, uploaded_by, uploaded_by_id, uploaded_at, is_locked, locked_by, locked_at`,
      [nextLocked, lockerName, lockedAt, docId, ctx.proj.id]
    );

    if (updated.rows.length === 0) {
      return res.status(404).json({ error: 'Document not found.' });
    }

    res.json({
      message: nextLocked ? 'File locked (read-only).' : 'File unlocked.',
      document: updated.rows[0]
    });
  } catch (error) {
    console.error('Error toggling document lock:', error);
    res.status(500).json({ error: 'Failed to update file lock state.' });
  }
});

// GET /api/admin/projects/:id/links - Get project application URL, GitHub link & lock metadata
app.get('/api/admin/projects/:id/links', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) return res.status(401).json({ error: 'Authentication required' });

  try {
    const ctx = await findProjectWithRoles(req.params.id, user);
    if (!ctx) return res.status(404).json({ error: 'Project not found.' });

    const { proj } = ctx;
    res.json({
      application_url: proj.application_url || '',
      application_github_link: proj.application_github_link || '',
      custom_links: parseCustomLinks(proj.custom_links),
      links_locked: Boolean(proj.links_locked),
      links_locked_by: proj.links_locked_by || null,
      links_locked_at: proj.links_locked_at || null,
      documents_locked: Boolean(proj.documents_locked),
      documents_locked_by: proj.documents_locked_by || null,
      documents_locked_at: proj.documents_locked_at || null
    });
  } catch (error) {
    console.error('Error fetching project links:', error);
    res.status(500).json({ error: 'Failed to fetch project links.' });
  }
});

// PUT /api/admin/projects/:id/links - Save application URL, GitHub link & custom links (All except QA Member, when unlocked)
app.put('/api/admin/projects/:id/links', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) return res.status(401).json({ error: 'Authentication required' });

  try {
    const ctx = await findProjectWithRoles(req.params.id, user);
    if (!ctx) return res.status(404).json({ error: 'Project not found.' });

    if (!ctx.canEditDocsAndLinks) {
      return res.status(403).json({ error: 'Access denied. You have read-only access to project links.' });
    }

    if (ctx.proj.links_locked) {
      return res.status(423).json({ error: 'Application links are locked (read-only). Ask a Manager or QA Lead to unlock them first.' });
    }

    const appUrlCheck = normalizeSafeUrl(req.body?.application_url);
    if (!appUrlCheck.valid) {
      return res.status(400).json({ error: `Application URL: ${appUrlCheck.error}` });
    }

    const githubUrlCheck = normalizeSafeUrl(req.body?.application_github_link);
    if (!githubUrlCheck.valid) {
      return res.status(400).json({ error: `Application GitHub Link: ${githubUrlCheck.error}` });
    }

    const customLinksCheck = req.body?.custom_links !== undefined
      ? validateCustomLinksPayload(req.body.custom_links)
      : { valid: true, value: parseCustomLinks(ctx.proj.custom_links) };

    if (!customLinksCheck.valid) {
      return res.status(400).json({ error: customLinksCheck.error });
    }

    const updated = await pool.query(
      `UPDATE projects
       SET application_url = $1,
           application_github_link = $2,
           custom_links = $3::jsonb
       WHERE id = $4
       RETURNING id, application_url, application_github_link, COALESCE(custom_links, '[]'::jsonb) as custom_links, links_locked, links_locked_by, links_locked_at, documents_locked, documents_locked_by, documents_locked_at`,
      [appUrlCheck.value, githubUrlCheck.value, JSON.stringify(customLinksCheck.value), ctx.proj.id]
    );

    const savedRow = updated.rows[0];
    res.json({
      message: 'Project links saved successfully.',
      links: {
        ...savedRow,
        custom_links: parseCustomLinks(savedRow.custom_links)
      }
    });
  } catch (error) {
    console.error('Error updating project links:', error);
    res.status(500).json({ error: 'Failed to save project links.' });
  }
});

// PUT /api/admin/projects/:id/locks - Toggle lock on entered link fields or all uploaded files (Project Lead & Manager only)
app.put('/api/admin/projects/:id/locks', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) return res.status(401).json({ error: 'Authentication required' });

  const { target = 'all', locked = true, application_url, application_github_link, custom_links } = req.body || {};
  const nextLocked = Boolean(locked);

  try {
    const ctx = await findProjectWithRoles(req.params.id, user);
    if (!ctx) return res.status(404).json({ error: 'Project not found.' });

    if (!ctx.canLockOrRequest) {
      return res.status(403).json({ error: 'Access denied. Only Manager, QA Lead, and Project Lead can lock or unlock project files and fields.' });
    }

    const lockerName = nextLocked ? (user.full_name || user.email || user.role) : null;
    const lockedAt = nextLocked ? new Date() : null;

    let nextAppUrl = ctx.proj.application_url || '';
    let nextGithubUrl = ctx.proj.application_github_link || '';
    let nextCustomLinks = parseCustomLinks(ctx.proj.custom_links);

    // Save pending URL inputs cleanly when locking links if they were currently unlocked
    if ((target === 'links' || target === 'all') && nextLocked && !ctx.proj.links_locked) {
      if (application_url !== undefined) {
        const check = normalizeSafeUrl(application_url);
        if (!check.valid) return res.status(400).json({ error: `Application URL: ${check.error}` });
        nextAppUrl = check.value;
      }
      if (application_github_link !== undefined) {
        const check = normalizeSafeUrl(application_github_link);
        if (!check.valid) return res.status(400).json({ error: `Application GitHub Link: ${check.error}` });
        nextGithubUrl = check.value;
      }
      if (custom_links !== undefined) {
        const check = validateCustomLinksPayload(custom_links);
        if (!check.valid) return res.status(400).json({ error: check.error });
        nextCustomLinks = check.value;
      }
    }

    if (target === 'links' || target === 'all') {
      await pool.query(
        `UPDATE projects
         SET application_url = $1,
             application_github_link = $2,
             custom_links = $3::jsonb,
             links_locked = $4,
             links_locked_by = $5,
             links_locked_at = $6
         WHERE id = $7`,
        [nextAppUrl, nextGithubUrl, JSON.stringify(nextCustomLinks), nextLocked, lockerName, lockedAt, ctx.proj.id]
      );
    }

    if (target === 'documents' || target === 'all') {
      await pool.query(
        `UPDATE projects
         SET documents_locked = $1,
             documents_locked_by = $2,
             documents_locked_at = $3
         WHERE id = $4`,
        [nextLocked, lockerName, lockedAt, ctx.proj.id]
      );

      if (!nextLocked) {
        await pool.query(
          `UPDATE project_documents
           SET is_locked = FALSE, locked_by = NULL, locked_at = NULL
           WHERE project_id = $1`,
          [ctx.proj.id]
        );
      }
    }

    const refreshed = await pool.query(
      `SELECT COALESCE(application_url, '') as application_url,
              COALESCE(application_github_link, '') as application_github_link,
              COALESCE(custom_links, '[]'::jsonb) as custom_links,
              COALESCE(links_locked, FALSE) as links_locked,
              links_locked_by, links_locked_at,
              COALESCE(documents_locked, FALSE) as documents_locked,
              documents_locked_by, documents_locked_at
       FROM projects
       WHERE id = $1`,
      [ctx.proj.id]
    );
    const refreshedRow = refreshed.rows[0] || {};

    res.json({
      message: nextLocked ? 'Locked successfully (read-only).' : 'Unlocked successfully (editable).',
      links: {
        ...refreshedRow,
        custom_links: parseCustomLinks(refreshedRow.custom_links)
      }
    });
  } catch (error) {
    console.error('Error updating project lock state:', error);
    res.status(500).json({ error: 'Failed to update lock status.' });
  }
});

const generateNextApprovalReqCode = async (prefix = 'REQ-TST') => {
  const maxRes = await pool.query('SELECT COALESCE(MAX(id), 0) as max_id FROM approvals');
  let seq = parseInt(maxRes.rows[0].max_id, 10) + 1;
  let reqCode = `${prefix}-${String(seq).padStart(3, '0')}`;
  while (true) {
    const dup = await pool.query('SELECT id FROM approvals WHERE req_code = $1', [reqCode]);
    if (dup.rows.length === 0) break;
    seq += 1;
    reqCode = `${prefix}-${String(seq).padStart(3, '0')}`;
  }
  return reqCode;
};

// GET /api/admin/projects/:id/testing-requests - List testing requests for a project (Project Lead & Manager only)
app.get('/api/admin/projects/:id/testing-requests', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) return res.status(401).json({ error: 'Authentication required' });

  try {
    const ctx = await findProjectWithRoles(req.params.id, user);
    if (!ctx) return res.status(404).json({ error: 'Project not found.' });

    if (!ctx.canLockOrRequest) {
      return res.status(403).json({ error: 'Access denied. Only Project Lead and Manager can view testing requests here.' });
    }

    const result = await pool.query(
      `SELECT id, req_code, title, category, requested_by, requested_by_role, priority, status, details,
              project_id, project_code, project_name, application_url, application_github_link,
              reviewed_by, reviewed_at, review_notes, created_at
       FROM approvals
       WHERE project_id = $1 AND category = 'Start Testing'
       ORDER BY id DESC`,
      [ctx.proj.id]
    );
    res.json(result.rows);
  } catch (error) {
    console.error('Error fetching project testing requests:', error);
    res.status(500).json({ error: 'Failed to load testing requests.' });
  }
});

// POST /api/admin/projects/:id/testing-request - Raise request to start testing (Project Lead & Manager -> QA Lead Approvals & Requests)
app.post('/api/admin/projects/:id/testing-request', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) return res.status(401).json({ error: 'Authentication required' });

  const { priority = 'High', details = '' } = req.body || {};

  try {
    const ctx = await findProjectWithRoles(req.params.id, user);
    if (!ctx) return res.status(404).json({ error: 'Project not found.' });

    if (!ctx.canLockOrRequest) {
      return res.status(403).json({ error: 'Access denied. Only Project Lead and Manager can raise a request for testing.' });
    }

    const { proj } = ctx;

    const pendingCheck = await pool.query(
      `SELECT id, req_code FROM approvals WHERE project_id = $1 AND category = 'Start Testing' AND status = 'Pending' LIMIT 1`,
      [proj.id]
    );
    if (pendingCheck.rows.length > 0) {
      return res.status(400).json({
        error: `A testing request (${pendingCheck.rows[0].req_code}) for this project is already pending QA Lead approval.`
      });
    }

    // Generate unique sequential REQ-TST-XXX code
    const reqCode = await generateNextApprovalReqCode();

    const requesterLabel = `${user.full_name || user.email} (${user.role})`;
    const cleanDetails = (details || '').trim() || `Requesting QA Lead approval to start QA testing for ${proj.name} (${proj.project_code}).`;

    const inserted = await pool.query(
      `INSERT INTO approvals (
         req_code, title, category, requested_by, requested_by_id, requested_by_role,
         priority, status, details, project_id, project_code, project_name,
         application_url, application_github_link
       )
       VALUES ($1, $2, 'Start Testing', $3, $4, $5, $6, 'Pending', $7, $8, $9, $10, $11, $12)
       RETURNING *`,
      [
        reqCode,
        `Start Testing Request: ${proj.name} (${proj.project_code})`,
        requesterLabel,
        user.id,
        user.role,
        priority || 'High',
        cleanDetails,
        proj.id,
        proj.project_code,
        proj.name,
        proj.application_url || '',
        proj.application_github_link || ''
      ]
    );

    // Notify all active QA Leads
    const qaLeads = await pool.query(
      `SELECT id FROM users WHERE role = 'QA Lead' AND status = 'Active'`
    );
    await Promise.all(
      qaLeads.rows.map((lead) =>
        sendInAppNotification(
          lead.id,
          'Testing Request Received',
          `${requesterLabel} raised a request (${reqCode}) to start testing for "${proj.name}" (${proj.project_code}).`,
          'testing_request',
          '/admin/approvals'
        )
      )
    );

    if (io) {
      io.emit('approval_created', { approval: inserted.rows[0] });
    }

    res.status(201).json({
      message: 'Testing request sent to QA Lead Approvals & Requests module.',
      approval: inserted.rows[0]
    });
  } catch (error) {
    console.error('Error creating project testing request:', error);
    res.status(500).json({ error: 'Failed to submit testing request.' });
  }
});

// GET /api/admin/projects/:id/deployment-requests - List deployment requests for a project (Project Lead & Manager only)
app.get('/api/admin/projects/:id/deployment-requests', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) return res.status(401).json({ error: 'Authentication required' });

  try {
    const ctx = await findProjectWithRoles(req.params.id, user);
    if (!ctx) return res.status(404).json({ error: 'Project not found.' });

    if (!ctx.canLockOrRequest) {
      return res.status(403).json({ error: 'Access denied. Only Project Lead and Manager can view deployment requests here.' });
    }

    const result = await pool.query(
      `SELECT id, req_code, title, category, requested_by, requested_by_role, priority, status, details,
              project_id, project_code, project_name, application_url, application_github_link,
              reviewed_by, reviewed_at, review_notes, created_at
       FROM approvals
       WHERE project_id = $1 AND category = 'Ready for Deployment'
       ORDER BY id DESC`,
      [ctx.proj.id]
    );
    res.json(result.rows);
  } catch (error) {
    console.error('Error fetching project deployment requests:', error);
    res.status(500).json({ error: 'Failed to load deployment requests.' });
  }
});

// POST /api/admin/projects/:id/deployment-request - Raise request that project is ready for deployment (Project Lead & Manager -> QA Lead Approvals & Requests)
app.post('/api/admin/projects/:id/deployment-request', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) return res.status(401).json({ error: 'Authentication required' });

  const { priority = 'High', details = '' } = req.body || {};

  try {
    const ctx = await findProjectWithRoles(req.params.id, user);
    if (!ctx) return res.status(404).json({ error: 'Project not found.' });

    if (!ctx.canLockOrRequest) {
      return res.status(403).json({ error: 'Access denied. Only Project Lead and Manager can raise a deployment request.' });
    }

    const { proj } = ctx;

    const pendingCheck = await pool.query(
      `SELECT id, req_code FROM approvals WHERE project_id = $1 AND category = 'Ready for Deployment' AND status = 'Pending' LIMIT 1`,
      [proj.id]
    );
    if (pendingCheck.rows.length > 0) {
      return res.status(400).json({
        error: `A deployment request (${pendingCheck.rows[0].req_code}) for this project is already pending QA Lead approval.`
      });
    }

    const reqCode = await generateNextApprovalReqCode('REQ-DEP');

    const requesterLabel = `${user.full_name || user.email} (${user.role})`;
    const cleanDetails = (details || '').trim() || `The project is ready for Deployment. (${proj.name} - ${proj.project_code})`;

    const inserted = await pool.query(
      `INSERT INTO approvals (
         req_code, title, category, requested_by, requested_by_id, requested_by_role,
         priority, status, details, project_id, project_code, project_name,
         application_url, application_github_link
       )
       VALUES ($1, $2, 'Ready for Deployment', $3, $4, $5, $6, 'Pending', $7, $8, $9, $10, $11, $12)
       RETURNING *`,
      [
        reqCode,
        `Ready for Deployment: ${proj.name} (${proj.project_code})`,
        requesterLabel,
        user.id,
        user.role,
        priority || 'High',
        cleanDetails,
        proj.id,
        proj.project_code,
        proj.name,
        proj.application_url || '',
        proj.application_github_link || ''
      ]
    );

    // Notify all active QA Leads
    const qaLeads = await pool.query(
      `SELECT id FROM users WHERE role = 'QA Lead' AND status = 'Active'`
    );
    await Promise.all(
      qaLeads.rows.map((lead) =>
        sendInAppNotification(
          lead.id,
          'Deployment Ready Request',
          `${requesterLabel} marked "${proj.name}" (${proj.project_code}) as ready for Deployment (${reqCode}).`,
          'deployment_request',
          '/admin/deployment-approval'
        )
      )
    );

    if (io) {
      io.emit('approval_created', { approval: inserted.rows[0] });
    }

    res.status(201).json({
      message: 'Deployment request sent to QA Lead Approvals & Requests module.',
      approval: inserted.rows[0]
    });
  } catch (error) {
    console.error('Error creating project deployment request:', error);
    res.status(500).json({ error: 'Failed to submit deployment request.' });
  }
});


// Admin Roles: Get all roles & permissions
app.get('/api/admin/roles', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  try {
    const result = await pool.query(
      `SELECT id, role_name, description, permissions, created_at 
       FROM roles 
       ORDER BY id ASC`
    );
    res.json(result.rows);
  } catch (error) {
    console.error('Error fetching roles:', error);
    res.status(500).json({ error: 'Failed to fetch roles from database.' });
  }
});

// Admin Roles: Create new role
app.post('/api/admin/roles', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  const { role_name, description, permissions } = req.body;

  if (!role_name) {
    return res.status(400).json({ error: 'Role name is required.' });
  }

  try {
    const existing = await pool.query('SELECT * FROM roles WHERE LOWER(role_name) = LOWER($1)', [role_name]);
    if (existing.rows.length > 0) {
      return res.status(400).json({ error: 'A role with this name already exists.' });
    }

    const perms = Array.isArray(permissions) ? permissions : [];

    const result = await pool.query(
      `INSERT INTO roles (role_name, description, permissions)
       VALUES ($1, $2, $3)
       RETURNING *`,
      [role_name, description || '', perms]
    );

    res.status(201).json({
      message: 'Role created successfully',
      role: result.rows[0]
    });
  } catch (error) {
    console.error('Error creating role:', error);
    res.status(500).json({ error: 'Failed to create role in database.' });
  }
});

// Admin Roles: Update role permissions & description
app.put(['/api/admin/roles/:id', '/api/admin/roles/by-name/:role_name'], async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  // Only Admin or Manager can modify roles
  if (user.role !== 'Admin' && user.role !== 'Super Admin' && user.role !== 'Manager') {
    return res.status(403).json({ error: 'Permission denied. Only Administrators can modify role permissions.' });
  }

  const { id, role_name } = req.params;
  const { permissions, description } = req.body;

  try {
    let targetRole;
    if (id && !isNaN(Number(id))) {
      const roleCheck = await pool.query('SELECT * FROM roles WHERE id = $1', [id]);
      if (roleCheck.rows.length === 0) return res.status(404).json({ error: 'Role not found' });
      targetRole = roleCheck.rows[0];
    } else {
      const name = role_name || id;
      const roleCheck = await pool.query('SELECT * FROM roles WHERE LOWER(role_name) = LOWER($1)', [name]);
      if (roleCheck.rows.length === 0) return res.status(404).json({ error: 'Role not found' });
      targetRole = roleCheck.rows[0];
    }

    if (user.role === 'Manager' && (targetRole.role_name === 'Admin' || targetRole.role_name === 'Manager')) {
      return res.status(403).json({ error: 'Managers cannot modify Admin or Manager role permissions. Contact System Administrator.' });
    }

    const perms = Array.isArray(permissions) ? permissions : targetRole.permissions;
    const desc = description !== undefined ? description : targetRole.description;

    const updated = await pool.query(
      `UPDATE roles SET permissions = $1, description = $2 WHERE id = $3 RETURNING *`,
      [perms, desc, targetRole.id]
    );

    res.json({
      message: `${targetRole.role_name} role permissions updated successfully`,
      role: updated.rows[0]
    });
  } catch (error) {
    console.error('Error updating role:', error);
    res.status(500).json({ error: 'Failed to update role permissions' });
  }
});

const generateTicketCode = async () => {
  const today = new Date();
  const prefix = `TCK-${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, '0')}`;

  const result = await pool.query(
    `SELECT COALESCE(MAX(CAST(SPLIT_PART(ticket_code, '-', 3) AS INTEGER)), 0) + 1 AS next_number
     FROM tickets
     WHERE ticket_code LIKE $1`,
    [`${prefix}-%`]
  );

  const number = Number(result.rows[0]?.next_number ?? 1);
  return `${prefix}-${String(number).padStart(4, '0')}`;
};

// Admin Tickets: Get all tickets (Role-filtered)
app.get('/api/admin/tickets', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  const { project_id, status } = req.query;

  try {
    let query = `
      SELECT t.*, 
             p.id as matched_project_id,
             p.project_code as matched_project_code,
             p.name as project_name,
             p.lead_name as project_lead_name,
             p.project_lead_id,
             p.department as project_department,
             p.status as project_status,
             p.folder_color as project_folder_color
      FROM tickets t
      LEFT JOIN projects p ON p.id = t.project_id OR (t.project_id IS NULL AND LOWER(p.project_code) = LOWER(t.project_code))
      WHERE 1=1
    `;
    const params = [];

    if (user.role === 'Developer') {
      params.push(user.id);
      params.push(user.full_name || '');
      params.push(user.email || '');
      query += ` AND (
        t.assigned_developer_id = $1 
        OR LOWER(t.assigned_to) = LOWER($2) 
        OR LOWER(t.assigned_to) = LOWER($3)
        OR COALESCE(t.project_id, p.id) IN (
          SELECT project_id FROM project_developer_assignments WHERE developer_id = $1 AND status = 'Active'
        )
      )`;
    } else if (user.role === 'Project Lead') {
      params.push(user.id);
      params.push(user.full_name || '');
      query += ` AND (
        p.project_lead_id = $1 
        OR LOWER(p.lead_name) = LOWER($2)
        OR COALESCE(t.project_id, p.id) IN (
          SELECT project_id FROM project_lead_assignments WHERE project_lead_id = $1
        )
      )`;
    }

    if (project_id) {
      params.push(project_id);
      query += ` AND COALESCE(t.project_id, p.id) = $${params.length}`;
    }

    if (status) {
      params.push(status);
      query += ` AND t.status = $${params.length}`;
    }

    query += ` ORDER BY t.id DESC`;

    const result = await pool.query(query, params);
    res.json(result.rows.map((row) => {
      const { matched_project_id, matched_project_code, ...ticketRow } = row;
      let atts = [];
      try {
        atts = typeof ticketRow.attachments === 'string' ? JSON.parse(ticketRow.attachments) : (ticketRow.attachments || []);
      } catch (e) { atts = []; }
      let resAtts = [];
      try {
        resAtts = typeof ticketRow.resolution_attachments === 'string' ? JSON.parse(ticketRow.resolution_attachments) : (ticketRow.resolution_attachments || []);
      } catch (e) { resAtts = []; }
      return {
        ...ticketRow,
        project_id: ticketRow.project_id || matched_project_id || null,
        project_code: ticketRow.project_code || matched_project_code || 'General',
        attachments: Array.isArray(atts) ? atts : [],
        resolution_attachments: Array.isArray(resAtts) ? resAtts : []
      };
    }));
  } catch (error) {
    console.error('Error fetching tickets:', error);
    res.status(500).json({ error: 'Failed to fetch tickets from database.' });
  }
});

// Admin Tickets: Create new ticket
app.post('/api/admin/tickets', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  const { title, description, project_id, project_code, assigned_to, priority, severity, type, status, reporter, attachments } = req.body;

  if (!title || !title.trim()) {
    return res.status(400).json({ error: 'Ticket title is required.' });
  }

  try {
    const ticket_code = await generateTicketCode();
    const rawAttachments = Array.isArray(attachments) ? attachments : [];
    const safeAttachments = rawAttachments
      .map((item) => {
        if (typeof item === 'string') {
          return saveBase64Media(item, 'ticket-attachment.png') || item;
        }
        if (item && typeof item === 'object' && item.url) {
          const persistedUrl = saveBase64Media(item.url, item.name || 'ticket-attachment.png') || item.url;
          const mediaType =
            item.mediaType ||
            (item.type?.startsWith('video/') || /\.(mp4|webm|ogg|mov|m4v|avi|mkv)$/i.test(persistedUrl) ? 'video' : 'image');
          return {
            ...item,
            url: persistedUrl,
            mediaType
          };
        }
        return null;
      })
      .filter(Boolean);

    // Resolve matching project record so ticket always links to its project folder
    let matchedProject = null;
    if (project_id) {
      const pRes = await pool.query(
        'SELECT id, project_code, name, lead_name, project_lead_id, department, status, folder_color FROM projects WHERE id = $1 LIMIT 1',
        [project_id]
      );
      matchedProject = pRes.rows[0] || null;
    } else if (project_code) {
      const pRes = await pool.query(
        'SELECT id, project_code, name, lead_name, project_lead_id, department, status, folder_color FROM projects WHERE LOWER(project_code) = LOWER($1) LIMIT 1',
        [String(project_code).trim()]
      );
      matchedProject = pRes.rows[0] || null;
    }

    // Resolve optional assigned user id/email when matched
    let assignedUser = null;
    if (assigned_to && !['Unassigned', 'Project Team'].includes(String(assigned_to).trim())) {
      const uRes = await pool.query(
        'SELECT id, full_name, email FROM users WHERE LOWER(full_name) = LOWER($1) OR LOWER(email) = LOWER($1) LIMIT 1',
        [String(assigned_to).trim()]
      );
      assignedUser = uRes.rows[0] || null;
    }

    const reporterName = reporter || user.full_name || user.email || 'Admin User';
    const resolvedProjectId = matchedProject ? matchedProject.id : null;
    const resolvedProjectCode = matchedProject ? matchedProject.project_code : (project_code || 'General');

    const result = await pool.query(
      `INSERT INTO tickets (
         ticket_code, title, description, project_id, project_code,
         assigned_to, assigned_developer_id, assigned_developer_name, assigned_developer_email,
         priority, severity, type, status, reporter, raised_by, raised_by_id, raised_at, attachments
       )
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $14, $15, CURRENT_TIMESTAMP, $16)
       RETURNING *`,
      [
        ticket_code,
        title.trim(),
        description || '',
        resolvedProjectId,
        resolvedProjectCode,
        assignedUser ? assignedUser.full_name : (assigned_to || 'Unassigned'),
        assignedUser ? assignedUser.id : null,
        assignedUser ? assignedUser.full_name : null,
        assignedUser ? assignedUser.email : null,
        priority || severity || 'Medium',
        severity || priority || 'Medium',
        type || 'Bug',
        status || 'Open',
        reporterName,
        user.id,
        JSON.stringify(safeAttachments)
      ]
    );

    const newTicket = {
      ...result.rows[0],
      project_name: matchedProject ? matchedProject.name : null,
      project_lead_name: matchedProject ? matchedProject.lead_name : null,
      project_lead_id: matchedProject ? matchedProject.project_lead_id : null,
      project_department: matchedProject ? matchedProject.department : null,
      project_status: matchedProject ? matchedProject.status : null,
      project_folder_color: matchedProject ? matchedProject.folder_color : null,
      attachments: Array.isArray(result.rows[0].attachments) ? result.rows[0].attachments : []
    };

    res.status(201).json({
      message: 'Ticket created successfully',
      ticket: newTicket
    });
  } catch (error) {
    console.error('Error creating ticket:', error);
    res.status(500).json({ error: 'Failed to create ticket in database.' });
  }
});

// Admin Tickets: Update ticket status
app.put('/api/admin/tickets/:id/status', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  const { status } = req.body;
  if (status === 'Resolved') {
    return res.status(403).json({
      error: 'Defect tickets can only be resolved by the Development team via the mandatory defect resolution workflow.'
    });
  }

  const allowedStatuses = ['Open', 'In Progress', 'Closed'];
  if (!allowedStatuses.includes(status)) {
    return res.status(400).json({ error: 'Choose a valid ticket status.' });
  }

  try {
    const result = await pool.query(
      `UPDATE tickets
       SET status = $1
       WHERE id = $2
       RETURNING id, ticket_code, title, description, project_code, assigned_to, priority, type, status, reporter, attachments, created_at`,
      [status, req.params.id]
    );

    if (result.rows.length === 0) {
      return res.status(404).json({ error: 'Ticket not found.' });
    }

    res.json({
      message: 'Ticket status updated successfully.',
      ticket: {
        ...result.rows[0],
        attachments: Array.isArray(result.rows[0].attachments) ? result.rows[0].attachments : []
      }
    });
  } catch (error) {
    console.error('Error updating ticket status:', error);
    res.status(500).json({ error: 'Failed to update ticket status.' });
  }
});

// DELETE /api/admin/tickets/:id - Delete defect ticket (QA Member only)
app.delete('/api/admin/tickets/:id', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  if (user.role !== 'QA Member') {
    return res.status(403).json({ error: 'Access denied. Only QA Members can delete bug tickets.' });
  }

  const { id } = req.params;
  try {
    const ticketRes = await pool.query('SELECT id, ticket_code, project_id FROM tickets WHERE id = $1', [id]);
    if (ticketRes.rows.length === 0) {
      return res.status(404).json({ error: 'Ticket not found.' });
    }
    const ticket = ticketRes.rows[0];

    // Delete ticket (ticket_history is CASCADE deleted via FK)
    await pool.query('DELETE FROM tickets WHERE id = $1', [id]);

    // Recalculate project tickets_count if project_id exists
    if (ticket.project_id) {
      await pool.query(
        `UPDATE projects
         SET tickets_count = (SELECT COUNT(*) FROM tickets WHERE project_id = $1)
         WHERE id = $1`,
        [ticket.project_id]
      );
    }

    if (io) {
      io.emit('ticket_deleted', { id: Number(id), ticket_code: ticket.ticket_code });
    }

    res.json({ message: 'Bug ticket deleted successfully.', deletedId: id });
  } catch (error) {
    console.error('Error deleting bug ticket:', error);
    res.status(500).json({ error: 'Failed to delete bug ticket.' });
  }
});

// Admin Approvals: Get all approval requests
app.get('/api/admin/approvals', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  try {
    const result = await pool.query(
      `SELECT id, req_code, title, category, requested_by, requested_by_id, requested_by_role,
              priority, status, details, project_id, project_code, project_name,
              application_url, application_github_link, reviewed_by, reviewed_at, review_notes, created_at 
       FROM approvals 
       ORDER BY id DESC`
    );
    res.json(result.rows);
  } catch (error) {
    console.error('Error fetching approvals:', error);
    res.status(500).json({ error: 'Failed to fetch approvals from database.' });
  }
});

// Admin Approvals: Preview next auto-generated request code
app.get('/api/admin/approvals/next-code', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    const reqCode = await generateNextApprovalReqCode();
    res.json({ req_code: reqCode });
  } catch (error) {
    console.error('Error generating next approval code:', error);
    res.status(500).json({ error: 'Failed to generate next request code.' });
  }
});

// Admin Approvals: Create new approval request
app.post('/api/admin/approvals', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  if (user.role === 'QA Lead') {
    return res.status(403).json({ error: 'Access denied. QA Lead cannot create requests here.' });
  }

  const { title, project_name, category, priority, status, details } = req.body || {};
  const cleanProjectName = (project_name || title || '').trim();

  if (!cleanProjectName) {
    return res.status(400).json({ error: 'Project Name is required.' });
  }

  try {
    const reqCode = await generateNextApprovalReqCode();
    const requesterLabel = `${user.full_name || user.email} (${user.role})`;
    const cleanCategory = (category || '').trim() || 'Start Testing';
    const cleanDetails = (details || '').trim();

    const result = await pool.query(
      `INSERT INTO approvals (
         req_code, title, category, requested_by, requested_by_id, requested_by_role,
         priority, status, details, project_name
       )
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
       RETURNING *`,
      [
        reqCode,
        cleanProjectName,
        cleanCategory,
        requesterLabel,
        user.id,
        user.role,
        priority || 'Medium',
        status || 'Pending',
        cleanDetails,
        cleanProjectName
      ]
    );

    if (io) {
      io.emit('approval_created', { approval: result.rows[0] });
    }

    res.status(201).json({
      message: 'Approval request created successfully',
      approval: result.rows[0]
    });
  } catch (error) {
    console.error('Error creating approval request:', error);
    res.status(500).json({ error: 'Failed to create approval request in database.' });
  }
});

// Admin Approvals: Approve or Reject a request (QA Lead & Manager)
app.put('/api/admin/approvals/:id/status', async (req, res) => {
  const user = await getUserFromReq(req);
  if (!user) return res.status(401).json({ error: 'Authentication required' });

  if (!['QA Lead', 'Manager', 'Super Admin', 'Admin'].includes(user.role)) {
    return res.status(403).json({ error: 'Access denied. Only QA Lead and Manager can approve or reject requests.' });
  }

  const { status, review_notes = '' } = req.body || {};
  if (!['Approved', 'Rejected'].includes(status)) {
    return res.status(400).json({ error: 'Status must be Approved or Rejected.' });
  }

  try {
    const reviewerLabel = `${user.full_name || user.email} (${user.role})`;
    const updated = await pool.query(
      `UPDATE approvals
       SET status = $1,
           reviewed_by = $2,
           reviewed_at = CURRENT_TIMESTAMP,
           review_notes = $3
       WHERE id = $4
       RETURNING *`,
      [status, reviewerLabel, (review_notes || '').trim(), req.params.id]
    );

    if (updated.rows.length === 0) {
      return res.status(404).json({ error: 'Approval request not found.' });
    }

    const row = updated.rows[0];
    if (row.requested_by_id) {
      const notesSuffix = (review_notes || '').trim() ? ` Note: ${(review_notes || '').trim()}` : '';
      await sendInAppNotification(
        row.requested_by_id,
        `Request ${status}: ${row.req_code}`,
        `${reviewerLabel} ${status.toLowerCase()} "${row.title}".${notesSuffix}`,
        status === 'Approved' ? 'approval_approved' : 'approval_rejected',
        row.project_id ? `/admin/projects/${row.project_id}` : '/admin/approvals'
      );
    }

    if (io) {
      io.emit('approval_updated', { approval: row });
    }

    res.json({
      message: `Request ${status.toLowerCase()} successfully.`,
      approval: row
    });
  } catch (error) {
    console.error('Error updating approval status:', error);
    res.status(500).json({ error: 'Failed to update approval request status.' });
  }
});

// Admin Deployments: Get all deployment requests
app.get('/api/admin/deployments', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  try {
    const result = await pool.query(
      `SELECT id, deploy_code, service_name, environment, version, requested_by, status, release_notes, created_at 
       FROM deployments 
       ORDER BY id DESC`
    );
    res.json(result.rows);
  } catch (error) {
    console.error('Error fetching deployments:', error);
    res.status(500).json({ error: 'Failed to fetch deployments from database.' });
  }
});

// Admin Deployments: Create new deployment request
app.post('/api/admin/deployments', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  const { deploy_code, service_name, environment, version, requested_by, status, release_notes } = req.body;

  if (!deploy_code || !service_name || !version) {
    return res.status(400).json({ error: 'Deployment Code, Service Name, and Version are required.' });
  }

  try {
    const existing = await pool.query('SELECT * FROM deployments WHERE deploy_code = $1', [deploy_code]);
    if (existing.rows.length > 0) {
      return res.status(400).json({ error: 'A deployment with this Code already exists.' });
    }

    const result = await pool.query(
      `INSERT INTO deployments (deploy_code, service_name, environment, version, requested_by, status, release_notes)
       VALUES ($1, $2, $3, $4, $5, $6, $7)
       RETURNING *`,
      [
        deploy_code,
        service_name,
        environment || 'Staging',
        version,
        requested_by || 'Admin User',
        status || 'Pending Review',
        release_notes || ''
      ]
    );

    res.status(201).json({
      message: 'Deployment request created successfully',
      deployment: result.rows[0]
    });
  } catch (error) {
    console.error('Error creating deployment:', error);
    res.status(500).json({ error: 'Failed to create deployment in database.' });
  }
});

// Admin Reports Analytics summary
app.get('/api/admin/reports-summary', async (req, res) => {
  const authorization = req.headers.authorization;
  if (!authorization?.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Authentication required' });
  }

  try {
    jwt.verify(authorization.slice('Bearer '.length), JWT_SECRET);
  } catch (error) {
    return res.status(401).json({ error: 'Invalid or expired token' });
  }

  try {
    const [ticketsByPriority, ticketsByType, ticketsByStatus, projectsByStatus] = await Promise.all([
      pool.query(`SELECT priority, COUNT(*) as count FROM tickets GROUP BY priority`),
      pool.query(`SELECT type, COUNT(*) as count FROM tickets GROUP BY type`),
      pool.query(`SELECT status, COUNT(*) as count FROM tickets GROUP BY status`),
      pool.query(`SELECT status, COUNT(*) as count FROM projects GROUP BY status`)
    ]);

    res.json({
      ticketsByPriority: ticketsByPriority.rows,
      ticketsByType: ticketsByType.rows,
      ticketsByStatus: ticketsByStatus.rows,
      projectsByStatus: projectsByStatus.rows
    });
  } catch (error) {
    console.error('Error fetching reports summary:', error);
    res.status(500).json({ error: 'Failed to generate report summaries.' });
  }
});

// Register Project Lead Management, Developer Assignment & Bug Ticket Automation Routes
registerWorkflowRoutes(app, io);

// ==========================================
// REAL-TIME COLLABORATIVE WEBSOCKET (SOCKET.IO)
// ==========================================
// Tracks active viewers: Map<roomId, Map<socketId, userInfo>>
const roomViewers = new Map();

io.on('connection', (socket) => {
  let currentRoom = null;
  let currentUser = null;

  socket.on('join_user_room', ({ userId } = {}) => {
    const numericId = Number(userId);
    if (Number.isInteger(numericId) && numericId > 0) {
      socket.join(`user_${numericId}`);
    }
  });

  socket.on('leave_user_room', ({ userId } = {}) => {
    const numericId = Number(userId);
    if (Number.isInteger(numericId) && numericId > 0) {
      socket.leave(`user_${numericId}`);
    }
  });

  const getUniqueSheetViewers = (roomMap) => {
    if (!roomMap) return [];
    const uniqueByUser = new Map();
    for (const [sockId, viewer] of roomMap.entries()) {
      if (!io.sockets.sockets.has(sockId)) {
        roomMap.delete(sockId);
        continue;
      }
      const userKey = viewer?.id != null
        ? `id:${String(viewer.id).trim().toLowerCase()}`
        : viewer?.email
        ? `email:${String(viewer.email).trim().toLowerCase()}`
        : `name:${String(viewer?.name || sockId).trim().toLowerCase()}|${String(viewer?.role || '').trim().toLowerCase()}`;
      if (!uniqueByUser.has(userKey)) {
        uniqueByUser.set(userKey, viewer);
      }
    }
    return Array.from(uniqueByUser.values());
  };

  // 1. Join Sheet Room
  socket.on('join_sheet_room', ({ projectId, sheetId, user } = {}) => {
    if (!projectId) return;
    const roomId = `project_sheet_${projectId}`;
    currentRoom = roomId;
    currentUser = user || { id: socket.id, name: 'Team Member', role: 'Viewer' };

    socket.join(roomId);

    if (!roomViewers.has(roomId)) {
      roomViewers.set(roomId, new Map());
    }
    roomViewers.get(roomId).set(socket.id, currentUser);

    const viewersList = getUniqueSheetViewers(roomViewers.get(roomId));
    io.to(roomId).emit('sheet_presence_updated', {
      roomId,
      viewers: viewersList
    });
  });

  // 2. Leave Sheet Room
  socket.on('leave_sheet_room', ({ projectId } = {}) => {
    if (!projectId) return;
    const roomId = `project_sheet_${projectId}`;
    socket.leave(roomId);
    if (roomViewers.has(roomId)) {
      roomViewers.get(roomId).delete(socket.id);
      const viewersList = getUniqueSheetViewers(roomViewers.get(roomId));
      io.to(roomId).emit('sheet_presence_updated', {
        roomId,
        viewers: viewersList
      });
    }
  });

  // 3. Live Instant Cell Edit Broadcast
  socket.on('sheet_cell_edited', (data = {}) => {
    const { projectId, sheetId, rowIndex, colId, value, user } = data;
    if (!projectId) return;
    const roomId = `project_sheet_${projectId}`;
    socket.to(roomId).emit('sheet_cell_updated', {
      sheetId,
      rowIndex,
      colId,
      value,
      user
    });
  });

  // 4. Live Full Sheet Data Sync (e.g. after adding rows, columns, or bulk changes)
  socket.on('sheet_data_synced', (data = {}) => {
    const { projectId, sheetId, sheets, updatedBy } = data;
    if (!projectId) return;
    const roomId = `project_sheet_${projectId}`;
    socket.to(roomId).emit('sheet_data_synced', {
      sheetId,
      sheets,
      updatedBy
    });
  });

  // 5. Live Cell Focus / Selection (Shows colored border indicating someone is on that cell)
  socket.on('sheet_cell_focused', (data = {}) => {
    const { projectId, sheetId, rowIndex, colId, user } = data;
    if (!projectId) return;
    const roomId = `project_sheet_${projectId}`;
    socket.to(roomId).emit('sheet_cell_focused', {
      sheetId,
      rowIndex,
      colId,
      user,
      socketId: socket.id
    });
  });

  // 6. Ticket Modal Room & Developer Lock / Intimation
  socket.on('join_ticket_room', ({ ticketId } = {}) => {
    if (!ticketId) return;
    const ticketRoom = `ticket_${ticketId}`;
    socket.join(ticketRoom);
  });

  socket.on('leave_ticket_room', ({ ticketId } = {}) => {
    if (!ticketId) return;
    socket.leave(`ticket_${ticketId}`);
  });

  socket.on('ticket_resolving_claim', (data = {}) => {
    const { ticketId, user } = data;
    if (!ticketId) return;
    io.emit('ticket_lock_changed', {
      ticketId,
      locked_by: user?.name,
      locked_by_id: user?.id,
      locked_at: new Date().toISOString()
    });
  });

  socket.on('ticket_resolving_release', (data = {}) => {
    const { ticketId } = data;
    if (!ticketId) return;
    io.emit('ticket_lock_changed', {
      ticketId,
      locked_by: null,
      locked_by_id: null
    });
  });

  socket.on('ticket_resolving_typing', (data = {}) => {
    const { ticketId, user, field } = data;
    if (!ticketId) return;
    socket.to(`ticket_${ticketId}`).emit('ticket_resolving_typing', {
      ticketId,
      user,
      field
    });
  });

  // 7. Handle Disconnect
  socket.on('disconnect', () => {
    if (currentRoom && roomViewers.has(currentRoom)) {
      roomViewers.get(currentRoom).delete(socket.id);
      const viewersList = getUniqueSheetViewers(roomViewers.get(currentRoom));
      io.to(currentRoom).emit('sheet_presence_updated', {
        roomId: currentRoom,
        viewers: viewersList
      });
      if (roomViewers.get(currentRoom).size === 0) {
        roomViewers.delete(currentRoom);
      }
    }
  });
});

// Structured JSON 404 handler for any unmatched /api/* route
app.use('/api', (req, res) => {
  res.status(404).json({
    error: `API endpoint not found: ${req.method} ${req.originalUrl}`
  });
});

httpServer.listen(PORT, async () => {
  await initDatabase();
  console.log(`Server is running with Socket.IO on http://localhost:${PORT}`);
});
