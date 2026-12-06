const express = require('express');
const router = express.Router();
const cors = require('cors');
const defaultPool = require('../config/db');
const db = defaultPool; // For background startup / fallback
const DatabaseConnectionManager = require('../services/DatabaseConnectionManager');
const jwt = require('jsonwebtoken');
const path = require('path');
const fs = require('fs').promises;
const multer = require('multer');
const { v4: uuidv4 } = require('uuid');
const { getEndpointPath, API_ENDPOINTS } = require('../config/api.config');
require('dotenv').config();

// Helper function to resolve database pool based on branch code
const getPool = async (req) => {
  if (req && req.branchPool) return req.branchPool;
  let branchCode = req?.headers?.['x-branch-code'] || req?.headers?.['X-Branch-Code'] || req?.headers?.['branchcode'] || req?.query?.branchCode;
  if (!branchCode && req?.headers?.authorization) {
    try {
      const token = req.headers.authorization.replace('Bearer ', '');
      const decoded = jwt.decode(token);
      if (decoded && (decoded.branchCode || decoded.branch_code)) {
        branchCode = decoded.branchCode || decoded.branch_code;
      }
    } catch (e) {}
  }
  if (!branchCode && req?.headers?.host) {
    const host = req.headers.host.toLowerCase();
    if (host.includes('bilal')) {
      branchCode = 'BILAL';
    }
  }
  if (branchCode) {
    try {
      const dbManager = DatabaseConnectionManager.getInstance ? DatabaseConnectionManager.getInstance() : DatabaseConnectionManager;
      if (dbManager && typeof dbManager.getPool === 'function') {
        const branchPool = await dbManager.getPool(branchCode.toUpperCase());
        if (branchPool) {
          return branchPool;
        }
      }
    } catch (e) {
      console.warn(`[StudentRoutes getPool] Could not get pool for branch "${branchCode}":`, e.message);
    }
  }
  return defaultPool;
};

// Security middleware
const { authorizeRoles } = require('../middleware/auth');
const { authenticateWithBranch, validateBranchCode } = require('../middleware/branchAuth');
const { sanitizeInputs } = require('../middleware/inputValidation');
const { multerFileFilter } = require('../middleware/fileValidation');
const { uploadLimiter } = require('../middleware/rateLimiter');

// Enable CORS for all routes in this router
router.use(cors({
  origin: process.env.NODE_ENV === 'production' 
    ? process.env.FRONTEND_URL 
    : 'http://localhost:5173',
  methods: ['GET', 'POST', 'PUT', 'DELETE', 'OPTIONS'],
  allowedHeaders: ['Content-Type', 'Authorization'],
}));

// Apply input sanitization
router.use(sanitizeInputs);

// Unpaid rule: a hidden student cannot use any student API (results, profile,
// attendance...). Runs on every request so a reason that expires mid-session
// cuts access immediately, not only at the next login.
router.use(async (req, res, next) => {
  try {
    if (req.path === '/login') return next();
    const ident = {
      name: req.user?.student_name || req.user?.name || req.body?.studentName || req.query?.studentName,
      schoolId: req.user?.school_id || req.body?.schoolId || req.query?.schoolId || req.query?.studentId,
    };
    if (!ident.name && !ident.schoolId) return next();
    const pool = await getPool(req);
    const hidden = await require('../services/unpaidHide').isHidden(
      pool,
      req.headers['x-branch-code'] || '',
      ident
    );
    if (hidden) {
      return res.status(403).json({
        error: 'Monthly fee not paid',
        message: 'You have to pay the monthly fee to use your account. Please contact the school.',
      });
    }
  } catch (_) { /* never break the endpoint because of the rule */ }
  next();
});

// Configure multer for file uploads - support multiple file types
const storage = multer.diskStorage({
  destination: (req, file, cb) => cb(null, 'Uploads/'),
  filename: (req, file, cb) => {
    const uniqueSuffix = Date.now() + '-' + Math.round(Math.random() * 1E9);
    const ext = path.extname(file.originalname);
    cb(null, uniqueSuffix + ext);
  }
});

// Use the centralized file filter from security middleware
const fileFilter = multerFileFilter;

// Allowed MIME types for reference (actual validation in multerFileFilter)
const allowedMimes = [
  'image/jpeg', 'image/jpg', 'image/png', 'image/gif', 'image/webp',
  'application/pdf',
  'application/vnd.ms-excel',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'text/plain'
];

const upload = multer({ 
  storage, 
  fileFilter,
  limits: {
    fileSize: 10 * 1024 * 1024 // 10MB limit
  }
});

// Ensure global_machine_ids table exists
const initGlobalMachineIds = async () => {
  try {
    await db.query('CREATE SCHEMA IF NOT EXISTS school_schema_points');
    await db.query(`
      CREATE TABLE IF NOT EXISTS school_schema_points.global_machine_ids (
        smachine_id VARCHAR(50) PRIMARY KEY,
        student_name VARCHAR(255) NOT NULL,
        class_name VARCHAR(100) NOT NULL,
        school_id INTEGER,
        class_id INTEGER,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
        updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
      )
    `);
    await db.query(`
      CREATE INDEX IF NOT EXISTS idx_global_machine_ids_class
      ON school_schema_points.global_machine_ids(class_name)
    `);
  } catch (e) {
    console.error('global_machine_ids init error:', e.message);
  }
};
initGlobalMachineIds();

// Get all classes
router.get('/classes', async (req, res) => {
  try {
    const pool = await getPool(req);
    const result = await pool.query('SELECT table_name FROM information_schema.tables WHERE table_schema = $1', ['classes_schema']);
    res.json(result.rows.map(row => row.table_name));
  } catch (err) {
    console.error('Error fetching classes:', err);
    res.status(500).json({ error: 'Failed to fetch classes' });
  }
});

// Get columns for a specific class
router.get('/columns/:className', async (req, res) => {
  const { className } = req.params;
  try {
    const pool = await getPool(req);
    const result = await pool.query(
      'SELECT column_name, data_type, is_nullable FROM information_schema.columns WHERE table_schema = $1 AND table_name = $2',
      ['classes_schema', className]
    );
    res.json(result.rows);
  } catch (err) {
    console.error('Error fetching columns:', err);
    res.status(500).json({ error: 'Failed to fetch columns' });
  }
});

// Get form structure including custom field metadata
router.get('/form-structure', async (req, res) => {
  try {
    const pool = await getPool(req);
    const colsRes = await pool.query(`
      SELECT column_name FROM information_schema.columns
      WHERE table_schema = 'school_schema_points' AND table_name = 'classes'
    `);
    const cols = new Set(colsRes.rows.map((r) => r.column_name));
    if (!cols.size) return res.json({ classes: [], customFields: [], classConfigs: {} });

    const select = ['class_names'];
    if (cols.has('custom_fields')) select.push('custom_fields');
    if (cols.has('class_configs')) select.push('class_configs');

    const result = await pool.query(
      `SELECT ${select.join(', ')} FROM school_schema_points.classes WHERE id = 1`
    );
    const row = result.rows[0] || {};

    let customFields = row.custom_fields;
    if (typeof customFields === 'string') {
      try { customFields = JSON.parse(customFields); } catch { customFields = []; }
    }
    let classConfigs = row.class_configs;
    if (typeof classConfigs === 'string') {
      try { classConfigs = JSON.parse(classConfigs); } catch { classConfigs = {}; }
    }

    res.json({
      classes: Array.isArray(row.class_names) ? row.class_names : [],
      customFields: Array.isArray(customFields) ? customFields : [],
      classConfigs: classConfigs && typeof classConfigs === 'object' ? classConfigs : {},
    });
  } catch (err) {
    console.error('Error fetching form structure:', err);
    return res.json({ classes: [], customFields: [], classConfigs: {} });
  }
});

