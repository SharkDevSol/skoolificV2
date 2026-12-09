const express = require('express');
const { getAccessScope, filterClasses } = require('../services/accessScope');
const router = express.Router();
const { Pool } = require('pg');
const path = require('path');
const multer = require('multer');
const fs = require('fs').promises;
const { getEndpointPath, API_ENDPOINTS } = require('../config/api.config');
require('dotenv').config();

// Security middleware
const { authenticateWithBranchAllowExpired, validateBranchCode } = require('../middleware/branchAuth');
const { sanitizeInputs } = require('../middleware/inputValidation');
const { multerFileFilter } = require('../middleware/fileValidation');
const { getAllBranchClasses, resolveActualClassTable } = require('../utils/classResolver');

const pool = new Pool({
  user: process.env.DB_USER || 'postgres',
  host: process.env.DB_HOST || 'localhost',
  database: process.env.DB_NAME || 'school_management',
  password: process.env.DB_PASSWORD || '12345678',
  port: process.env.DB_PORT || 5432,
});

const getDB = (req) => req.branchPool || pool;

// Apply input sanitization to all routes
router.use(sanitizeInputs);

// All faults routes require authentication
router.use(authenticateWithBranchAllowExpired);

const uploadDir = path.join(__dirname, 'Uploads');
const storage = multer.diskStorage({
  destination: async (req, file, cb) => {
    try {
      await fs.mkdir(uploadDir, { recursive: true });
      cb(null, uploadDir);
    } catch (error) {
      cb(error);
    }
  },
  filename: (req, file, cb) => {
    const uniqueSuffix = Date.now() + '-' + Math.round(Math.random() * 1e9);
    cb(null, `${file.fieldname}-${uniqueSuffix}${path.extname(file.originalname)}`);
  },
});
const upload = multer({
  storage: storage,
  limits: { fileSize: 5 * 1024 * 1024 }, // 5MB limit
  fileFilter: (req, file, cb) => {
    const filetypes = /jpeg|jpg|png|pdf|mp4|avi|mkv/;
    const extname = filetypes.test(path.extname(file.originalname).toLowerCase());
    const mimetype = filetypes.test(file.mimetype);
    if (extname && mimetype) {
      return cb(null, true);
    }
    cb(new Error('Only images, PDFs, and videos are allowed'));
  },
}).single('attachment');

// Initialize faults schema
const initializeFaultsSchema = async () => {
  try {
    console.log('Initializing faults schema: class_students_fault');
    await pool.query(`
      CREATE SCHEMA IF NOT EXISTS class_students_fault
    `);
    console.log('Schema class_students_fault created or already exists');
  } catch (error) {
    console.error('Error initializing faults schema:', error);
    throw error;
  }
};
initializeFaultsSchema();

/**
 * Resolve a class name to the table that actually holds its students.
 *
 * The class list also contains classes taken from the school-wide class
 * configuration, and a branch does not necessarily have a table for every
 * one of them (IQRA1 has G4A/G4B but no G4). Looking the class up in
 * classes_schema first and then in public keeps those classes from breaking
 * the discipline screens with a 500.
 *
 * @returns {Promise<{schema: string, table: string}|null>}
 */
const resolveClassTable = async (db, className) => {
  if (!className) return null;
  try {
    const res = await db.query(`
      SELECT table_schema, table_name
      FROM information_schema.tables
      WHERE LOWER(table_name) = LOWER($1)
        AND table_schema IN ('classes_schema', 'public')
        AND table_name NOT IN ('users', 'school_student_count')
      ORDER BY CASE table_schema WHEN 'classes_schema' THEN 0 ELSE 1 END
      LIMIT 1
    `, [String(className).trim()]);
    if (res.rows.length === 0) return null;
    return { schema: res.rows[0].table_schema, table: res.rows[0].table_name };
  } catch (e) {
    return null;
  }
};

// Get all classes
router.get('/classes', async (req, res) => {
  try {
    const db = getDB(req);
    const classes = await getAllBranchClasses(db);
    req.branchPool = db;
    const scope = await getAccessScope(req);
    res.json(filterClasses(scope, classes));
  } catch (error) {
    console.error('Error fetching classes:', error);
    res.status(500).json({ error: 'Failed to fetch classes', details: error.message });
  }
});