// Search for guardian by phone
router.get('/search-guardian/:phone', async (req, res) => {
  const { phone } = req.params;
  try {
    const pool = await getPool(req);
    const tables = (await pool.query('SELECT table_name FROM information_schema.tables WHERE table_schema = $1', ['classes_schema'])).rows.map(row => row.table_name);
    console.log(`Searching for guardian with phone: ${phone} across tables: ${tables.join(', ')}`);
    for (const table of tables) {
      // Check if is_active column exists
      const columnCheck = await pool.query(`
        SELECT column_name 
        FROM information_schema.columns 
        WHERE table_schema = 'classes_schema' 
          AND table_name = $1 
          AND column_name = 'is_active'
      `, [table]);
      
      const hasIsActive = columnCheck.rows.length > 0;
      const whereClause = hasIsActive ? 'AND (is_active = TRUE OR is_active IS NULL)' : '';
      
      const result = await pool.query(
        `SELECT guardian_name, guardian_username, guardian_password FROM classes_schema."${table}" WHERE guardian_phone = $1 ${whereClause} LIMIT 1`,
        [phone]
      );
      if (result.rows.length > 0) {
        console.log(`Guardian found in table ${table}:`, result.rows[0]);
        return res.json({
          guardian_name: result.rows[0].guardian_name,
          guardian_username: result.rows[0].guardian_username,
          guardian_password: result.rows[0].guardian_password
        });
      }
    }
    console.log(`No guardian found for phone: ${phone}`);
    res.status(404).json({ error: 'Guardian not found for the provided phone number' });
  } catch (err) {
    console.error('Error searching guardian:', err);
    res.status(500).json({ error: 'Failed to search guardian', details: err.message });
  }
});

// Create form structure - FIXED JSON SERIALIZATION
router.post('/create-form', async (req, res) => {
  const { classCount, classes, customFields } = req.body;
  
  // Validate input
  if (!classes || !Array.isArray(classes) || classes.length === 0) {
    return res.status(400).json({ error: 'Classes array is required and cannot be empty' });
  }

  const pool = await getPool(req);
  const client = await pool.connect();
  
  try {
    await client.query('BEGIN');

    // Drop and recreate schema
    await client.query('DROP SCHEMA IF EXISTS classes_schema CASCADE');
    await client.query('CREATE SCHEMA classes_schema');
    
    // Create tables for each class
    for (const className of classes) {
      // Basic columns that every table should have
      const baseColumns = [
        'id SERIAL PRIMARY KEY',
        'school_id INTEGER',
        'class_id INTEGER',
        'image_student VARCHAR(255)',
        'student_name VARCHAR(255) NOT NULL',
        'smachine_id VARCHAR(50) UNIQUE',
        'age INTEGER NOT NULL',
        'gender VARCHAR(50) NOT NULL',
        'class VARCHAR(50) NOT NULL',
        'username VARCHAR(255)',
        'password VARCHAR(255)',
        'guardian_name VARCHAR(255) NOT NULL',
        'guardian_phone VARCHAR(20) NOT NULL',
        'guardian_relation VARCHAR(50) NOT NULL',
        'guardian_username VARCHAR(255)',
        'guardian_password VARCHAR(255)',
        // Finance-related columns (required for monthly payment tracking)
        'is_active BOOLEAN DEFAULT TRUE',
        'is_free BOOLEAN DEFAULT FALSE',
        'exemption_type VARCHAR(50)',
        'exemption_reason TEXT'
      ];
      
      // Add custom fields
      const customColumns = [];
      if (customFields && Array.isArray(customFields)) {
        customFields.forEach(field => {
          if (!field.name || !field.type) {
            throw new Error('Invalid custom field: name and type are required');
          }
          
          let columnType;
          switch (field.type) {
            case 'number':
              columnType = 'INTEGER';
              break;
            case 'date':
              columnType = 'DATE';
              break;
            case 'checkbox':
              columnType = 'BOOLEAN';
              break;
            case 'textarea':
            case 'multi-select':
              columnType = 'TEXT';
              break;
            case 'select':
            case 'upload':
            case 'text':
            default:
              columnType = 'VARCHAR(255)';
          }
          
          const notNull = field.required ? ' NOT NULL' : '';
          customColumns.push(`${field.name} ${columnType}${notNull}`);
        });
      }
      
      // Combine all columns
      const allColumns = [...baseColumns, ...customColumns];
      const createTableSQL = `CREATE TABLE classes_schema."${className}" (${allColumns.join(', ')})`;
      
      console.log(`Creating table: ${createTableSQL}`);
      await client.query(createTableSQL);
    }

    // Ensure school_schema_points schema exists
    await client.query('CREATE SCHEMA IF NOT EXISTS school_schema_points');
    
    // Create global ID tracking table
    await client.query(`
      CREATE TABLE IF NOT EXISTS school_schema_points.global_id_tracker (
        id SERIAL PRIMARY KEY,
        last_school_id INTEGER DEFAULT 0,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
        updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
      )
    `);
    
    // Initialize global ID tracker if empty
    const trackerCheck = await client.query('SELECT COUNT(*) FROM school_schema_points.global_id_tracker');
    if (parseInt(trackerCheck.rows[0].count) === 0) {
      await client.query('INSERT INTO school_schema_points.global_id_tracker (last_school_id) VALUES (0)');
    }
    
    // Drop and recreate the classes table with proper JSONB handling
    await client.query('DROP TABLE IF EXISTS school_schema_points.classes');
    await client.query(`
      CREATE TABLE school_schema_points.classes (
        id INTEGER PRIMARY KEY, 
        class_count INTEGER NOT NULL, 
        class_names TEXT[] NOT NULL,
        custom_fields JSONB DEFAULT '[]'::jsonb
      )
    `);
    
    // FIX: Properly serialize customFields for JSONB
    let customFieldsForDB = null;
    if (customFields && Array.isArray(customFields) && customFields.length > 0) {
      customFieldsForDB = JSON.stringify(customFields.map(field => ({
        name: field.name,
        label: field.label,
        type: field.type,
        required: Boolean(field.required),
        options: Array.isArray(field.options) ? field.options : []
      })));
    } else {
      customFieldsForDB = JSON.stringify([]);
    }
    
    // Insert or update the form structure
    await client.query(`
      INSERT INTO school_schema_points.classes (id, class_count, class_names, custom_fields)
      VALUES (1, $1, $2, $3::jsonb)
      ON CONFLICT (id) DO UPDATE 
      SET class_count = EXCLUDED.class_count, 
          class_names = EXCLUDED.class_names, 
          custom_fields = EXCLUDED.custom_fields
    `, [classes.length, classes, customFieldsForDB]);

    await client.query('COMMIT');
    
    res.json({ 
      message: 'Form structure created successfully',
      classes,
      customFields: customFieldsForDB ? JSON.parse(customFieldsForDB) : []
    });
    
  } catch (err) {
    await client.query('ROLLBACK');
    console.error('Error creating form:', err);
    res.status(500).json({ error: 'Failed to create form', details: err.message });
  } finally {
    client.release();
  }
});

// Fix constraints for existing tables
router.post('/fix-constraints', async (req, res) => {
  try {
    const pool = await getPool(req);
    const tables = (await pool.query('SELECT table_name FROM information_schema.tables WHERE table_schema = $1', ['classes_schema'])).rows.map(row => row.table_name);
    
    for (const table of tables) {
      const constraints = await pool.query(`
        SELECT conname 
        FROM pg_constraint 
        WHERE conrelid = (
          SELECT oid FROM pg_class WHERE relname = $1
        ) AND contype = 'u'
      `, [table]);
      
      for (const constraint of constraints.rows) {
        await pool.query(`ALTER TABLE classes_schema."${table}" DROP CONSTRAINT IF EXISTS "${constraint.conname}"`);
      }
    }
    
    res.json({ message: 'Constraints fixed successfully' });
  } catch (err) {
    console.error('Error fixing constraints:', err);
    res.status(500).json({ error: 'Failed to fix constraints', details: err.message });
  }
});