// Get students for a class
router.get('/students/:className', async (req, res) => {
  const { className } = req.params;
  if (!/^[a-zA-Z0-9_]+$/.test(className)) {
    return res.status(400).json({ error: 'Invalid class name' });
  }
  const db = getDB(req);
  try {
    // This branch may not have a table for every class in the class list.
    // Return an empty list instead of failing the whole screen.
    const resolved = await resolveClassTable(db, className);
    if (!resolved) {
      console.log(`No student table for class "${className}" in this branch`);
      return res.json([]);
    }
    const { schema: classSchema, table: actualClassName } = resolved;

    // Build the select list from the columns the table actually has
    const colRows = await db.query(`
      SELECT column_name FROM information_schema.columns
      WHERE table_schema = $1 AND table_name = $2
    `, [classSchema, actualClassName]);
    const hasColumn = (c) => colRows.rows.some(r => r.column_name === c);
    if (!hasColumn('student_name')) {
      console.log(`Class table "${actualClassName}" has no student_name column`);
      return res.json([]);
    }
    const selectList = [
      'school_id', 'class_id', 'school_id AS student_id', 'school_id AS id',
      'student_name', 'age', 'gender', 'image_student'
    ].filter((c) => hasColumn(c.includes(' AS ') ? c.split(' AS ')[0].trim() : c.trim()));
    const hasIsActive = hasColumn('is_active');

    const result = await db.query(`
      SELECT ${selectList.join(', ')}
      FROM "${classSchema}"."${actualClassName}"
      ${hasIsActive ? "WHERE is_active = TRUE OR is_active IS NULL" : ""}
      ORDER BY LOWER(student_name) ASC
    `);
    res.json(result.rows);
  } catch (error) {
    console.error(`Error fetching students for ${className}:`, error);
    res.status(500).json({ error: 'Failed to fetch students', details: error.message });
  }
});

// Get faults for a class
router.get('/faults/:className', async (req, res) => {
  const { className } = req.params;
  if (!/^[a-zA-Z0-9_]+$/.test(className)) {
    console.error('Validation failed: Invalid className', { className });
    return res.status(400).json({ error: 'Invalid class name' });
  }
  const db = getDB(req);
  try {
    const actualClassName = (await resolveActualClassTable(db, className)) || className;
    console.log(`Fetching faults for class: ${actualClassName}`);
    const tableExists = await db.query(`
      SELECT 1
      FROM information_schema.tables
      WHERE table_schema = 'class_students_fault'
      AND LOWER(table_name) = LOWER($1)
    `, [actualClassName]);
    
    if (tableExists.rows.length === 0) {
      console.log(`No faults table exists for ${actualClassName}`);
      return res.json([]);
    }

    const result = await db.query(`
      SELECT id, school_id, class_id, student_name, date, type, level, description, reported_by, action_taken, attachment
      FROM class_students_fault."${actualClassName}"
      ORDER BY date DESC
    `);
    console.log(`Fetched ${result.rows.length} faults for ${actualClassName}`);
    res.json(result.rows);
  } catch (error) {
    console.error(`Error fetching faults for ${className}:`, error);
    res.status(500).json({ error: 'Failed to fetch faults', details: error.message });
  }
});