// Delete form structure
router.delete('/delete-form', async (req, res) => {
  const pool = await getPool(req);
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    
    await client.query('DROP SCHEMA IF EXISTS classes_schema CASCADE');
    
    // Also clear the form structure data
    await client.query('DELETE FROM school_schema_points.classes WHERE id = 1');
    
    await client.query('COMMIT');
    res.json({ message: 'Form structure deleted successfully' });
  } catch (err) {
    await client.query('ROLLBACK');
    console.error('Error deleting form:', err);
    res.status(500).json({ error: 'Failed to delete form', details: err.message });
  } finally {
    client.release();
  }
});

// Initialize global ID tracker (can be called separately to fix the missing table issue)
router.post('/init-global-tracker', async (req, res) => {
  const pool = await getPool(req);
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    
    // Ensure schema exists
    await client.query('CREATE SCHEMA IF NOT EXISTS school_schema_points');
    
    // Create global ID tracking table
    await client.query(`
      CREATE TABLE IF NOT EXISTS school_schema_points.global_id_tracker (
        id SERIAL PRIMARY KEY,
        last_school_id INTEGER DEFAULT 0,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
        updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
      )
    `);
    
    // Initialize if empty
    const trackerCheck = await client.query('SELECT COUNT(*) FROM school_schema_points.global_id_tracker');
    if (parseInt(trackerCheck.rows[0].count) === 0) {
      await client.query('INSERT INTO school_schema_points.global_id_tracker (last_school_id) VALUES (0)');
    }
    
    await client.query('COMMIT');
    
    res.json({ 
      message: 'Global ID tracker initialized successfully',
      details: 'The global_id_tracker table has been created and initialized'
    });
    
  } catch (err) {
    await client.query('ROLLBACK');
    console.error('Error initializing global tracker:', err);
    res.status(500).json({ error: 'Failed to initialize global tracker', details: err.message });
  } finally {
    client.release();
  }
});