// Add new fault
router.post('/add-fault', upload, async (req, res) => {
  const { className, student_name, fault_type, fault_level, date, description, reported_by } = req.body;
  const attachment = req.file ? req.file.filename : null;

  if (!className || !student_name || !fault_level || !date || !description || !reported_by) {
    console.error('Validation failed: Missing required fields', { className, student_name, fault_type, fault_level, date, description, reported_by });
    return res.status(400).json({ error: 'All fields except attachment and fault type are required' });
  }

  // The fault type is optional - keep a placeholder when nothing was picked.
  const faultType = (fault_type && String(fault_type).trim()) || 'Not specified';

  if (!/^[a-zA-Z0-9_]+$/.test(className)) {
    console.error('Validation failed: Invalid className', { className });
    return res.status(400).json({ error: 'Invalid class name' });
  }

  const db = getDB(req);
  const actualClassName = (await resolveActualClassTable(db, className)) || className;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    console.log(`Adding fault for ${student_name} in class ${actualClassName}`);

    // Verify class exists - check both public and classes_schema
    const classExists = await client.query(`
      SELECT 1 FROM information_schema.tables
      WHERE (table_schema = 'public' OR table_schema = 'classes_schema') AND LOWER(table_name) = LOWER($1)
      LIMIT 1
    `, [actualClassName]);
    if (classExists.rows.length === 0) {
      console.error(`Class does not exist: ${actualClassName}`);
      await client.query('ROLLBACK');
      return res.status(404).json({ error: `Class ${actualClassName} does not exist in this branch` });
    }

    // Determine which schema the class is in
    const schemaResult = await client.query(`
      SELECT table_schema, table_name FROM information_schema.tables
      WHERE (table_schema = 'public' OR table_schema = 'classes_schema') AND LOWER(table_name) = LOWER($1)
      LIMIT 1
    `, [actualClassName]);
    const classSchema = schemaResult.rows[0].table_schema;
    const resolvedTable = schemaResult.rows[0].table_name;

    // Get student details
    let studentResult = await client.query(`
      SELECT *
      FROM ${classSchema}."${resolvedTable}"
      WHERE LOWER(TRIM(student_name)) = LOWER(TRIM($1))
      LIMIT 1
    `, [student_name]);
    if (studentResult.rows.length === 0) {
      try {
        const allClassTables = (await client.query(
          "SELECT table_name FROM information_schema.tables WHERE table_schema = 'classes_schema'"
        )).rows;
        for (const act of allClassTables) {
          studentResult = await client.query(
            `SELECT * FROM classes_schema."${act.table_name}" WHERE LOWER(TRIM(student_name)) = LOWER(TRIM($1)) LIMIT 1`,
            [student_name]
          );
          if (studentResult.rows.length > 0) break;
        }
      } catch (_) {}
    }
    if (studentResult.rows.length === 0) {
      console.error(`Student not found: ${student_name} in class ${actualClassName}`);
      throw new Error(`Student ${student_name} not found in class ${actualClassName}`);
    }
    const { school_id, class_id, guardian_username } = studentResult.rows[0];

    // Create faults schema if not exists
    await client.query(`CREATE SCHEMA IF NOT EXISTS class_students_fault`);

    // Create faults table if it doesn't exist
    await client.query(`
      CREATE TABLE IF NOT EXISTS class_students_fault."${actualClassName}" (
        id SERIAL PRIMARY KEY,
        school_id VARCHAR(50) NOT NULL,
        class_id VARCHAR(50) NOT NULL,
        student_name VARCHAR(100) NOT NULL,
        date DATE NOT NULL,
        type VARCHAR(50) NOT NULL,
        level VARCHAR(50) NOT NULL,
        description TEXT NOT NULL,
        reported_by VARCHAR(100) NOT NULL,
        action_taken VARCHAR(255),
        attachment VARCHAR(255)
      )
    `);
    console.log(`Faults table for ${actualClassName} created or already exists`);

    // Insert fault
    const result = await client.query(`
      INSERT INTO class_students_fault."${actualClassName}" (
        school_id, class_id, student_name, date, type, level, description, reported_by, action_taken, attachment
      )
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
      RETURNING id
    `, [school_id, class_id, student_name, date, faultType, fault_level, description, reported_by, null, attachment]);

    await client.query('COMMIT');
    console.log(`Fault added for ${student_name} in class ${className}, ID: ${result.rows[0].id}`);

    // Asynchronously send push notification to guardian
    if (guardian_username) {
      try {
        const { notifyGuardianPush } = require('../services/guardianPush');
        notifyGuardianPush(
          guardian_username,
          'Discipline Notice',
          `${student_name} received a discipline record (${faultType} - ${fault_level}): ${description}`,
          {
            type: 'discipline',
            studentName: student_name,
            faultType: faultType,
            faultLevel: fault_level,
            className: className,
            date: String(date)
          }
        ).catch(err => console.warn('Discipline push error:', err.message));
      } catch (pushErr) {
        console.warn('Discipline push trigger error:', pushErr.message);
      }
    }
    res.status(201).json({ message: 'Fault added successfully', faultId: result.rows[0].id });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error(`Error adding fault for ${student_name} in class ${className}:`, error);
    res.status(500).json({ error: 'Failed to add fault', details: error.message });
  } finally {
    client.release();
  }
});

// Edit fault
router.put('/edit-fault/:className/:faultId', upload, async (req, res) => {
  const { className, faultId } = req.params;
  const { fault_type, fault_level, date, description, reported_by, action_taken } = req.body;
  const attachment = req.file ? req.file.filename : null;

  if (!/^[a-zA-Z0-9_]+$/.test(className)) {
    console.error('Validation failed: Invalid className', { className });
    return res.status(400).json({ error: 'Invalid class name' });
  }

  if (!fault_level || !date || !description || !reported_by) {
    console.error('Validation failed: Missing required fields', { fault_type, fault_level, date, description, reported_by });
    return res.status(400).json({ error: 'All fields except attachment, action_taken and fault type are required' });
  }

  // The fault type is optional - keep a placeholder when nothing was picked.
  const faultType = (fault_type && String(fault_type).trim()) || 'Not specified';

  const db = getDB(req);
  const actualClassName = (await resolveActualClassTable(db, className)) || className;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    console.log(`Editing fault ID ${faultId} in class ${actualClassName}`);

    // The faults table only exists once a fault was recorded for the class
    const faultsTable = await client.query(`
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'class_students_fault' AND table_name = $1
      LIMIT 1
    `, [actualClassName]);
    if (faultsTable.rows.length === 0) {
      await client.query('ROLLBACK');
      return res.status(404).json({ error: `No fault records for class ${actualClassName}` });
    }

    // Verify fault exists
    const faultExists = await client.query(`
      SELECT 1 FROM class_students_fault."${actualClassName}"
      WHERE id = $1
    `, [faultId]);
    if (faultExists.rows.length === 0) {
      console.error(`Fault not found: ID ${faultId} in class ${actualClassName}`);
      await client.query('ROLLBACK');
      return res.status(404).json({ error: `Fault ID ${faultId} not found in class ${actualClassName}` });
    }

    // Get old attachment to delete if new one is uploaded
    if (attachment) {
      const oldAttachment = await client.query(`
        SELECT attachment FROM class_students_fault."${actualClassName}"
        WHERE id = $1
      `, [faultId]);
      if (oldAttachment.rows[0].attachment) {
        try {
          await fs.unlink(path.join(uploadDir, oldAttachment.rows[0].attachment));
          console.log(`Deleted old attachment: ${oldAttachment.rows[0].attachment}`);
        } catch (error) {
          console.warn(`Failed to delete old attachment: ${oldAttachment.rows[0].attachment}`, error);
        }
      }
    }

    // Update fault
    const result = await client.query(`
      UPDATE class_students_fault."${actualClassName}"
      SET date = $1, type = $2, level = $3, description = $4, reported_by = $5, action_taken = $6, attachment = COALESCE($7, attachment)
      WHERE id = $8
      RETURNING id
    `, [date, faultType, fault_level, description, reported_by, action_taken || null, attachment, faultId]);

    await client.query('COMMIT');
    console.log(`Fault ID ${faultId} updated in class ${actualClassName}`);
    res.status(200).json({ message: 'Fault updated successfully', faultId: result.rows[0].id });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error(`Error updating fault ID ${faultId} in class ${actualClassName}:`, error);
    res.status(500).json({ error: 'Failed to update fault', details: error.message });
  } finally {
    client.release();
  }
});

// Delete fault
router.delete('/delete-fault/:className/:faultId', async (req, res) => {
  const { className, faultId } = req.params;

  if (!/^[a-zA-Z0-9_]+$/.test(className)) {
    console.error('Validation failed: Invalid className', { className });
    return res.status(400).json({ error: 'Invalid class name' });
  }

  const db = getDB(req);
  const actualClassName = (await resolveActualClassTable(db, className)) || className;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    console.log(`Deleting fault ID ${faultId} in class ${actualClassName}`);

    // The faults table only exists once a fault was recorded for the class
    const faultsTable = await client.query(`
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'class_students_fault' AND table_name = $1
      LIMIT 1
    `, [actualClassName]);
    if (faultsTable.rows.length === 0) {
      await client.query('ROLLBACK');
      return res.status(404).json({ error: `No fault records for class ${actualClassName}` });
    }

    // Get attachment to delete
    const fault = await client.query(`
      SELECT attachment FROM class_students_fault."${actualClassName}"
      WHERE id = $1
    `, [faultId]);
    if (fault.rows.length === 0) {
      console.error(`Fault not found: ID ${faultId} in class ${actualClassName}`);
      await client.query('ROLLBACK');
      return res.status(404).json({ error: `Fault ID ${faultId} not found in class ${actualClassName}` });
    }

    if (fault.rows[0].attachment) {
      try {
        await fs.unlink(path.join(uploadDir, fault.rows[0].attachment));
        console.log(`Deleted attachment: ${fault.rows[0].attachment}`);
      } catch (error) {
        console.warn(`Failed to delete attachment: ${fault.rows[0].attachment}`, error);
      }
    }

    // Delete fault
    await client.query(`
      DELETE FROM class_students_fault."${actualClassName}"
      WHERE id = $1
    `, [faultId]);

    await client.query('COMMIT');
    console.log(`Fault ID ${faultId} deleted from class ${actualClassName}`);
    res.status(200).json({ message: 'Fault deleted successfully' });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error(`Error deleting fault ID ${faultId} in class ${actualClassName}:`, error);
    res.status(500).json({ error: 'Failed to delete fault', details: error.message });
  } finally {
    client.release();
  }
});