// Add student - UPDATED WITH AUTO-TABLE CREATION AND GLOBAL ID LOGIC
router.post('/add-student', upload.any(), async (req, res) => {
  const pool = await getPool(req);
  const client = await pool.connect();
  
  try {
    await client.query('BEGIN');
    
    const formData = req.body || {};
    const files = req.files || [];
    let className = formData.class;
    
    if (!className) {
      throw new Error('Class name is required');
    }

    // Match exact class table name in classes_schema (case-insensitive)
    const classTableCheck = await client.query(
      `SELECT table_name FROM information_schema.tables 
       WHERE table_schema = 'classes_schema' AND LOWER(table_name) = LOWER($1)
       LIMIT 1`,
      [className]
    );
    if (classTableCheck.rowCount > 0) {
      className = classTableCheck.rows[0].table_name;
    }
    
    // Ensure global_id_tracker table exists (auto-create if missing)
    try {
      await client.query('CREATE SCHEMA IF NOT EXISTS school_schema_points');
      
      await client.query(`
        CREATE TABLE IF NOT EXISTS school_schema_points.global_id_tracker (
          id SERIAL PRIMARY KEY,
          last_school_id INTEGER DEFAULT 0,
          created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
          updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        )
      `);
      
      // Initialize if empty
      const trackerCheck = await client.query('SELECT COUNT(*) FROM school_schema_points.global_id_tracker');
      if (parseInt(trackerCheck.rows[0].count) === 0) {
        await client.query('INSERT INTO school_schema_points.global_id_tracker (last_school_id) VALUES (0)');
      }
    } catch (err) {
      console.error('Error ensuring global_id_tracker exists:', err);
      throw new Error('Failed to initialize global ID tracking system');
    }
    
    // Generate automatic IDs with new logic:
    // school_id: Global sequential counter across ALL classes
    // class_id: Sequential counter within each class
    
    // Step 1: Get and increment global school_id
    const globalIdResult = await client.query(`
      UPDATE school_schema_points.global_id_tracker 
      SET last_school_id = last_school_id + 1, updated_at = CURRENT_TIMESTAMP
      RETURNING last_school_id
    `);
    
    const newSchoolId = globalIdResult.rows[0].last_school_id;
    
    // Step 2: Get the maximum class_id for this specific class
    const classIdResult = await client.query(
      `SELECT COALESCE(MAX(class_id), 0) as max_class_id 
       FROM classes_schema."${className}"`
    );
    
    const newClassId = (classIdResult.rows[0].max_class_id || 0) + 1;
    
    // Generate student credentials safely
    const rawStudentName = String(formData.student_name || '').trim();
    if (!rawStudentName) {
      throw new Error('Student name is required');
    }
    const safeStudentNameForUser = rawStudentName.toLowerCase().replace(/[^a-z0-9]/g, '') || 'student';
    const studentUsername = `${safeStudentNameForUser}_${Math.floor(1000 + Math.random() * 9000)}`;
    const studentPassword = uuidv4().slice(0, 8);
    
    // Check if guardian already exists by phone number across all classes
    let guardianUsername, guardianPassword, guardianName;
    let guardianFound = false;
    
    if (formData.guardian_phone) {
      // Get all available classes
      const availableClasses = (await client.query(
        'SELECT table_name FROM information_schema.tables WHERE table_schema = $1',
        ['classes_schema']
      )).rows.map(row => row.table_name);
      
      // Search for existing guardian in all available classes
      for (const cls of availableClasses) {
        try {
          const existingGuardianQuery = `
            SELECT guardian_username, guardian_password, guardian_name 
            FROM classes_schema."${cls}" 
            WHERE guardian_phone = $1 
            LIMIT 1
          `;
          const existingGuardianResult = await client.query(existingGuardianQuery, [formData.guardian_phone]);
          
          if (existingGuardianResult.rows.length > 0) {
            // Guardian exists - reuse credentials and name
            guardianUsername = existingGuardianResult.rows[0].guardian_username;
            guardianPassword = existingGuardianResult.rows[0].guardian_password;
            guardianName = existingGuardianResult.rows[0].guardian_name;
            guardianFound = true;
            console.log(`Found existing guardian: ${guardianUsername} for phone ${formData.guardian_phone}`);
            break;
          }
        } catch (err) {
          // Skip if table doesn't have guardian columns
          continue;
        }
      }
    }
    
    if (!guardianFound) {
      // New guardian - create credentials safely
      const rawGuardianName = String(formData.guardian_name || '').trim();
      const safeGuardianNameForUser = rawGuardianName.toLowerCase().replace(/[^a-z0-9]/g, '') || 'guardian';
      guardianUsername = formData.guardian_username || `${safeGuardianNameForUser}_${Math.floor(1000 + Math.random() * 9000)}`;
      guardianPassword = formData.guardian_password || uuidv4().slice(0, 8);
      guardianName = rawGuardianName;
      console.log(`Creating new guardian: ${guardianUsername} for phone ${formData.guardian_phone}`);
    }
    
    console.log(`DEBUG: About to get columns for className = "${className}"`);
    console.log(`DEBUG: formData.class = "${formData.class}"`);
    
    // Get columns with their data types
    const columnsResult = await client.query(
      'SELECT column_name, data_type FROM information_schema.columns WHERE table_schema = $1 AND table_name = $2',
      ['classes_schema', className]
    );
    
    console.log(`DEBUG: Found ${columnsResult.rows.length} columns for table ${className}`);
    console.log(`DEBUG: Columns: ${columnsResult.rows.map(r => r.column_name).join(', ')}`);
    
    const validColumns = columnsResult.rows.map(row => row.column_name);
    
    const insertData = {
      school_id: newSchoolId,
      class_id: newClassId,
      student_name: formData.student_name,
      age: parseInt(formData.age),
      gender: formData.gender,
      class: className,
      username: studentUsername,
      password: studentPassword,
      guardian_name: formData.guardian_name,
      guardian_phone: formData.guardian_phone,
      guardian_relation: formData.guardian_relation,
      guardian_username: guardianUsername,
      guardian_password: guardianPassword
    };
    
    // V2 Enhancement: Add KG and evening class support
    if (validColumns.includes('is_kg')) {
      insertData.is_kg = formData.is_kg === 'true' || formData.is_kg === true || formData.is_kg === 'on';
    }
    
    if (validColumns.includes('is_evening_class')) {
      insertData.is_evening_class = formData.is_evening_class === 'true' || formData.is_evening_class === true || formData.is_evening_class === 'on';
    }
    
    // V2 Enhancement: Set student_type based on KG and evening class flags
    if (validColumns.includes('student_type')) {
      const isKG = insertData.is_kg || false;
      const isEvening = insertData.is_evening_class || false;
      
      if (isKG && isEvening) {
        insertData.student_type = 'kg_evening';
      } else if (isKG) {
        insertData.student_type = 'kg';
      } else if (isEvening) {
        insertData.student_type = 'evening';
      } else {
        insertData.student_type = 'regular';
      }
    }

    // Explicitly set is_active to true so newly registered students appear in student lists immediately
    if (validColumns.includes('is_active') && insertData.is_active === undefined) {
      insertData.is_active = true;
    }
    
    // Validate smachine_id uniqueness across ALL classes if provided
    if (formData.smachine_id) {
      // Check global tracker table first (most reliable)
      const globalCheck = await client.query(
        'SELECT student_name, class_name FROM school_schema_points.global_machine_ids WHERE smachine_id = $1',
        [formData.smachine_id]
      );
      
      if (globalCheck.rows.length > 0) {
        throw new Error(
          `Machine ID ${formData.smachine_id} already added. This ID is used by student "${globalCheck.rows[0].student_name}" in ${globalCheck.rows[0].class_name}.`
        );
      }
      
      // Fallback: Check all class tables (in case tracker table doesn't exist yet)
      const allClasses = (await client.query(
        'SELECT table_name FROM information_schema.tables WHERE table_schema = $1',
        ['classes_schema']
      )).rows.map(row => row.table_name);
      
      for (const cls of allClasses) {
        const existingMachineId = await client.query(
          `SELECT student_name, class FROM classes_schema."${cls}" WHERE smachine_id = $1`,
          [formData.smachine_id]
        );
        
        if (existingMachineId.rows.length > 0) {
          throw new Error(
            `Machine ID ${formData.smachine_id} already added. This ID is used by student "${existingMachineId.rows[0].student_name}" in ${existingMachineId.rows[0].class}.`
          );
        }
      }
      
      insertData.smachine_id = formData.smachine_id;
    }
    
    // Handle student image
    const imageFile = files.find(file => file.fieldname === 'image_student');
    if (imageFile) {
      insertData.image_student = `/Uploads/${imageFile.filename}`;
    }
    
    // Process custom fields based on their data types
    Object.keys(formData).forEach(key => {
      if (validColumns.includes(key) && !insertData[key]) {
        const col = columnsResult.rows.find(col => col.column_name === key);
        if (!col) return;
        
        const value = formData[key];
        
        switch (col.data_type) {
          case 'integer':
            insertData[key] = value ? parseInt(value) : null;
            break;
          case 'boolean':
            insertData[key] = value === 'true' || value === true || value === 'on';
            break;
          case 'text':
            // Handle textarea and multi-select fields
            insertData[key] = value || null;
            break;
          case 'date':
            insertData[key] = value || null;
            break;
          default:
            insertData[key] = value || null;
        }
      }
    });
    
    // Handle file uploads for custom upload fields
    files.forEach(file => {
      if (file.fieldname !== 'image_student' && validColumns.includes(file.fieldname)) {
        insertData[file.fieldname] = `/Uploads/${file.filename}`;
      }
    });
    
    const columns = Object.keys(insertData).filter(key => validColumns.includes(key));
    const values = columns.map(key => insertData[key]);
    const placeholders = columns.map((_, i) => `$${i + 1}`).join(', ');
    
    console.log(`DEBUG: className = "${className}"`);
    console.log(`DEBUG: columns = [${columns.join(', ')}]`);
    console.log(`DEBUG: placeholders = ${placeholders}`);
    
    const insertQuery = `INSERT INTO classes_schema."${className}" (${columns.join(', ')}) VALUES (${placeholders}) RETURNING *`;
    console.log(`DEBUG: Full INSERT query = ${insertQuery}`);
    const result = await client.query(insertQuery, values);
    
    // Add to global machine ID tracker if smachine_id was provided
    if (formData.smachine_id) {
      try {
        await client.query(`
          INSERT INTO school_schema_points.global_machine_ids 
          (smachine_id, student_name, class_name, school_id, class_id)
          VALUES ($1, $2, $3, $4, $5)
          ON CONFLICT (smachine_id) DO UPDATE 
          SET student_name = EXCLUDED.student_name,
              class_name = EXCLUDED.class_name,
              school_id = EXCLUDED.school_id,
              class_id = EXCLUDED.class_id,
              updated_at = CURRENT_TIMESTAMP
        `, [formData.smachine_id, formData.student_name, className, newSchoolId, newClassId]);
      } catch (err) {
        // Tracker table might not exist yet, that's okay
        console.log('Note: Global machine ID tracker not available:', err.message);
      }
    }
    
    await client.query('COMMIT');

    // ---- Auto-generate monthly invoices for the new student ----
    // Fee structures (payment settings) only generate invoices for the
    // students that exist when they are saved. Without this step a student
    // added afterwards has no invoices and shows 0.00 / PENDING forever in
    // Monthly Payments until someone runs a manual backfill.
    try {
      const { generateInvoicesForStudent } = require('../services/studentInvoiceService');
      const insertedRow = result.rows[0] || {};
      const invoiceResult = await generateInvoicesForStudent(pool, {
        className,
        schoolId: newSchoolId,
        classId: newClassId,
        studentName: rawStudentName,
        isFree: insertedRow.is_free === true,
        studentType: insertedRow.old_or_new || null,
        createdBy: req.user?.id,
      });
      if (invoiceResult.created > 0) {
        console.log(`[AddStudent] Auto-generated ${invoiceResult.created} invoices for ${rawStudentName} (${className})`);
      } else {
        console.log(`[AddStudent] No invoices generated for ${rawStudentName} (${className}):`, invoiceResult.reason || 'already invoiced');
      }
    } catch (invoiceErr) {
      console.error('[AddStudent] Auto invoice generation failed (non-blocking):', invoiceErr.message);
    }

    // ---- Send Welcome Login Credentials SMS ----
    const targetPhone = formData.guardian_phone || formData.guardian_2nd_phone;
    if (targetPhone && guardianUsername) {
      try {
        const { sendSMS } = require('../services/SMSService');
        const { getRenderedTemplate } = require('./smsRoutes');
        const branchCode = (req.branchCode || req.headers['x-branch-code'] || req.headers['branchcode'] || 'IQRA1').toUpperCase();
        const isBilal = branchCode.includes('BILAL');
        const schoolName = isBilal ? 'BILAL ACADEMY' : 'IQRA ACADEMY';
        const guardianPortalUrl = isBilal ? 'https://bilal.skoolific.com/app/guardian-login' : 'https://iqra.skoolific.com/app/guardian-login';

        const vars = {
          student_name: formData.student_name || '',
          student_username: studentUsername || '',
          student_password: studentPassword || '',
          guardian_name: formData.guardian_name || 'Waalid',
          guardian_username: guardianUsername,
          guardian_password: guardianPassword,
          school_name: schoolName,
          guardian_app_link: guardianPortalUrl,
          branch_code: branchCode
        };

        let guardianMsg = await getRenderedTemplate('guardian_welcome', vars);
        if (!guardianMsg) {
          guardianMsg = `Kusoo dhawow ${schoolName}! Waalidka sharafta leh, waad ku mahadsan tahay diwaan-gelinta ilmahaaga ${formData.student_name}. Link: ${guardianPortalUrl} | B: ${branchCode} | U: ${guardianUsername} | P: ${guardianPassword}`;
        }

        sendSMS(targetPhone, guardianMsg, null, {
          templateKey: 'guardian_welcome',
          recipientName: formData.guardian_name || formData.student_name,
          branchCode
        }).then(res => {
          if (res?.success) console.log(`✅ Welcome SMS sent to guardian of ${formData.student_name} (${targetPhone})`);
          else console.warn(`⚠️ Welcome SMS failed for guardian of ${formData.student_name}:`, res?.error);
        }).catch(err => console.warn('Welcome SMS error:', err.message));
      } catch (smsErr) {
        console.warn('Could not dispatch welcome SMS to guardian:', smsErr.message);
      }
    }

    res.json({
      message: 'Student added successfully',
      student_username: studentUsername,
      student_password: studentPassword,
      guardian_username: guardianUsername,
      guardian_password: guardianPassword,
      generated_ids: {
        school_id: newSchoolId,
        class_id: newClassId
      },
      id_explanation: {
        school_id: 'Unique across all students in all classes',
        class_id: `Unique within ${className} class only`
      }
    });
    
  } catch (err) {
    await client.query('ROLLBACK');
    console.error('Error inserting student:', err);
    
    if (err.code === '23505' && err.constraint && err.constraint.includes('guardian_username')) {
      return res.status(500).json({ 
        error: 'Database constraint violation. Please run the fix constraints endpoint or recreate the form structure.',
        details: 'Guardian username unique constraint still exists in the database'
      });
    }
    
    res.status(500).json({ error: 'Failed to add student', details: err.message });
  } finally {
    client.release();
  }
});