// Get reports data
router.get('/reports', async (req, res) => {
  try {
    console.log('Fetching reports data');
    const db = getDB(req);
    const client = await db.connect();
    try {
      // Get all fault tables
      const tablesResult = await client.query(`
        SELECT table_name
        FROM information_schema.tables
        WHERE table_schema = 'class_students_fault'
      `);
      const classTables = tablesResult.rows.map(row => row.table_name);

      // Total unique students with faults
      let uniqueStudents = 0;
      const studentSet = new Set();
      const classFaultCounts = [];
      const studentFaultCounts = [];

      for (const className of classTables) {
        // Count faults per class
        const faultCountResult = await client.query(`
          SELECT COUNT(*) as fault_count
          FROM class_students_fault."${className}"
        `);
        const faultCount = parseInt(faultCountResult.rows[0].fault_count);
        classFaultCounts.push({ className, faultCount });

        // Get unique students with faults per class
        const studentsResult = await client.query(`
          SELECT DISTINCT student_name
          FROM class_students_fault."${className}"
        `);
        studentsResult.rows.forEach(row => studentSet.add(`${row.student_name}:${className}`));

        // Count faults per student in this class
        const studentCounts = await client.query(`
          SELECT student_name, COUNT(*) as fault_count
          FROM class_students_fault."${className}"
          GROUP BY student_name
          ORDER BY fault_count DESC
        `);
        studentCounts.rows.forEach(row => {
          studentFaultCounts.push({
            student_name: row.student_name,
            className,
            fault_count: parseInt(row.fault_count),
          });
        });
      }

      uniqueStudents = studentSet.size;

      // Sort classes by fault count (descending)
      classFaultCounts.sort((a, b) => b.faultCount - a.faultCount);

      // Sort students by fault count (descending)
      studentFaultCounts.sort((a, b) => b.fault_count - a.fault_count);

      console.log('Reports data fetched:', { uniqueStudents, classFaultCounts, studentFaultCounts });
      res.json({
        uniqueStudents,
        classFaultCounts,
        studentFaultCounts: studentFaultCounts.slice(0, 5), // Top 5 students
      });
    } finally {
      client.release();
    }
  } catch (error) {
    console.error('Error fetching reports:', error);
    res.status(500).json({ error: 'Failed to fetch reports', details: error.message });
  }
});


// Get every fault from every class table in one response.
// Used by the admin app history tab so it shows the same records as the web.
router.get('/all-faults', async (req, res) => {
  try {
    const db = getDB(req);
    const tables = (await db.query(
      "SELECT table_name FROM information_schema.tables WHERE table_schema = 'class_students_fault'"
    )).rows;
    const all = [];
    for (const row of tables) {
      const className = row.table_name;
      if (!/^[a-zA-Z0-9_]+$/.test(className)) continue;
      try {
        const faults = await db.query(
          `SELECT id, school_id, class_id, student_name, date, type, level, description, reported_by, action_taken, attachment, '${className}' AS class_name
             FROM class_students_fault."${className}"
             ORDER BY date DESC`
        );
        all.push(...faults.rows);
      } catch (error) {
        console.warn('Could not read faults for', className, error.message);
      }
    }
    all.sort((a, b) => String(b.date || '').localeCompare(String(a.date || '')));
    res.json(all);
  } catch (error) {
    console.error('Error fetching all faults:', error);
    res.status(500).json({ error: 'Failed to fetch all faults', details: error.message });
  }
});

module.exports = router;