// Get global ID statistics
router.get('/id-statistics', async (req, res) => {
  try {
    const pool = await getPool(req);
    // Ensure global_id_tracker table exists first
    try {
      await pool.query('CREATE SCHEMA IF NOT EXISTS school_schema_points');
      await pool.query(`
        CREATE TABLE IF NOT EXISTS school_schema_points.global_id_tracker (
          id SERIAL PRIMARY KEY,
          last_school_id INTEGER DEFAULT 0,
          created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
          updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        )
      `);
    } catch (err) {
      console.error('Error ensuring global_id_tracker exists:', err);
    }
    
    // Get current global school_id
    const globalIdResult = await pool.query('SELECT last_school_id FROM school_schema_points.global_id_tracker LIMIT 1');
    
    // Get class-wise student counts
    const tables = (await pool.query('SELECT table_name FROM information_schema.tables WHERE table_schema = $1', ['classes_schema'])).rows.map(row => row.table_name);
    
    const classStats = [];
    for (const table of tables) {
      // Check if is_active column exists
      const columnCheck = await pool.query(`
        SELECT column_name 
        FROM information_schema.columns 
        WHERE table_schema = 'classes_schema' 
          AND table_name = $1 
          AND column_name = 'is_active'
      `, [table]);
      
      const hasIsActive = columnCheck.rows.length > 0;
      const whereClause = hasIsActive ? 'WHERE is_active = TRUE OR is_active IS NULL' : '';
      
      const countResult = await pool.query(`SELECT COUNT(*) as student_count FROM classes_schema."${table}" ${whereClause}`);
      const maxClassIdResult = await pool.query(`SELECT COALESCE(MAX(class_id), 0) as max_class_id FROM classes_schema."${table}"`);
      
      classStats.push({
        class_name: table,
        student_count: parseInt(countResult.rows[0].student_count),
        max_class_id: parseInt(maxClassIdResult.rows[0].max_class_id)
      });
    }
    
    res.json({
      global_school_id: globalIdResult.rows[0]?.last_school_id || 0,
      class_statistics: classStats
    });
    
  } catch (err) {
    console.error('Error fetching ID statistics:', err);
    res.status(500).json({ error: 'Failed to fetch ID statistics', details: err.message });
  }
});

// Reset global ID counter (admin function)
router.post('/reset-global-ids', async (req, res) => {
  const { confirmation } = req.body;
  
  if (confirmation !== 'RESET_ALL_IDS') {
    return res.status(400).json({ error: 'Confirmation code required to reset global IDs' });
  }
  
  const pool = await getPool(req);
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    
    // Ensure global_id_tracker exists
    await client.query('CREATE SCHEMA IF NOT EXISTS school_schema_points');
    await client.query(`
      CREATE TABLE IF NOT EXISTS school_schema_points.global_id_tracker (
        id SERIAL PRIMARY KEY,
        last_school_id INTEGER DEFAULT 0,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
        updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
      )
    `);
    
    // Reset global ID tracker
    await client.query('UPDATE school_schema_points.global_id_tracker SET last_school_id = 0, updated_at = CURRENT_TIMESTAMP');
    
    await client.query('COMMIT');
    
    res.json({ 
      message: 'Global school ID counter reset to 0',
      note: 'Class IDs remain unchanged in individual class tables'
    });
    
  } catch (err) {
    await client.query('ROLLBACK');
    console.error('Error resetting global IDs:', err);
    res.status(500).json({ error: 'Failed to reset global IDs', details: err.message });
  } finally {
    client.release();
  }
});

// Student and Guardian Login
router.post('/login', async (req, res) => {
  const { username, password } = req.body;
  
  try {
    const pool = await getPool(req);
    const tables = (await pool.query('SELECT table_name FROM information_schema.tables WHERE table_schema = $1', ['classes_schema'])).rows.map(row => row.table_name);
    
    let user = null;
    let role = null;
    
    // Search for student
    for (const table of tables) {
      // Check if is_active column exists
      const columnCheck = await pool.query(`
        SELECT column_name 
        FROM information_schema.columns 
        WHERE table_schema = 'classes_schema' 
          AND table_name = $1 
          AND column_name = 'is_active'
      `, [table]);
      
      const hasIsActive = columnCheck.rows.length > 0;
      const whereClause = hasIsActive ? 'AND (is_active = TRUE OR is_active IS NULL)' : '';
      
      const result = await pool.query(
        `SELECT * FROM classes_schema."${table}" WHERE username = $1 AND password = $2 ${whereClause}`,
        [username, password]
      );
      
      if (result.rows.length > 0) {
        user = result.rows[0];
        role = 'student';
        break;
      }
    }
    
    // Unpaid rule: a hidden student cannot use the account at all.
    if (role === 'student' && user) {
      try {
        const _hidden = await require('../services/unpaidHide').isHidden(pool, req.headers['x-branch-code'] || '', {
          name: user.student_name,
          schoolId: user.school_id
        });
        if (_hidden) {
          return res.status(403).json({
            error: 'Monthly fee not paid',
            message: 'You have to pay the monthly fee to use your account. Please contact the school.'
          });
        }
      } catch (_) { /* the rule must never break login */ }
    }

    // If not found as student, search for guardian
    if (!user) {
      for (const table of tables) {
        // Check if is_active column exists
        const columnCheck = await pool.query(`
          SELECT column_name 
          FROM information_schema.columns 
          WHERE table_schema = 'classes_schema' 
            AND table_name = $1 
            AND column_name = 'is_active'
        `, [table]);
        
        const hasIsActive = columnCheck.rows.length > 0;
        const whereClause = hasIsActive ? 'AND (is_active = TRUE OR is_active IS NULL)' : '';
        
        const result = await pool.query(
          `SELECT * FROM classes_schema."${table}" WHERE guardian_username = $1 AND guardian_password = $2 ${whereClause}`,
          [username, password]
        );
        
        if (result.rows.length > 0) {
          user = result.rows[0];
          role = 'guardian';
          break;
        }
      }
    }
    
    if (!user) {
      return res.status(401).json({ error: 'Invalid username or password' });
    }
    
    res.json({
      role,
      student: user
    });
    
  } catch (err) {
    console.error('Login error:', err);
    res.status(500).json({ error: 'Login failed. Please try again.' });
  }
});

// Get student profile
const studentProfileHandler = async (req, res) => {
  const rawUsername = req.params.username ??
    (Array.isArray(req.params.splat) ? req.params.splat.join('/') : req.params.splat);
  let username = String(rawUsername || '').trim();
  try { username = decodeURIComponent(username); } catch (_) {}

  try {
    const pool = await getPool(req);
    const tables = (await pool.query('SELECT table_name FROM information_schema.tables WHERE table_schema = $1', ['classes_schema'])).rows.map(row => row.table_name);
    
    let student = null;
    
    for (const table of tables) {
      // Check if is_active column exists
      const columnCheck = await pool.query(`
        SELECT column_name 
        FROM information_schema.columns 
        WHERE table_schema = 'classes_schema' 
          AND table_name = $1 
          AND column_name = 'is_active'
      `, [table]);
      
      const hasIsActive = columnCheck.rows.length > 0;
      const whereClause = hasIsActive ? 'AND (is_active = TRUE OR is_active IS NULL)' : '';
      
      const result = await pool.query(
        `SELECT * FROM classes_schema."${table}" WHERE username = $1 ${whereClause}`,
        [username]
      );
      
      if (result.rows.length > 0) {
        student = result.rows[0];
        break;
      }
    }
    
    if (!student) {
      return res.status(404).json({ error: 'Student not found' });
    }
    
    res.json({
      role: 'student',
      student
    });
    
  } catch (err) {
    console.error('Profile fetch error:', err);
    res.status(500).json({ error: 'Failed to fetch profile' });
  }
};

router.get('/profile/:username', studentProfileHandler);
router.get('/profile/*splat', studentProfileHandler);

// Get guardian profile with all their wards
// Usernames can contain '/' (e.g. a/raxmanxussen_7106). Older app builds
// inserted the raw username into the URL, so Express received two path
// segments. Accept both the normal param and the wildcard form so existing
// installations keep working.
const guardianProfileHandler = async (req, res) => {
  const raw = req.params.username ??
    (Array.isArray(req.params.splat) ? req.params.splat.join('/') : req.params.splat);
  let uname = '';
  try {
    uname = decodeURIComponent(String(raw || '')).trim();
  } catch (_) {
    uname = String(raw || '').trim();
  }
  if (!uname) return res.status(400).json({ error: 'username is required' });

  try {
    const pool = await getPool(req);
    const tables = (await pool.query(
      'SELECT table_name FROM information_schema.tables WHERE table_schema = $1',
      ['classes_schema']
    )).rows.map(row => row.table_name);

    // Only class tables that actually store guardian details.
    const meta = {};
    for (const table of tables) {
      const cols = (await pool.query(
        `SELECT column_name FROM information_schema.columns
          WHERE table_schema = 'classes_schema' AND table_name = $1
            AND column_name IN ('guardian_name', 'guardian_phone', 'guardian_username', 'is_active', 'class')`,
        [table]
      )).rows.map(r => r.column_name);
      if (!cols.includes('guardian_username') || !cols.includes('guardian_phone')) continue;
      meta[table] = {
        hasActive: cols.includes('is_active'),
      };
    }

    const active = (table) => meta[table].hasActive
      ? 'AND (is_active = TRUE OR is_active IS NULL)'
      : '';
    const baseWhere = "guardian_name IS NOT NULL AND guardian_name != ''";
    const onlyDigits = uname.replace(/[^0-9]/g, '');

    // 1) The guardian account can have several phone spellings in the data.
    // Pick the phone used by most of the rows that share this login username.
    // That is the phone the web guardian list groups the family under.
    const phoneCounts = new Map();
    if (onlyDigits.length >= 7) {
      phoneCounts.set(uname, 99); // the app was called with a phone number
    } else {
      for (const table of Object.keys(meta)) {
        const rows = (await pool.query(
          `SELECT guardian_phone FROM classes_schema."${table}"
            WHERE LOWER(guardian_username) = LOWER($1) AND ${baseWhere} ${active(table)}`,
          [uname]
        )).rows;
        for (const row of rows) {
          const phone = String(row.guardian_phone || '').trim();
          if (!phone) continue;
          phoneCounts.set(phone, (phoneCounts.get(phone) || 0) + 1);
        }
      }
    }
    let primaryPhone = '';
    for (const [phone, count] of phoneCounts.entries()) {
      if (!primaryPhone || count > phoneCounts.get(primaryPhone)) primaryPhone = phone;
    }

    // 2) Collect every student under that phone, plus rows that share the
    // username but have no phone at all. This matches the web grouping and
    // means edits (phone changes) and deletions show up immediately.
    const wards = [];
    const seen = new Set();
    for (const table of Object.keys(meta)) {
      const clauses = [];
      const params = [];
      if (primaryPhone) {
        clauses.push('TRIM(guardian_phone::text) = $1');
        params.push(primaryPhone);
        clauses.push("(LOWER(guardian_username) = LOWER($2) AND (guardian_phone IS NULL OR TRIM(guardian_phone::text) = ''))");
        params.push(uname);
      } else {
        clauses.push('LOWER(guardian_username) = LOWER($1)');
        params.push(uname);
      }
      const rows = (await pool.query(
        `SELECT * FROM classes_schema."${table}"
          WHERE (${clauses.join(' OR ')}) AND ${baseWhere} ${active(table)}`,
        params
      )).rows;

      for (const row of rows) {
        if (!row.class) row.class = table;
        const key = String(row.school_id || row.student_name || '') + '|' + String(row.class || table);
        if (seen.has(key)) continue;
        seen.add(key);
        wards.push(row);
      }
    }

    if (wards.length === 0) {
      return res.status(404).json({ error: 'Guardian not found' });
    }

    wards.sort((a, b) => String(a.student_name || '').localeCompare(String(b.student_name || '')));

    res.json({
      role: 'guardian',
      student: wards
    });
  } catch (err) {
    console.error('Guardian profile fetch error:', err);
    res.status(500).json({ error: 'Failed to fetch guardian profile' });
  }
};

router.get('/guardian-profile/:username', guardianProfileHandler);
router.get('/guardian-profile/*splat', guardianProfileHandler);

// Bulk import students from Excel
router.post('/bulk-import', async (req, res) => {
  const { className, students } = req.body;
  
  if (!students || !Array.isArray(students) || students.length === 0) {
    return res.status(400).json({ error: 'Students array is required' });
  }
  
  const pool = await getPool(req);
  const client = await pool.connect();
  
  try {
    await client.query('BEGIN');
    
    // Ensure global_id_tracker table exists
    try {
      await client.query('CREATE SCHEMA IF NOT EXISTS school_schema_points');
      
      await client.query(`
        CREATE TABLE IF NOT EXISTS school_schema_points.global_id_tracker (
          id SERIAL PRIMARY KEY,
          last_school_id INTEGER DEFAULT 0,
          created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
          updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        )
      `);
      
      const trackerCheck = await client.query('SELECT COUNT(*) FROM school_schema_points.global_id_tracker');
      if (parseInt(trackerCheck.rows[0].count) === 0) {
        await client.query('INSERT INTO school_schema_points.global_id_tracker (last_school_id) VALUES (0)');
      }
    } catch (err) {
      console.error('Error ensuring global_id_tracker exists:', err);
      throw new Error('Failed to initialize global ID tracking system');
    }
    
    // Get all available classes
    const classesResult = await client.query(
      'SELECT table_name FROM information_schema.tables WHERE table_schema = $1',
      ['classes_schema']
    );
    const availableClasses = classesResult.rows.map(row => row.table_name);
    
    // Group students by their class from Excel
    const studentsByClass = {};
    students.forEach((student, index) => {
      // Normalize raw row keys
      const normalizedStudent = {};
      Object.entries(student || {}).forEach(([k, v]) => {
        const cleanKey = k.trim().toLowerCase().replace(/\s+/g, '_');
        normalizedStudent[cleanKey] = v;
      });

      // Map common aliases
      if (!normalizedStudent.student_name && (normalizedStudent.name || normalizedStudent.full_name || normalizedStudent.student)) {
        normalizedStudent.student_name = normalizedStudent.name || normalizedStudent.full_name || normalizedStudent.student;
      }
      if (!normalizedStudent.guardian_name && (normalizedStudent.parent_name || normalizedStudent.father_name || normalizedStudent.guardian)) {
        normalizedStudent.guardian_name = normalizedStudent.parent_name || normalizedStudent.father_name || normalizedStudent.guardian;
      }
      if (!normalizedStudent.guardian_phone && (normalizedStudent.phone || normalizedStudent.phone_number || normalizedStudent.parent_phone || normalizedStudent.guardian_mobile)) {
        normalizedStudent.guardian_phone = normalizedStudent.phone || normalizedStudent.phone_number || normalizedStudent.parent_phone || normalizedStudent.guardian_mobile;
      }
      if (!normalizedStudent.guardian_relation && (normalizedStudent.relation || normalizedStudent.relationship)) {
        normalizedStudent.guardian_relation = normalizedStudent.relation || normalizedStudent.relationship;
      }

      const targetClass = normalizedStudent.class || student.class || className; // Use class from Excel, fallback to selected class
      if (!studentsByClass[targetClass]) {
        studentsByClass[targetClass] = [];
      }
      studentsByClass[targetClass].push({ ...student, ...normalizedStudent, originalIndex: index });
    });
    
    // Validate all classes exist
    const missingClasses = [];
    for (const cls of Object.keys(studentsByClass)) {
      if (!availableClasses.includes(cls)) {
        missingClasses.push(cls);
      }
    }
    
    if (missingClasses.length > 0) {
      await client.query('ROLLBACK');
      return res.status(400).json({ 
        error: `The following classes do not exist: ${missingClasses.join(', ')}. Please create them first at the "Create Form Structure" page.`,
        missingClasses,
        availableClasses,
        hint: 'Go to Tasks > Create Form Structure to add these classes before importing students.'
      });
    }
    
    // Get class_id counters for each class
    const classIdCounters = {};
    for (const cls of Object.keys(studentsByClass)) {
      const classIdResult = await client.query(
        `SELECT COALESCE(MAX(class_id), 0) as max_class_id FROM classes_schema."${cls}"`
      );
      classIdCounters[cls] = classIdResult.rows[0].max_class_id || 0;
    }
    
    const results = {
      successCount: 0,
      failedCount: 0,
      errors: [],
      classSummary: {}
    };

    // Newly imported students, used to generate their monthly invoices after commit
    const importedStudents = [];
    
    // Process each class group
    for (const [targetClass, classStudents] of Object.entries(studentsByClass)) {
      // Get columns with their data types for this class
      const columnsResult = await client.query(
        'SELECT column_name, data_type FROM information_schema.columns WHERE table_schema = $1 AND table_name = $2',
        ['classes_schema', targetClass]
      );
      
      const validColumns = columnsResult.rows.map(row => row.column_name);
      const columnTypes = {};
      columnsResult.rows.forEach(row => {
        columnTypes[row.column_name] = row.data_type;
      });
      
      let currentClassId = classIdCounters[targetClass];
      
      // Process each student in this class
      for (const studentData of classStudents) {
        const i = studentData.originalIndex;
        
        try {
          // Validate required fields
          if (!studentData.student_name) {
            results.failedCount++;
            results.errors.push({
              row: i + 2, // +2 because Excel is 1-indexed and has header row
              class: targetClass,
              error: 'Missing required field: student_name'
            });
            continue;
          }

          // Safe Age parsing (guaranteed integer, prevents NaN)
          let parsedAge = null;
          if (studentData.age !== undefined && studentData.age !== null) {
            if (typeof studentData.age === 'number' && !isNaN(studentData.age)) {
              parsedAge = Math.floor(studentData.age);
            } else {
              const ageStr = String(studentData.age).trim();
              if (ageStr && !['nan', 'n/a', 'none', 'null', '-'].includes(ageStr.toLowerCase())) {
                const match = ageStr.match(/\d+/);
                if (match) {
                  parsedAge = parseInt(match[0], 10);
                }
              }
            }
          }

          // If age is invalid or <= 0, default based on class
          if (parsedAge === null || isNaN(parsedAge) || parsedAge <= 0 || parsedAge > 35) {
            const isKG = String(targetClass || '').toUpperCase().includes('KG');
            parsedAge = isKG ? 4 : 7;
          }

          // Safe Gender parsing
          let gender = studentData.gender;
          if (gender) {
            const gLower = String(gender).trim().toLowerCase();
            if (gLower.startsWith('m')) gender = 'Male';
            else if (gLower.startsWith('f')) gender = 'Female';
            else gender = String(gender).trim();
          } else {
            gender = 'Male';
          }

          // Safe Guardian info with fallbacks
          const finalGuardianName = studentData.guardian_name ? String(studentData.guardian_name).trim() : `${studentData.student_name}'s Guardian`;
          const guardianPhone = studentData.guardian_phone ? String(studentData.guardian_phone).trim() : '0000000000';
          const guardianRelation = studentData.guardian_relation ? String(studentData.guardian_relation).trim() : 'Parent';

          // Get and increment global school_id
          const globalIdResult = await client.query(`
            UPDATE school_schema_points.global_id_tracker 
            SET last_school_id = last_school_id + 1, updated_at = CURRENT_TIMESTAMP
            RETURNING last_school_id
          `);
          const newSchoolId = globalIdResult.rows[0].last_school_id;
          
          // Increment class_id for this specific class
          currentClassId++;
          
          // Generate student credentials
          const studentUsername = `${String(studentData.student_name).toLowerCase().replace(/\s/g, '')}_${Math.floor(Math.random() * 10000)}`;
          const studentPassword = uuidv4().slice(0, 8);
          
          // Check if guardian already exists by phone number across all classes
          let guardianUsername, guardianPassword, guardianName;
          let guardianFound = false;
          
          // Search for existing guardian in all available classes
          for (const cls of availableClasses) {
            try {
              const existingGuardianQuery = `
                SELECT guardian_username, guardian_password, guardian_name 
                FROM classes_schema."${cls}" 
                WHERE guardian_phone = $1 
                LIMIT 1
              `;
              const existingGuardianResult = await client.query(existingGuardianQuery, [guardianPhone]);
              
              if (existingGuardianResult.rows.length > 0) {
                // Guardian exists - reuse credentials and name
                guardianUsername = existingGuardianResult.rows[0].guardian_username;
                guardianPassword = existingGuardianResult.rows[0].guardian_password;
                guardianName = existingGuardianResult.rows[0].guardian_name;
                guardianFound = true;
                break;
              }
            } catch (err) {
              // Skip if table doesn't have guardian columns
              continue;
            }
          }
          
          if (!guardianFound) {
            // New guardian - create credentials
            guardianUsername = `${finalGuardianName.toLowerCase().replace(/\s/g, '')}_${Math.floor(Math.random() * 10000)}`;
            guardianPassword = uuidv4().slice(0, 8);
            guardianName = finalGuardianName;
          }
          
          // Build insert data
          const insertData = {
            school_id: newSchoolId,
            class_id: currentClassId,
            student_name: String(studentData.student_name).trim(),
            age: parsedAge,
            gender: gender,
            class: targetClass,
            username: studentUsername,
            password: studentPassword,
            guardian_name: guardianName,
            guardian_phone: guardianPhone,
            guardian_relation: guardianRelation,
            guardian_username: guardianUsername,
            guardian_password: guardianPassword
          };
          
          // Validate and add smachine_id if provided
          if (studentData.smachine_id) {
            // Check global tracker table first (most reliable)
            try {
              const globalCheck = await client.query(
                'SELECT student_name, class_name FROM school_schema_points.global_machine_ids WHERE smachine_id = $1',
                [studentData.smachine_id]
              );
              
              if (globalCheck.rows.length > 0) {
                results.failedCount++;
                results.errors.push({
                  row: i + 2,
                  class: targetClass,
                  student: studentData.student_name || 'Unknown',
                  error: `Machine ID ${studentData.smachine_id} already added. This ID is used by student "${globalCheck.rows[0].student_name}" in ${globalCheck.rows[0].class_name}.`
                });
                continue; // Skip this student
              }
            } catch (err) {
              // Tracker table might not exist, fall back to checking all classes
            }
            
            // Fallback: Check if smachine_id already exists in ANY class
            let machineIdExists = false;
            let existingStudent = null;
            
            for (const cls of availableClasses) {
              try {
                const existingMachineId = await client.query(
                  `SELECT student_name, class FROM classes_schema."${cls}" WHERE smachine_id = $1`,
                  [studentData.smachine_id]
                );
                
                if (existingMachineId.rows.length > 0) {
                  machineIdExists = true;
                  existingStudent = existingMachineId.rows[0];
                  break;
                }
              } catch (err) {
                // Skip if table doesn't have smachine_id column
                continue;
              }
            }
            
            if (machineIdExists) {
              results.failedCount++;
              results.errors.push({
                row: i + 2,
                class: targetClass,
                student: studentData.student_name || 'Unknown',
                error: `Machine ID ${studentData.smachine_id} already added. This ID is used by student "${existingStudent.student_name}" in ${existingStudent.class}.`
              });
              continue; // Skip this student
            }
            
            insertData.smachine_id = studentData.smachine_id;
          }
          
          // System columns that must NEVER be imported from Excel
          const SYSTEM_COLUMNS = ['id', 'school_id', 'class_id'];

          // Process custom fields based on their data types
          Object.keys(studentData).forEach(key => {
            const lowerKey = key.trim().toLowerCase();
            if (SYSTEM_COLUMNS.includes(lowerKey) || SYSTEM_COLUMNS.includes(key)) {
              return; // Skip id, school_id, class_id
            }

            if (validColumns.includes(key) && !insertData.hasOwnProperty(key)) {
              const rawVal = studentData[key];
              const dataType = columnTypes[key];

              if (rawVal === undefined || rawVal === null || rawVal === '' || 
                  ['nan', 'n/a', 'null', 'undefined', '-'].includes(String(rawVal).trim().toLowerCase())) {
                insertData[key] = null;
                return;
              }

              switch (dataType) {
                case 'integer':
                case 'smallint':
                case 'bigint': {
                  const cleaned = String(rawVal).replace(/[^0-9-]/g, '');
                  const num = cleaned ? parseInt(cleaned, 10) : null;
                  insertData[key] = (num === null || isNaN(num)) ? null : num;
                  break;
                }
                case 'numeric':
                case 'real':
                case 'double precision': {
                  const cleaned = String(rawVal).replace(/[^0-9.-]/g, '');
                  const flt = cleaned ? parseFloat(cleaned) : null;
                  insertData[key] = (flt === null || isNaN(flt)) ? null : flt;
                  break;
                }
                case 'boolean': {
                  const str = String(rawVal).trim().toLowerCase();
                  insertData[key] = (str === 'true' || str === '1' || str === 'yes' || rawVal === true);
                  break;
                }
                case 'date': {
                  insertData[key] = rawVal || null;
                  break;
                }
                default:
                  insertData[key] = String(rawVal).trim();
              }
            }
          });
          
          if (validColumns.includes('is_active') && insertData.is_active === undefined) {
            insertData.is_active = true;
          }
          // Insert student
          const columns = Object.keys(insertData).filter(key => validColumns.includes(key));
          const values = columns.map(key => insertData[key]);
          const placeholders = columns.map((_, idx) => `$${idx + 1}`).join(', ');
          
          const insertQuery = `INSERT INTO classes_schema."${targetClass}" (${columns.join(', ')}) VALUES (${placeholders})`;
          await client.query(insertQuery, values);
          
          // Add to global machine ID tracker if smachine_id was provided
          if (studentData.smachine_id) {
            try {
              await client.query(`
                INSERT INTO school_schema_points.global_machine_ids 
                (smachine_id, student_name, class_name, school_id, class_id)
                VALUES ($1, $2, $3, $4, $5)
                ON CONFLICT (smachine_id) DO UPDATE 
                SET student_name = EXCLUDED.student_name,
                    class_name = EXCLUDED.class_name,
                    school_id = EXCLUDED.school_id,
                    class_id = EXCLUDED.class_id,
                    updated_at = CURRENT_TIMESTAMP
              `, [studentData.smachine_id, studentData.student_name, targetClass, newSchoolId, currentClassId]);
            } catch (err) {
              // Tracker table might not exist yet, that's okay
              console.log('Note: Global machine ID tracker not available:', err.message);
            }
          }
          
          results.successCount++;

          importedStudents.push({
            className: targetClass,
            schoolId: newSchoolId,
            classId: currentClassId,
            studentName: insertData.student_name,
            isFree: insertData.is_free === true,
            studentType: insertData.old_or_new || null
          });
          
          // Track class summary
          if (!results.classSummary[targetClass]) {
            results.classSummary[targetClass] = 0;
          }
          results.classSummary[targetClass]++;
          
        } catch (err) {
          console.error(`Error inserting student at row ${i + 2}:`, err);
          results.failedCount++;
          results.errors.push({
            row: i + 2,
            class: targetClass,
            student: studentData.student_name || 'Unknown',
            error: err.message
          });
        }
      }
      
      // Update the counter for this class
      classIdCounters[targetClass] = currentClassId;
    }
    
    await client.query('COMMIT');

    // Monthly invoices for every imported student (fee structure was created
    // before these students existed, so nothing generated invoices for them).
    if (importedStudents.length > 0) {
      try {
        const { generateInvoicesForStudent } = require('../services/studentInvoiceService');
        let createdTotal = 0;
        for (const student of importedStudents) {
          try {
            const result = await generateInvoicesForStudent(pool, {
              ...student,
              createdBy: req.user?.id,
            });
            createdTotal += result.created || 0;
          } catch (invoiceErr) {
            console.error(`[BulkImport] Invoice generation failed for ${student.studentName}:`, invoiceErr.message);
          }
        }
        console.log(`[BulkImport] Auto-generated ${createdTotal} invoices for ${importedStudents.length} imported students`);
      } catch (invoiceErr) {
        console.error('[BulkImport] Auto invoice generation failed (non-blocking):', invoiceErr.message);
      }
    }

    res.json({
      message: `Bulk import completed`,
      successCount: results.successCount,
      failedCount: results.failedCount,
      classSummary: results.classSummary,
      errors: results.errors.length > 0 ? results.errors : undefined
    });
    
  } catch (err) {
    await client.query('ROLLBACK');
    console.error('Error in bulk import:', err);
    res.status(500).json({ error: 'Failed to import students', details: err.message });
  } finally {
    client.release();
  }
});

module.exports = router;