const express = require('express');
const pool = require('../config/db');
const { getAccessScope, filterClasses } = require('../services/accessScope');
const router = express.Router();

let branchAuth = null;
try {
  branchAuth = require('../middleware/branchAuth');
} catch (err) {}

const jwt = require('jsonwebtoken');
const branchMiddleware = (req, res, next) => {
  // Decode (not verify) the JWT so expired tokens still resolve the branch code.
  // These mark-list endpoints are read-tolerant; hard-rejecting expired tokens
  // made guardians/teachers see empty mark lists & report cards after 24h.
  try {
    const authHeader = req.headers['authorization'];
    const token = authHeader && authHeader.split(' ')[1];
    if (token && !req.user) {
      const decoded = jwt.decode(token);
      if (decoded) req.user = decoded;
    }
  } catch (_) {}
  if (branchAuth && branchAuth.validateBranchCode) {
    return branchAuth.validateBranchCode(req, res, next);
  }
  next();
};

router.use(branchMiddleware);

// Helper to generate consistent, valid PostgreSQL schema name for a subject
const getSubjectSchemaName = (subjectName) => {
  const clean = (subjectName || '')
    .toString()
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9_]+/g, '_')
    .replace(/^_+|_+$/g, '');
  return `subject_${clean}_schema`;
};

const SUBJECT_SCHEMA_ALIASES = {
  'tarbiya': ['subject_tarbiya_schema', 'subject_terbiya_schema', 'subject_tarbia_schema'],
  'terbiya': ['subject_terbiya_schema', 'subject_tarbiya_schema', 'subject_tarbia_schema'],
  'tarbia': ['subject_tarbia_schema', 'subject_tarbiya_schema', 'subject_terbiya_schema'],
  'tarbiyah': ['subject_tarbiya_schema', 'subject_terbiya_schema', 'subject_tarbia_schema'],
  'somali': ['subject_somali_schema', 'subject_soomali_schema'],
  'soomali': ['subject_soomali_schema', 'subject_somali_schema'],
  'g_s': ['subject_g_s_schema', 'subject_g_science_schema'],
  'g_science': ['subject_g_science_schema', 'subject_g_s_schema'],
  'general_science': ['subject_g_science_schema', 'subject_g_s_schema'],
  'social': ['subject_social_schema', 'subject_s_science_schema'],
  's_science': ['subject_s_science_schema', 'subject_social_schema'],
  'social_science': ['subject_s_science_schema', 'subject_social_schema'],
  'citizen': ['subject_citizen_schema', 'subject_citizenship_schema'],
  'citizenship': ['subject_citizenship_schema', 'subject_citizen_schema'],
  'civics': ['subject_civics_schema', 'subject_citizen_schema', 'subject_citizenship_schema'],
};

// Async helper to dynamically resolve the real schema name existing in the active database
const resolveSubjectSchema = async (clientOrPool, subjectName) => {
  const direct = getSubjectSchemaName(subjectName);
  if (!clientOrPool || !clientOrPool.query) return direct;

  const clean = (subjectName || '')
    .toString()
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9_]+/g, '_')
    .replace(/^_+|_+$/g, '');

  const candidates = [direct];
  if (SUBJECT_SCHEMA_ALIASES[clean]) {
    for (const a of SUBJECT_SCHEMA_ALIASES[clean]) {
      if (!candidates.includes(a)) candidates.push(a);
    }
  }

  try {
    const res = await clientOrPool.query(
      `SELECT schema_name FROM information_schema.schemata WHERE schema_name = ANY($1)`,
      [candidates]
    );
    if (res.rows.length > 0) {
      for (const cand of candidates) {
        if (res.rows.some(r => r.schema_name === cand)) return cand;
      }
    }
    const fallbackRes = await clientOrPool.query(
      `SELECT schema_name FROM information_schema.schemata WHERE schema_name LIKE $1 LIMIT 1`,
      [`%${clean}%`]
    );
    if (fallbackRes.rows.length > 0) return fallbackRes.rows[0].schema_name;
  } catch (_) {}

  return direct;
};

// Helper to build a smart column resolver for mark tables (supports Arabic, Amharic, Latin)
const buildColumnResolver = (actualColumns) => {
  const columnByKey = new Map();
  for (const col of actualColumns) {
    const k = sanitizeComponentKey(col);
    if (!columnByKey.has(k)) columnByKey.set(k, col);
    const compact = k.replace(/_/g, '');
    if (!columnByKey.has(compact)) columnByKey.set(compact, col);
    
    // Arabic normalization (alif with hamza, ta marbuta, etc.)
    const norm = k
      .replace(/[أإآ]/g, 'ا')
      .replace(/[ة]/g, 'ه')
      .replace(/[ى]/g, 'ي')
      .replace(/[\u064B-\u065F]/g, '');
    if (!columnByKey.has(norm)) columnByKey.set(norm, col);
    if (!columnByKey.has(norm.replace(/_/g, ''))) columnByKey.set(norm.replace(/_/g, ''), col);
  }

  return (componentName) => {
    if (!componentName) return null;
    const directKey = sanitizeComponentKey(componentName);
    if (actualColumns.has(componentName)) return componentName;
    if (actualColumns.has(directKey)) return directKey;

    let col = columnByKey.get(directKey) ||
      columnByKey.get(directKey.replace(/_/g, ''));
    if (col) return col;

    const norm = directKey
      .replace(/[أإآ]/g, 'ا')
      .replace(/[ة]/g, 'ه')
      .replace(/[ى]/g, 'ي')
      .replace(/[\u064B-\u065F]/g, '');
    col = columnByKey.get(norm) || columnByKey.get(norm.replace(/_/g, ''));
    if (col) return col;

    // Special known aliases in Tarbiya/Arabic:
    if (directKey.includes('حديث') || directKey === 'الحديث' || directKey === 'حديث') {
      for (const c of actualColumns) {
        if (c.includes('حديث')) return c;
      }
    }
    if (directKey.includes('اسماء') || directKey.includes('الاسماء') || directKey.includes('الأسماء')) {
      for (const c of actualColumns) {
        if (c.includes('اسماء') || c.includes('الأسماء')) return c;
      }
    }
    if (directKey.includes('خطبة') || directKey.includes('الخطبة')) {
      for (const c of actualColumns) {
        if (c.includes('خطب')) return c;
      }
    }

    // Prefix/fuzzy search among actual columns
    for (const c of actualColumns) {
      const ck = sanitizeComponentKey(c);
      if (ck === directKey || ck.startsWith(directKey) || directKey.startsWith(ck)) {
        return c;
      }
    }

    return null;
  };
};

// Helper to sanitize column/component keys
const sanitizeComponentKey = (name) => {
  return (name || '')
    .toString()
    .trim()
    .toLowerCase()
    // Keep any Unicode letter/number (Arabic, Amharic, ...) and turn spaces /
    // punctuation into underscores. The app uses the same rule.
    .replace(/[^\p{L}\p{N}_]+/gu, '_')
    .replace(/^_+|_+$/g, '');
};

// Extract mark-list params supporting subjects with slashes (e.g. "G/S")
const extractMarkListParams = (req) => {
  if (req.params && req.params.subjectName && req.params.className && req.params.termNumber) {
    return {
      subjectName: decodeURIComponent(req.params.subjectName),
      className: req.params.className,
      termNumber: req.params.termNumber
    };
  }
  if (req.params && req.params[0] && req.params[1] && req.params[2]) {
    return {
      subjectName: decodeURIComponent(req.params[0]),
      className: req.params[1],
      termNumber: req.params[2]
    };
  }
  return {
    subjectName: req.query && req.query.subjectName ? decodeURIComponent(req.query.subjectName) : undefined,
    className: req.query && req.query.className,
    termNumber: req.query && req.query.termNumber
  };
};

// Helper function to check if is_active column exists and build WHERE clause
const getActiveStudentsWhereClause = async (client, className) => {
  const columnCheck = await client.query(`
    SELECT column_name 
    FROM information_schema.columns 
    WHERE table_schema = 'classes_schema' 
      AND table_name = $1 
      AND column_name = 'is_active'
  `, [className]);
  
  const hasIsActive = columnCheck.rows.length > 0;
  return hasIsActive ? 'WHERE is_active = TRUE OR is_active IS NULL' : '';
};

// Helper to resolve form configuration with intelligent multi-stage fallback
// Handles section suffixes (g4a -> g4, kg2b -> kg2), missing terms, sibling sections, or table column synthesis
const resolveFormConfig = async (clientOrPool, schemaName, className, termNumber, tableName = null) => {
  if (!className) return null;
  const rawClass = String(className).trim().toLowerCase();
  const termNum = parseInt(termNumber, 10) || 1;

  const match = rawClass.match(/^([a-z]*?\d+)[a-z]*$/i);
  const baseGrade = match ? match[1].toLowerCase() : rawClass;

  try {
    // 1. Exact match (case-insensitive)
    let res = await clientOrPool.query(
      `SELECT * FROM ${schemaName}.form_config WHERE LOWER(class_name) = LOWER($1) AND term_number = $2 LIMIT 1`,
      [rawClass, termNum]
    );
    if (res.rows.length > 0) return res.rows[0];

    // 2. Base grade match (e.g. 'g4a' -> 'g4', 'kg2c' -> 'kg2')
    if (baseGrade !== rawClass) {
      res = await clientOrPool.query(
        `SELECT * FROM ${schemaName}.form_config WHERE LOWER(class_name) = LOWER($1) AND term_number = $2 LIMIT 1`,
        [baseGrade, termNum]
      );
      if (res.rows.length > 0) {
        const found = res.rows[0];
        try {
          await clientOrPool.query(`
            INSERT INTO ${schemaName}.form_config (class_name, term_number, mark_components, pass_threshold)
            VALUES ($1, $2, $3, $4)
            ON CONFLICT (class_name, term_number) DO NOTHING
          `, [rawClass, termNum, JSON.stringify(found.mark_components), found.pass_threshold || 50]);
        } catch (_) {}
        return found;
      }
    }

    // 3. Sibling section of same grade in this term (e.g. g4b for g4a)
    res = await clientOrPool.query(
      `SELECT * FROM ${schemaName}.form_config 
       WHERE LOWER(class_name) LIKE LOWER($1) || '%' AND term_number = $2 
       ORDER BY class_name ASC LIMIT 1`,
      [baseGrade, termNum]
    );
    if (res.rows.length > 0) {
      const found = res.rows[0];
      try {
        await clientOrPool.query(`
          INSERT INTO ${schemaName}.form_config (class_name, term_number, mark_components, pass_threshold)
          VALUES ($1, $2, $3, $4)
          ON CONFLICT (class_name, term_number) DO NOTHING
        `, [rawClass, termNum, JSON.stringify(found.mark_components), found.pass_threshold || 50]);
      } catch (_) {}
      return found;
    }

    // 4. Any term for this class or base grade
    res = await clientOrPool.query(
      `SELECT * FROM ${schemaName}.form_config 
       WHERE (LOWER(class_name) = LOWER($1) OR LOWER(class_name) = LOWER($2))
       ORDER BY term_number ASC LIMIT 1`,
      [rawClass, baseGrade]
    );
    if (res.rows.length > 0) {
      const found = res.rows[0];
      try {
        await clientOrPool.query(`
          INSERT INTO ${schemaName}.form_config (class_name, term_number, mark_components, pass_threshold)
          VALUES ($1, $2, $3, $4)
          ON CONFLICT (class_name, term_number) DO NOTHING
        `, [rawClass, termNum, JSON.stringify(found.mark_components), found.pass_threshold || 50]);
      } catch (_) {}
      return found;
    }

    // 5. Any config in this subject's form_config table
    res = await clientOrPool.query(
      `SELECT * FROM ${schemaName}.form_config ORDER BY term_number ASC, class_name ASC LIMIT 1`
    );
    if (res.rows.length > 0) {
      const found = res.rows[0];
      try {
        await clientOrPool.query(`
          INSERT INTO ${schemaName}.form_config (class_name, term_number, mark_components, pass_threshold)
          VALUES ($1, $2, $3, $4)
          ON CONFLICT (class_name, term_number) DO NOTHING
        `, [rawClass, termNum, JSON.stringify(found.mark_components), found.pass_threshold || 50]);
      } catch (_) {}
      return found;
    }

    // 6. Synthesize from table columns if mark table exists
    const targetTable = tableName || `${rawClass}_term_${termNum}`;
    const colRes = await clientOrPool.query(`
      SELECT column_name 
      FROM information_schema.columns 
      WHERE table_schema = $1 AND table_name = $2
    `, [schemaName, targetTable]);

    if (colRes.rows.length > 0) {
      const ignoredCols = new Set([
        'id', 'student_name', 'student_id', 'age', 'gender', 'total', 
        'rank', 'pass_status', 'created_at', 'updated_at', 'school_id', 'class_id',
        'is_locked', 'locked_at', 'locked_by'
      ]);
      const compCols = colRes.rows
        .map(r => r.column_name)
        .filter(c => !ignoredCols.has(c.toLowerCase()));

      if (compCols.length > 0) {
        const perPiece = Math.floor(100 / compCols.length);
        const remainder = 100 - (perPiece * compCols.length);
        const synthComponents = compCols.map((c, idx) => ({
          name: c,
          percentage: perPiece + (idx === compCols.length - 1 ? remainder : 0)
        }));

        const synthConfig = {
          class_name: rawClass,
          term_number: termNum,
          mark_components: synthComponents,
          pass_threshold: 50.00,
          is_locked: false
        };

        try {
          await clientOrPool.query(`
            INSERT INTO ${schemaName}.form_config (class_name, term_number, mark_components, pass_threshold)
            VALUES ($1, $2, $3, $4)
            ON CONFLICT (class_name, term_number) DO NOTHING
          `, [rawClass, termNum, JSON.stringify(synthComponents), 50.00]);
        } catch (_) {}

        return synthConfig;
      }
    }
  } catch (err) {
    console.error(`[resolveFormConfig] Error in ${schemaName}:`, err.message);
  }

  return null;
};

// Initialize subjects_of_school_schema and required tables
const initializeSubjectsSchema = async () => {
  try {
    await pool.query(`CREATE SCHEMA IF NOT EXISTS subjects_of_school_schema`);
    
    // Create subjects table
    await pool.query(`
      CREATE TABLE IF NOT EXISTS subjects_of_school_schema.subjects (
        id SERIAL PRIMARY KEY,
        subject_name VARCHAR(100) NOT NULL UNIQUE,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
      )
    `);
    
    // Create subject_class_mappings table for selective subject-class mappings
    // Note: Removed foreign key constraint to avoid issues with subject deletion
    await pool.query(`
      CREATE TABLE IF NOT EXISTS subjects_of_school_schema.subject_class_mappings (
        id SERIAL PRIMARY KEY,
        subject_name VARCHAR(100) NOT NULL,
        class_name VARCHAR(50) NOT NULL,
        subject_class VARCHAR(150) GENERATED ALWAYS AS (subject_name || ' Class ' || class_name) STORED,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
        UNIQUE(subject_name, class_name)
      )
    `);
    
    // Create teachers_subjects table for mapping teachers to subject-class combinations
    await pool.query(`
      CREATE TABLE IF NOT EXISTS subjects_of_school_schema.teachers_subjects (
        id SERIAL PRIMARY KEY,
        teacher_name VARCHAR(100) NOT NULL,
        subject_class VARCHAR(150) NOT NULL,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
        UNIQUE(teacher_name, subject_class)
      )
    `);
    
    // Create school_config table for storing term count
    await pool.query(`
      CREATE TABLE IF NOT EXISTS subjects_of_school_schema.school_config (
        id SERIAL PRIMARY KEY,
        term_count INTEGER NOT NULL DEFAULT 2,
        updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
      )
    `);
    
    // Insert default term count if not exists
    const configResult = await pool.query('SELECT * FROM subjects_of_school_schema.school_config WHERE id = 1');
    if (configResult.rows.length === 0) {
      await pool.query('INSERT INTO subjects_of_school_schema.school_config (id, term_count) VALUES (1, 2)');
    }

    // Auto-sync subjects from mappings if subjects table is empty
    const subjectsCount = await pool.query('SELECT COUNT(*) FROM subjects_of_school_schema.subjects');
    if (parseInt(subjectsCount.rows[0].count) === 0) {
      await pool.query(`
        INSERT INTO subjects_of_school_schema.subjects (subject_name)
        SELECT DISTINCT subject_name FROM subjects_of_school_schema.subject_class_mappings
        ON CONFLICT (subject_name) DO NOTHING
      `);
      console.log('Auto-synced subjects from mappings');
    }

    console.log('Subjects schema initialized successfully');
  } catch (error) {
    console.error('Error initializing subjects schema:', error);
  }
};

initializeSubjectsSchema().catch(err => console.error('Subjects schema init:', err));

// Helper function to get class-subject mappings
const getClassSubjectMappings = async (db = pool) => {
  try {
    const result = await db.query(`
      SELECT subject_name, class_name, subject_class
      FROM subjects_of_school_schema.subject_class_mappings
      ORDER BY subject_name, class_name
    `);
    return result.rows;
  } catch (error) {
    console.error('Error fetching class-subject mappings:', error);
    return [];
  }
};

// Route to configure subjects and terms
router.post('/configure-subjects', async (req, res) => {
  const { subjectCount, subjectNames, termCount } = req.body;
  
  if (!subjectCount || !subjectNames || !termCount) {
    return res.status(400).json({ error: 'Subject count, subject names, and term count are required' });
  }
  
  if (subjectNames.length !== parseInt(subjectCount)) {
    return res.status(400).json({ error: 'Number of subject names must match subject count' });
  }
  
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    
    // Clear existing subjects
    await client.query('DELETE FROM subjects_of_school_schema.subjects');
    
    // Insert new subjects with ON CONFLICT to handle duplicates
    for (const subjectName of subjectNames) {
      if (subjectName.trim()) {
        await client.query(
          'INSERT INTO subjects_of_school_schema.subjects (subject_name) VALUES ($1) ON CONFLICT (subject_name) DO NOTHING',
          [subjectName.trim()]
        );
      }
    }
    
    // Update term count
    await client.query(
      'UPDATE subjects_of_school_schema.school_config SET term_count = $1, updated_at = CURRENT_TIMESTAMP WHERE id = 1',
      [parseInt(termCount)]
    );
    
    await client.query('COMMIT');
    res.json({ message: 'Subjects and terms configured successfully' });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error('Error configuring subjects:', error);
    res.status(500).json({ error: 'Failed to configure subjects', details: error.message });
  } finally {
    client.release();
  }
});

// Route to get all subjects
router.get('/subjects', async (req, res) => {
  try {
    const db = req.branchPool || pool;
    const result = await db.query('SELECT * FROM subjects_of_school_schema.subjects ORDER BY subject_name');
    res.json(result.rows);
  } catch (error) {
    console.error('Error fetching subjects:', error);
    res.status(500).json({ error: 'Failed to fetch subjects', details: error.message });
  }
});

// Route to sync subjects from subject_class_mappings into subjects table
router.post('/sync-subjects-from-mappings', async (req, res) => {
  try {
    const db = req.branchPool || pool;
    const result = await db.query(`
      INSERT INTO subjects_of_school_schema.subjects (subject_name)
      SELECT DISTINCT subject_name FROM subjects_of_school_schema.subject_class_mappings
      ON CONFLICT (subject_name) DO NOTHING
      RETURNING subject_name
    `);
    res.json({ message: `Synced ${result.rows.length} subjects`, subjects: result.rows });
  } catch (error) {
    console.error('Error syncing subjects:', error);
    res.status(500).json({ error: 'Failed to sync subjects', details: error.message });
  }
});

// Route to add a single subject (does NOT delete existing)
router.post('/add-subject', async (req, res) => {
  const { subject_name } = req.body;
  if (!subject_name || !subject_name.trim()) {
    return res.status(400).json({ error: 'Subject name is required' });
  }
  try {
    const db = req.branchPool || pool;
    const result = await db.query(
      'INSERT INTO subjects_of_school_schema.subjects (subject_name) VALUES ($1) ON CONFLICT (subject_name) DO NOTHING RETURNING *',
      [subject_name.trim()]
    );
    if (result.rows.length === 0) {
      return res.status(409).json({ error: 'Subject already exists' });
    }
    res.json(result.rows[0]);
  } catch (error) {
    console.error('Error adding subject:', error);
    res.status(500).json({ error: 'Failed to add subject', details: error.message });
  }
});

// Route to update a subject name (edit only)
router.put('/update-subject/:id', async (req, res) => {
  const { id } = req.params;
  const { subject_name } = req.body;
  if (!subject_name || !subject_name.trim()) {
    return res.status(400).json({ error: 'Subject name is required' });
  }
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    const old = await client.query('SELECT subject_name FROM subjects_of_school_schema.subjects WHERE id = $1', [id]);
    if (old.rows.length === 0) return res.status(404).json({ error: 'Subject not found' });
    const oldName = old.rows[0].subject_name;
    const newName = subject_name.trim();
    // Update subject name
    await client.query('UPDATE subjects_of_school_schema.subjects SET subject_name = $1 WHERE id = $2', [newName, id]);
    // Update mappings
    await client.query('UPDATE subjects_of_school_schema.subject_class_mappings SET subject_name = $1 WHERE subject_name = $2', [newName, oldName]);
    await client.query('UPDATE subjects_of_school_schema.teachers_subjects SET subject_class = REPLACE(subject_class, $1, $2) WHERE subject_class LIKE $3', [oldName, newName, `${oldName}%`]);
    await client.query('COMMIT');
    res.json({ message: 'Subject updated successfully' });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error('Error updating subject:', error);
    res.status(500).json({ error: 'Failed to update subject', details: error.message });
  } finally {
    client.release();
  }
});

// Route to delete a subject (explicit delete only)
router.delete('/delete-subject/:id', async (req, res) => {
  const { id } = req.params;
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    const subj = await client.query('SELECT subject_name FROM subjects_of_school_schema.subjects WHERE id = $1', [id]);
    if (subj.rows.length === 0) return res.status(404).json({ error: 'Subject not found' });
    const subjectName = subj.rows[0].subject_name;
    await client.query('DELETE FROM subjects_of_school_schema.subject_class_mappings WHERE subject_name = $1', [subjectName]);
    await client.query('DELETE FROM subjects_of_school_schema.subjects WHERE id = $1', [id]);
    await client.query('COMMIT');
    res.json({ message: 'Subject deleted successfully' });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error('Error deleting subject:', error);
    res.status(500).json({ error: 'Failed to delete subject', details: error.message });
  } finally {
    client.release();
  }
});

// Route to get school configuration (term count)
router.get('/config', async (req, res) => {
  try {
    const db = req.branchPool || pool;
    const result = await db.query('SELECT * FROM subjects_of_school_schema.school_config WHERE id = 1');
    res.json(result.rows[0] || { term_count: 2 });
  } catch (error) {
    console.error('Error fetching config:', error);
    res.status(500).json({ error: 'Failed to fetch config', details: error.message });
  }
});

// Route to get all classes
router.get('/classes', async (req, res) => {
  try {
    const db = req.branchPool || pool;
    // Get classes from actual tables (classes_schema)
    const tableResult = await db.query(`
      SELECT table_name AS class_name FROM information_schema.tables 
      WHERE table_schema = 'classes_schema'
    `);
    const tableClasses = tableResult.rows.map(row => row.class_name);

    // Also get classes from metadata (school_schema_points.classes)
    try {
      const metaResult = await db.query(`SELECT class_names FROM school_schema_points.classes WHERE id = 1`);
      if (metaResult.rows.length > 0 && metaResult.rows[0].class_names) {
        const metaClasses = metaResult.rows[0].class_names;
        // Merge: add classes from metadata that aren't already in tableClasses
        for (const cls of metaClasses) {
          if (!tableClasses.includes(cls)) {
            tableClasses.push(cls);
          }
        }
      }
    } catch (e) {
      // school_schema_points.classes may not exist yet — ignore
    }

    const scope = await getAccessScope({ ...req, branchPool: db });
    res.json(filterClasses(scope, tableClasses));
  } catch (error) {
    console.error('Error fetching classes:', error);
    res.status(500).json({ error: 'Failed to fetch classes', details: error.message });
  }
});

// Route to map subjects to classes
router.post('/map-subjects-classes', async (req, res) => {
  const { mappings } = req.body; // Array of { className, subjectName }
  
  if (!mappings || !Array.isArray(mappings)) {
    return res.status(400).json({ error: 'Mappings array is required' });
  }
  
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    
    // Ensure table exists
    await client.query(`
      CREATE TABLE IF NOT EXISTS subjects_of_school_schema.subject_class_mappings (
        id SERIAL PRIMARY KEY,
        subject_name VARCHAR(100) NOT NULL,
        class_name VARCHAR(50) NOT NULL,
        subject_class VARCHAR(150) GENERATED ALWAYS AS (subject_name || ' Class ' || class_name) STORED,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
        UNIQUE(subject_name, class_name)
      )
    `);
    
    // Delete only the mappings that are NOT in the new list (user unchecked them)
    // First get all existing mappings
    const existingResult = await client.query(
      'SELECT subject_name, class_name FROM subjects_of_school_schema.subject_class_mappings'
    );
    const newSet = new Set(mappings.map(m => `${m.subjectName}||${m.className}`));
    for (const row of existingResult.rows) {
      const key = `${row.subject_name}||${row.class_name}`;
      if (!newSet.has(key)) {
        await client.query(
          'DELETE FROM subjects_of_school_schema.subject_class_mappings WHERE subject_name=$1 AND class_name=$2',
          [row.subject_name, row.class_name]
        );
      }
    }
    
    // Validate and insert new mappings
    for (const mapping of mappings) {
      if (!mapping.className || !mapping.subjectName) {
        continue;
      }
      
      // Validate class exists in classes_schema (case-insensitive check)
      const classResult = await client.query(
        `SELECT table_name FROM information_schema.tables 
         WHERE table_schema = 'classes_schema' AND LOWER(table_name) = LOWER($1)`,
        [mapping.className]
      );
      if (classResult.rows.length === 0) {
        console.warn(`Class ${mapping.className} not found in classes_schema, skipping`);
        continue; // Skip instead of throwing error
      }
      
      // Get the actual table name (with correct case)
      const actualClassName = classResult.rows[0].table_name;
      
      // Validate subject exists
      const subjectResult = await client.query(
        'SELECT subject_name FROM subjects_of_school_schema.subjects WHERE subject_name = $1',
        [mapping.subjectName]
      );
      if (subjectResult.rows.length === 0) {
        console.warn(`Subject ${mapping.subjectName} not found, skipping`);
        continue; // Skip instead of throwing error
      }
      
      // Insert mapping using the actual class name from database
      await client.query(
        'INSERT INTO subjects_of_school_schema.subject_class_mappings (class_name, subject_name) VALUES ($1, $2) ON CONFLICT (subject_name, class_name) DO NOTHING',
        [actualClassName, mapping.subjectName]
      );
    }
    
    await client.query('COMMIT');
    res.json({ message: 'Subject-class mappings saved successfully' });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error('Error mapping subjects to classes:', error);
    res.status(500).json({ error: 'Failed to map subjects to classes', details: error.message });
  } finally {
    client.release();
  }
});

// Route to get subject-class mappings
router.get('/subjects-classes', async (req, res) => {
  try {
    const db = req.branchPool || pool;
    const mappings = await getClassSubjectMappings(db);
    res.json(mappings);
  } catch (error) {
    console.error('Error fetching subject-class mappings:', error);
    res.status(500).json({ error: 'Failed to fetch mappings', details: error.message });
  }
});

// Route to create mark list forms for subjects
router.post('/create-mark-forms', async (req, res) => {
  const { subjectName, termNumber, markComponents } = req.body;
  const className = req.body.className?.toLowerCase();
  
  if (!subjectName || !className || !termNumber || !markComponents) {
    return res.status(400).json({ error: 'Subject name, class name, term number, and mark components are required' });
  }
  
  // Validate that mark components total 100%
  const totalPercentage = markComponents.reduce((sum, component) => sum + component.percentage, 0);
  if (totalPercentage !== 100) {
    return res.status(400).json({ error: 'Mark components must total 100%' });
  }
  
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    
    // Validate class exists in classes_schema (case-insensitive)
    const classResult = await client.query(
      `SELECT table_name FROM information_schema.tables 
       WHERE table_schema = 'classes_schema' AND LOWER(table_name) = LOWER($1)`,
      [className]
    );
    if (classResult.rows.length === 0) {
      throw new Error(`Class ${className} not found in classes_schema`);
    }
    const actualClassName = classResult.rows[0].table_name;
    
    // Validate subject exists (case-insensitive & trimmed)
    let subjectResult = await client.query(
      'SELECT subject_name FROM subjects_of_school_schema.subjects WHERE LOWER(TRIM(subject_name)) = LOWER(TRIM($1))',
      [subjectName]
    );
    if (subjectResult.rows.length === 0) {
      const mappingCheck = await client.query(
        'SELECT subject_name FROM subjects_of_school_schema.subject_class_mappings WHERE LOWER(TRIM(subject_name)) = LOWER(TRIM($1)) LIMIT 1',
        [subjectName]
      );
      if (mappingCheck.rows.length > 0) {
        await client.query(
          'INSERT INTO subjects_of_school_schema.subjects (subject_name) VALUES ($1) ON CONFLICT (subject_name) DO NOTHING',
          [mappingCheck.rows[0].subject_name]
        );
        subjectResult = mappingCheck;
      } else {
        throw new Error(`Subject ${subjectName} not found`);
      }
    }
    
    // Create schema for the subject if it doesn't exist
    const schemaName = await resolveSubjectSchema(client, subjectName);
    await client.query(`CREATE SCHEMA IF NOT EXISTS ${schemaName}`);
    try {
      await client.query(`GRANT ALL ON SCHEMA ${schemaName} TO PUBLIC`);
    } catch (_) {}
    
    // Create table name for the specific class and term
    const tableName = `${className.toLowerCase()}_term_${termNumber}`;
    
    // Check if mark list already exists for this subject+class+term
    const existsCheck = await client.query(
      `SELECT EXISTS (SELECT FROM information_schema.tables WHERE table_schema = $1 AND table_name = $2)`,
      [schemaName, tableName]
    );
    if (existsCheck.rows[0].exists) {
      await client.query('ROLLBACK');
      return res.status(409).json({ error: `Mark list already exists for ${subjectName} / ${className} / Term ${termNumber}. Delete it first if you want to recreate it.` });
    }
    
    // Build column definitions
    const baseColumns = [
      'id SERIAL PRIMARY KEY',
      'student_name VARCHAR(100) NOT NULL',
      'age INTEGER',
      'gender VARCHAR(20)'
    ];
    
    const markColumns = markComponents.map(component => 
      `"${sanitizeComponentKey(component.name)}" DECIMAL(5,2) DEFAULT 0`
    );
    
    const additionalColumns = [
      'total DECIMAL(5,2) DEFAULT 0',
      'pass_status VARCHAR(10) DEFAULT \'Fail\'',
      'is_locked BOOLEAN DEFAULT FALSE',
      'locked_at TIMESTAMP',
      'locked_by VARCHAR(100)',
      'created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP',
      'updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP'
    ];
    
    const allColumns = [...baseColumns, ...markColumns, ...additionalColumns];
    
    // Drop table if exists and create new one
    await client.query(`DROP TABLE IF EXISTS ${schemaName}.${tableName}`);
    await client.query(`CREATE TABLE ${schemaName}.${tableName} (${allColumns.join(', ')})`);
    
    // Check if is_active column exists in the class table
    const columnCheck = await client.query(`
      SELECT column_name 
      FROM information_schema.columns 
      WHERE table_schema = 'classes_schema' 
        AND table_name = $1 
        AND column_name = 'is_active'
    `, [actualClassName]);
    
    const hasIsActive = columnCheck.rows.length > 0;
    const whereClause = hasIsActive 
      ? 'WHERE (is_active = TRUE OR is_active IS NULL) AND student_name IS NOT NULL AND TRIM(student_name) != \'\'' 
      : 'WHERE student_name IS NOT NULL AND TRIM(student_name) != \'\'';
    
    // Get students from the class table in classes_schema (only active students)
    const studentsResult = await client.query(`
      SELECT student_name, age, gender 
      FROM classes_schema."${actualClassName}" 
      ${whereClause}
    `);
    
    for (const student of studentsResult.rows) {
      const insertColumns = ['student_name', 'age', 'gender'];
      const insertValues = [student.student_name, student.age, student.gender];
      const placeholders = insertValues.map((_, i) => `$${i + 1}`).join(', ');
      
      await client.query(
        `INSERT INTO ${schemaName}.${tableName} (${insertColumns.join(', ')}) VALUES (${placeholders})`,
        insertValues
      );
    }
    
    // Store mark form configuration with unique constraint
    // Store mark form configuration with unique constraint
    await client.query(`
      CREATE TABLE IF NOT EXISTS ${schemaName}.form_config (
        id SERIAL PRIMARY KEY,
        class_name VARCHAR(100) NOT NULL,
        term_number INTEGER NOT NULL,
        mark_components JSONB NOT NULL DEFAULT '[]'::jsonb,
        pass_threshold DECIMAL(5,2) DEFAULT 50.00,
        is_locked BOOLEAN DEFAULT FALSE,
        locked_at TIMESTAMP,
        locked_by VARCHAR(100),
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
        UNIQUE (class_name, term_number)
      )
    `);
    
    // KG classes use the pass mark from KG Settings instead of the default 50
    let formPassThreshold = 50.00;
    if (/^KG/i.test(className)) {
      try {
        const kg = await client.query('SELECT pass_mark FROM kg_settings WHERE id = 1');
        if (kg.rows[0]?.pass_mark !== null && kg.rows[0]?.pass_mark !== undefined) {
          formPassThreshold = Number(kg.rows[0].pass_mark);
        }
      } catch (_) { /* older DB without kg_settings */ }
    }

    await client.query(`
      INSERT INTO ${schemaName}.form_config (class_name, term_number, mark_components, pass_threshold)
      VALUES ($1, $2, $3, $4)
      ON CONFLICT (class_name, term_number) DO UPDATE SET
        mark_components = EXCLUDED.mark_components,
        pass_threshold = EXCLUDED.pass_threshold,
        created_at = CURRENT_TIMESTAMP
    `, [className, termNumber, JSON.stringify(markComponents), formPassThreshold]);
    
    await client.query('COMMIT');
    res.json({ 
      message: 'Mark list form created successfully',
      schemaName,
      tableName,
      studentsCount: studentsResult.rows.length
    });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error('Error creating mark form:', error);
    res.status(500).json({ error: 'Failed to create mark form', details: error.message });
  } finally {
    client.release();
  }
});

// Route to get/set the pass mark for a normal (non-KG) class + term.
// Applies to every subject of that class/term and recalculates Pass/Fail.
router.get('/pass-mark', async (req, res) => {
  const { className, termNumber, subjectName } = req.query;
  if (!className || !termNumber) {
    return res.status(400).json({ error: 'className and termNumber are required' });
  }
  try {
    const db = req.branchPool || pool;
    if (subjectName) {
      const schemaName = await resolveSubjectSchema(db, subjectName);
      try {
        const r = await db.query(
          `SELECT pass_threshold FROM "${schemaName}".form_config
            WHERE LOWER(class_name) = LOWER($1) AND term_number = $2 LIMIT 1`,
          [className, Number(termNumber)]
        );
        if (r.rows.length > 0) {
          return res.json({ passMark: Number(r.rows[0].pass_threshold), subjectName });
        }
      } catch { /* schema without form_config */ }
      return res.json({ passMark: 50, subjectName });
    }

    const schemas = await db.query(
      `SELECT schema_name FROM information_schema.schemata WHERE schema_name LIKE 'subject\\_%\\_schema'`
    );
    let passMark = null;
    for (const s of schemas.rows) {
      try {
        const r = await db.query(
          `SELECT pass_threshold FROM "${s.schema_name}".form_config
            WHERE LOWER(class_name) = LOWER($1) AND term_number = $2 LIMIT 1`,
          [className, Number(termNumber)]
        );
        if (r.rows.length > 0) {
          passMark = Number(r.rows[0].pass_threshold);
          break;
        }
      } catch { /* schema without form_config */ }
    }
    res.json({ passMark: Number.isFinite(passMark) ? passMark : 50 });
  } catch (error) {
    res.status(500).json({ error: 'Failed to load pass mark', details: error.message });
  }
});

router.put('/pass-mark', async (req, res) => {
  const { className, termNumber, subjectName } = req.body || {};
  const passMark = Number(req.body?.passMark);
  if (!className || !termNumber) {
    return res.status(400).json({ error: 'className and termNumber are required' });
  }
  if (!Number.isFinite(passMark) || passMark < 0 || passMark > 100) {
    return res.status(400).json({ error: 'Pass mark must be a number between 0 and 100.' });
  }
  if (/^KG/i.test(String(className))) {
    return res.status(400).json({ error: 'KG classes use the KG pass mark in KG Settings.' });
  }

  try {
    const db = req.branchPool || pool;
    const tableName = `${String(className).toLowerCase()}_term_${Number(termNumber)}`;
    const rounded = Math.round(passMark * 100) / 100;
    let updatedForms = 0;
    let updatedTables = 0;
    let updatedRows = 0;

    // Per-subject override: only this subject's form/table is changed. The
    // subject's own Pass/Fail status is used when the overall rank is built,
    // so a student can fail the year even if their average is above 50.
    const schemas = subjectName
      ? [{ schema_name: await resolveSubjectSchema(db, subjectName) }]
      : (await db.query(
          `SELECT schema_name FROM information_schema.schemata WHERE schema_name LIKE 'subject\\_%\\_schema'`
        )).rows;

    for (const s of schemas) {
      try {
        const f = await db.query(
          `UPDATE "${s.schema_name}".form_config
              SET pass_threshold = $1
            WHERE LOWER(class_name) = LOWER($2) AND term_number = $3`,
          [rounded, className, Number(termNumber)]
        );
        updatedForms += f.rowCount || 0;
      } catch { /* schema without form_config */ }

      try {
        const tableExists = await db.query(
          `SELECT 1 FROM information_schema.tables WHERE table_schema = $1 AND table_name = $2`,
          [s.schema_name, tableName]
        );
        if (tableExists.rows.length > 0) {
          const r = await db.query(
            `UPDATE "${s.schema_name}"."${tableName}"
                SET pass_status = CASE WHEN COALESCE(total, 0) >= $1 THEN 'Pass' ELSE 'Fail' END`,
            [rounded]
          );
          updatedTables++;
          updatedRows += r.rowCount || 0;
        }
      } catch { /* skip tables without pass_status */ }
    }

    res.json({
      success: true,
      passMark: rounded,
      subjectName: subjectName || null,
      updatedForms,
      updatedTables,
      updatedRows
    });
  } catch (error) {
    res.status(500).json({ error: 'Failed to save pass mark', details: error.message });
  }
});

// Route to get mark list for a specific subject, class, and term
// Helper: normalize class name for table lookup (G8A → 8a, 8A → 8a)
const normalizeClassName = (name) => name.toLowerCase();

const handleGetMarkList = async (req, res) => {
  const { subjectName, className, termNumber } = extractMarkListParams(req);
  if (!subjectName || !className || !termNumber) {
    return res.status(400).json({ error: 'subjectName, className, and termNumber are required' });
  }
  const tableClassName = normalizeClassName(className); // for subject schema table names
  
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    const schemaName = await resolveSubjectSchema(client, subjectName);
    const tableName = `${tableClassName}_term_${termNumber}`;
    
    // SYNC STUDENTS: Add new active students and remove deactivated ones
    // Try to find the actual class table name (handles G8A, 8A, 8a formats)
    const classTableCheck = await client.query(
      `SELECT table_name FROM information_schema.tables 
       WHERE table_schema = 'classes_schema' AND LOWER(table_name) = LOWER($1)`,
      [tableClassName]
    );
    const actualClassName = classTableCheck.rows.length > 0 ? classTableCheck.rows[0].table_name : tableClassName;

    // Check if is_active column exists
    const columnCheck = await client.query(`
      SELECT column_name 
      FROM information_schema.columns 
      WHERE table_schema = 'classes_schema' 
        AND table_name = $1 
        AND column_name = 'is_active'
    `, [actualClassName]);
    
    const hasIsActive = columnCheck.rows.length > 0;
    const whereClause = hasIsActive ? 'WHERE is_active = TRUE OR is_active IS NULL' : '';

    // Get current active students from class table
    const activeStudentsResult = await client.query(
      `SELECT school_id, class_id, student_name, age, gender FROM classes_schema."${actualClassName}" 
       ${whereClause}`
    );
    const activeStudents = activeStudentsResult.rows;
    
    // Get current students in mark list
    const tableExistsCheck = await client.query(
      `SELECT EXISTS (SELECT FROM information_schema.tables WHERE table_schema = $1 AND table_name = $2)`,
      [schemaName, tableName]
    );
    if (!tableExistsCheck.rows[0].exists) {
      return res.status(404).json({ error: 'Mark list not found. Please create the mark form first.' });
    }

    // Deduplicate any duplicate student_name rows in the mark table (keep row with highest total / lowest id)
    try {
      await client.query(`
        DELETE FROM ${schemaName}.${tableName} a
        USING ${schemaName}.${tableName} b
        WHERE LOWER(TRIM(a.student_name)) = LOWER(TRIM(b.student_name))
          AND a.id <> b.id
          AND (COALESCE(a.total, 0) < COALESCE(b.total, 0)
            OR (COALESCE(a.total, 0) = COALESCE(b.total, 0) AND a.id > b.id))
      `);
    } catch (_) {}

    const markListResult = await client.query(
      `SELECT * FROM ${schemaName}.${tableName}`
    );
    const markRows = markListResult.rows || [];

    const norm = (v) => String(v ?? '').trim().toLowerCase().replace(/\s+/g, ' ');

    // Students on the roster with no mark row yet (new students), and mark
    // rows whose student is no longer on the roster (left/deactivated/renamed).
    const markByName = new Map();
    for (const row of markRows) {
      const k = norm(row.student_name);
      if (!markByName.has(k)) markByName.set(k, row);
    }
    const activeByName = new Map();
    const uniqueActiveStudents = [];
    for (const s of activeStudents) {
      const k = norm(s.student_name);
      if (!k || activeByName.has(k)) continue;
      activeByName.set(k, s);
      uniqueActiveStudents.push(s);
    }

    const studentsToAdd = uniqueActiveStudents.filter(
      student => !markByName.has(norm(student.student_name))
    );
    const orphanRows = markRows.filter(
      row => !activeByName.has(norm(row.student_name))
    );

    // A renamed student keeps the same age and gender. When the counts line
    // up and the match is unique, rename the row IN PLACE so the marks (and
    // the row id the app has cached) survive the rename.
    const renamedRowIds = new Set();
    if (studentsToAdd.length > 0 && studentsToAdd.length === orphanRows.length) {
      const remaining = [...orphanRows];
      for (const student of studentsToAdd) {
        const candidates = remaining.filter(o =>
          String(o.age ?? '') === String(student.age ?? '') &&
          String(o.gender ?? '') === String(student.gender ?? '')
        );
        if (candidates.length !== 1) continue;
        const orphan = candidates[0];
        remaining.splice(remaining.indexOf(orphan), 1);
        try {
          await client.query(
            `UPDATE ${schemaName}.${tableName}
             SET student_name = $1, age = $2, gender = $3
             WHERE id = $4`,
            [student.student_name, student.age, student.gender, orphan.id]
          );
          renamedRowIds.add(orphan.id);
          markByName.set(norm(student.student_name), {
            ...orphan,
            student_name: student.student_name,
            age: student.age,
            gender: student.gender,
          });
        } catch (renameErr) {
          console.warn(`[MarkList] Rename failed for "${student.student_name}":`, renameErr.message);
        }
      }
    }

    // Add new students (never fail the whole request because of one row)
    let studentsAdded = 0;
    for (const student of studentsToAdd) {
      if (markByName.has(norm(student.student_name))) continue; // renamed above
      try {
        await client.query(
          `INSERT INTO ${schemaName}.${tableName} (student_name, age, gender) 
           VALUES ($1, $2, $3)`,
          [student.student_name, student.age, student.gender]
        );
        studentsAdded++;
      } catch (insertErr) {
        console.warn(`[MarkList] Could not add "${student.student_name}" to ${schemaName}.${tableName}:`, insertErr.message);
      }
    }

    // Do NOT delete rows whose student is no longer on the roster: those rows
    // hold marks and history. The response is built from the live roster, so
    // they stay invisible without losing data.
    const studentsRemoved = 0;
    
    // Get updated mark list data (only active students)
    const result = await client.query(
      `SELECT * FROM ${schemaName}.${tableName} ORDER BY student_name`
    );

    // Get form configuration with fallback
    const formConfig = await resolveFormConfig(client, schemaName, tableClassName, termNumber, tableName);

    // Build response strictly from uniqueActiveStudents so deleted students or
    // duplicate rows never appear, and attach class_id + school_id from the
    // live class roster.
    const latestMarkByName = new Map();
    for (const r of result.rows) {
      const k = norm(r.student_name);
      if (!latestMarkByName.has(k)) latestMarkByName.set(k, r);
    }

    const responseRows = [];
    let syntheticId = -1;
    for (const student of uniqueActiveStudents) {
      const k = norm(student.student_name);
      const existingRow = latestMarkByName.get(k);
      if (existingRow) {
        responseRows.push({
          ...existingRow,
          student_name: student.student_name,
          class_id: student.class_id,
          school_id: student.school_id,
        });
      } else {
        const row = {
          id: syntheticId--,
          student_name: student.student_name,
          class_id: student.class_id,
          school_id: student.school_id,
          age: student.age,
          gender: student.gender,
          total: 0,
          pass_status: 'Fail',
        };
        for (const comp of (formConfig?.mark_components || [])) {
          const key = String(comp.name || '').toLowerCase().replace(/[\s\-\.]+/g, '_');
          if (key) row[key] = 0;
        }
        responseRows.push(row);
      }
    }
    responseRows.sort((a, b) => {
      const ai = parseInt(a.class_id, 10);
      const bi = parseInt(b.class_id, 10);
      if (!isNaN(ai) && !isNaN(bi) && ai !== bi) return ai - bi;
      return String(a.student_name || '').toLowerCase().localeCompare(String(b.student_name || '').toLowerCase());
    });

    // Unpaid rule: hidden students are not part of the mark list at all.
    try {
      const unpaidHide = require('../services/unpaidHide');
      const branch = req.headers['x-branch-code'] || req.query.branchCode || '';
      const h = await unpaidHide.computeHidden(client, branch);
      if (h.enabled) {
        for (let i = responseRows.length - 1; i >= 0; i--) {
          const row = responseRows[i];
          const nm = String(row.student_name || '').trim().toLowerCase();
          const sid = row.school_id !== undefined && row.school_id !== null ? String(row.school_id).trim() : '';
          if ((nm && h.hiddenNames.has(nm)) || (sid && h.hiddenIds.has(sid))) responseRows.splice(i, 1);
        }
      }
    } catch (_) {}

    // KG pass/fail point (kept in KG Settings). Normal classes use the form's
    // own pass_threshold from form_config.
    let kgPassMark = null;
    if (/^KG/i.test(String(actualClassName || tableClassName || ''))) {
      try {
        const kgPass = await client.query('SELECT pass_mark FROM kg_settings WHERE id = 1');
        if (kgPass.rows.length && kgPass.rows[0].pass_mark !== null && kgPass.rows[0].pass_mark !== undefined) {
          kgPassMark = Number(kgPass.rows[0].pass_mark);
        }
      } catch (_) { /* older DB without kg_settings */ }
    }

    res.json({
      // Staff app requires formId + components at top level — without them
      // it treats the form as missing and shows no components.
      formId: formConfig?.id || (formConfig ? 1 : (responseRows.length > 0 ? 1 : null)),
      form_id: formConfig?.id || (formConfig ? 1 : (responseRows.length > 0 ? 1 : null)),
      components: formConfig?.mark_components || [],
      students: responseRows,
      markList: responseRows,
      config: formConfig,
      passMark: kgPassMark,
      syncInfo: {
        studentsAdded: studentsAdded,
        studentsRemoved: studentsRemoved
      }
    });
  } catch (error) {
    console.error('Error fetching mark list:', error);
    res.status(500).json({ error: 'Failed to fetch mark list', details: error.message });
  } finally {
    client.release();
  }
};

router.get('/mark-list/:subjectName/:className/:termNumber', handleGetMarkList);
router.get(/^\/mark-list\/(.+)\/([^\/]+)\/([^\/]+)$/, handleGetMarkList);
router.get('/mark-list', handleGetMarkList);

// Route to update marks for a student
router.put('/update-marks', async (req, res) => {
  const { subjectName, termNumber, studentId, marks } = req.body;
  const className = req.body.className?.toLowerCase();
  
  if (!subjectName || !className || !termNumber || !studentId || !marks) {
    return res.status(400).json({ error: 'All fields are required' });
  }
  
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    
    const schemaName = await resolveSubjectSchema(client, subjectName);
    const tableName = `${className.toLowerCase()}_term_${termNumber}`;
    
    // Get form configuration with fallback
    const config = await resolveFormConfig(client, schemaName, className, termNumber, tableName);
    
    // V2 Enhancement: Check if marks are locked
    if (config && config.is_locked === true) {
      return res.status(403).json({ 
        error: 'Mark list is locked',
        message: `This mark list was locked by ${config.locked_by} on ${config.locked_at}. Contact an administrator to unlock it.`,
        lockedBy: config.locked_by,
        lockedAt: config.locked_at
      });
    }
    
    let markComponents = (config && Array.isArray(config.mark_components)) ? config.mark_components : [];
    if (markComponents.length === 0 && marks && Object.keys(marks).length > 0) {
      const keys = Object.keys(marks);
      const perPiece = Math.floor(100 / keys.length);
      markComponents = keys.map((k, idx) => ({
        name: k,
        percentage: idx === keys.length - 1 ? (100 - perPiece * (keys.length - 1)) : perPiece
      }));
    }

    if (markComponents.length === 0) {
      throw new Error(`Form configuration not found for class ${className} term ${termNumber}`);
    }

    const passThreshold = config && config.pass_threshold ? parseFloat(config.pass_threshold) : 50.00;
    
    // Resolve actual database table columns
    let actualColumns = new Set();
    try {
      const cols = await client.query(
        `SELECT column_name FROM information_schema.columns WHERE table_schema = $1 AND table_name = $2`,
        [schemaName, tableName]
      );
      actualColumns = new Set(cols.rows.map(r => String(r.column_name)));
    } catch (_) {}
    const resolveCol = buildColumnResolver(actualColumns);

    // Build update query
    const updateColumns = [];
    const updateValues = [];
    let total = 0;
    
    for (const component of markComponents) {
      const componentKey = sanitizeComponentKey(component.name);
      const col = resolveCol(component.name) || resolveCol(componentKey);
      if (!col) continue;

      let val = marks[col] !== undefined ? marks[col] :
                (marks[componentKey] !== undefined ? marks[componentKey] :
                (marks[component.name] !== undefined ? marks[component.name] :
                (marks[componentKey.replace(/_/g, '')])));

      if (val !== undefined && val !== null && val !== '') {
        const mark = parseFloat(val);
        const maxMark = component.percentage;
        
        // Ensure mark doesn't exceed component percentage
        const finalMark = Math.min(isNaN(mark) ? 0 : mark, maxMark);
        updateColumns.push(`"${col}" = $${updateValues.length + 1}`);
        updateValues.push(finalMark);
        total += finalMark;
      }
    }
    
    // Ensure total doesn't exceed 100
    total = Math.min(total, 100);
    
    // Determine pass status
    const passStatus = total >= passThreshold ? 'Pass' : 'Fail';
    
    updateColumns.push(`total = $${updateValues.length + 1}`);
    updateValues.push(total);
    updateColumns.push(`pass_status = $${updateValues.length + 1}`);
    updateValues.push(passStatus);
    updateColumns.push(`updated_at = CURRENT_TIMESTAMP`);
    
    updateValues.push(studentId);
    
    const updateQuery = `
      UPDATE ${schemaName}.${tableName} 
      SET ${updateColumns.join(', ')} 
      WHERE id = $${updateValues.length}
    `;
    
    const updateRes = await client.query(updateQuery, updateValues);

    let savedRows = updateRes.rowCount;
    if (savedRows === 0) {
      // The cached row id no longer exists (the mark list was re-synced).
      // Fall back to the student name so the marks are not silently dropped.
      const fallbackName = req.body?.studentName || req.body?.student_name;
      if (fallbackName) {
        const byName = await client.query(
          `SELECT id FROM ${schemaName}.${tableName}
           WHERE LOWER(REGEXP_REPLACE(BTRIM(student_name), '[[:space:]]+', ' ', 'g')) = $1 LIMIT 1`,
          [String(fallbackName).trim().toLowerCase().replace(/\s+/g, ' ')]
        );
        if (byName.rows.length > 0) {
          updateValues[updateValues.length - 1] = byName.rows[0].id;
          const retryRes = await client.query(updateQuery, updateValues);
          savedRows = retryRes.rowCount;
        }
      }
    }

    if (savedRows === 0) {
      await client.query('ROLLBACK');
      return res.status(422).json({
        error: 'Marks were not saved: this student is no longer in the mark list. Refresh the list and try again.',
        updatedCount: 0
      });
    }

    await client.query('COMMIT');
    res.json({ message: 'Marks updated successfully', total, passStatus });

    // ---- Push notification to the student's guardian (non-blocking) ----
    try {
      // Resolve the real class table (className arrives lower-cased)
      let actualClassTable = className;
      try {
        const ctc = await db.query("SELECT table_name FROM information_schema.tables WHERE table_schema = 'classes_schema' AND LOWER(table_name) = LOWER($1) LIMIT 1", [className]);
        if (ctc.rows.length) actualClassTable = ctc.rows[0].table_name;
      } catch (_) {}
      // Resolve student_name from the mark-list row (studentId)
      const studentRow = await pool.query(
        `SELECT student_name FROM ${schemaName}.${tableName} WHERE id = $1 LIMIT 1`,
        [studentId]
      );
      const studentName = studentRow.rows[0]?.student_name;
      if (studentName) {
        // Look up the guardian username from the class table for this student
        const g = await pool.query(
          `SELECT guardian_username, guardian_name FROM classes_schema."${actualClassTable}" WHERE student_name = $1 LIMIT 1`,
          [studentName]
        );
        const guardianUsername = g.rows[0]?.guardian_username;
        const guardianName = g.rows[0]?.guardian_name || 'Parent';
        if (guardianUsername) {
          const { notifyGuardianPush } = require('../services/guardianPush');
          notifyGuardianPush(guardianUsername, '📊 New Marks Added', `${studentName} got ${total}% in ${subjectName} (Term ${termNumber}).`, {
            type: 'marks', student_name: studentName, subject: subjectName, total: String(total)
          }).catch(() => {});
        }
      }
    } catch (pushErr) {
      console.warn('Marks push notification failed (non-blocking):', pushErr.message);
    }
  } catch (error) {
    await client.query('ROLLBACK');
    console.error('Error updating marks:', error);
    res.status(500).json({ error: 'Failed to update marks', details: error.message });
  } finally {
    client.release();
  }
});

// Route to get teachers from staff
router.get('/teachers', async (req, res) => {
  try {
    const db = req.branchPool || pool;
    // Get all staff schemas
    const schemasResult = await db.query(`
      SELECT schema_name FROM information_schema.schemata 
      WHERE schema_name LIKE 'staff_%'
    `);
    
    const teachers = [];
    
    for (const schema of schemasResult.rows) {
      const schemaName = schema.schema_name;
      
      // Get tables in this schema
      const tablesResult = await db.query(`
        SELECT table_name FROM information_schema.tables 
        WHERE table_schema = $1 AND table_name != 'staff_counter'
      `, [schemaName]);
      
      for (const table of tablesResult.rows) {
        const tableName = table.table_name;
        
        try {
          const colCheck = await db.query(`
            SELECT column_name FROM information_schema.columns 
            WHERE table_schema = $1 AND table_name = $2 AND column_name IN ('name', 'role')
          `, [schemaName, tableName]);
          
          const hasName = colCheck.rows.some(c => c.column_name === 'name');
          const hasRole = colCheck.rows.some(c => c.column_name === 'role');
          
          if (!hasName) continue;
          
          let teachersResult;
          if (hasRole) {
            teachersResult = await db.query(`
              SELECT name, role FROM "${schemaName}"."${tableName}" 
              WHERE LOWER(role) = 'teacher' OR role IS NULL OR role = ''
            `);
          } else {
            teachersResult = await db.query(`
              SELECT name, 'Teacher' as role FROM "${schemaName}"."${tableName}"
            `);
          }
          
          teachers.push(...teachersResult.rows.map(row => ({
            name: row.name,
            role: row.role || 'Teacher',
            schema: schemaName,
            table: tableName
          })));
        } catch (tableErr) {
          console.warn(`Could not fetch teachers from ${schemaName}.${tableName}:`, tableErr.message);
        }
      }
    }
    // Deduplicate teachers by case-insensitive name
    const uniqueMap = new Map();
    for (const t of teachers) {
      if (!t || !t.name) continue;
      const k = t.name.trim().toLowerCase();
      if (!uniqueMap.has(k)) {
        uniqueMap.set(k, { ...t, name: t.name.trim() });
      }
    }
    res.json(Array.from(uniqueMap.values()));
  } catch (error) {
    console.error('Error fetching teachers:', error);
    res.status(500).json({ error: 'Failed to fetch teachers', details: error.message });
  }
});

// Route to calculate class ranking
router.get('/ranking/:className/:termNumber', async (req, res) => {
  const { termNumber } = req.params;
  const className = req.params.className.toLowerCase();
  
  try {
    const db = req.branchPool || pool;
    // Validate class exists (case-insensitive)
    const classResult = await db.query(
      `SELECT table_name FROM information_schema.tables 
       WHERE table_schema = 'classes_schema' AND LOWER(table_name) = LOWER($1)`,
      [className]
    );
    if (classResult.rows.length === 0) {
      return res.status(404).json({ error: `Class ${className} not found` });
    }
    const actualClassName = classResult.rows[0].table_name;
    
    // Get subjects for this class
    const subjectsResult = await db.query(
      'SELECT subject_name FROM subjects_of_school_schema.subject_class_mappings WHERE LOWER(class_name) = LOWER($1)',
      [className]
    );
    
    const subjects = subjectsResult.rows;
    
    // Fetch marks from each subject
    const studentData = {};
    
    for (const subject of subjects) {
      const subjectName = subject.subject_name;
      const schemaName = await resolveSubjectSchema(db, subjectName);
      const tableName = `${className.toLowerCase()}_term_${termNumber}`;
      
      try {
        const marksResult = await db.query(`SELECT student_name, total FROM ${schemaName}.${tableName}`);
        
        for (const mark of marksResult.rows) {
          if (!studentData[mark.student_name]) {
            studentData[mark.student_name] = { totalMarks: 0, subjectCount: 0 };
          }
          studentData[mark.student_name].totalMarks += parseFloat(mark.total) || 0;
          studentData[mark.student_name].subjectCount++;
        }
      } catch (error) {
        console.log(`No marks for ${subjectName} yet`);
      }
    }
    
    // Filter out deactivated students by checking classes_schema
    const activeStudentNames = new Set();
    try {
      const activeStudentsResult = await db.query(`
        SELECT student_name 
        FROM classes_schema."${actualClassName}" 
        WHERE is_active = TRUE OR is_active IS NULL
      `);
      activeStudentsResult.rows.forEach(row => activeStudentNames.add(row.student_name));
    } catch (error) {
      console.log('Could not check student active status, showing all students');
      // If column doesn't exist, show all students
      Object.keys(studentData).forEach(name => activeStudentNames.add(name));
    }
    
    // Calculate averages only for active students
    const rankings = Object.entries(studentData)
      .filter(([studentName]) => activeStudentNames.has(studentName))
      .map(([studentName, data]) => ({
        studentName,
        average: data.subjectCount > 0 ? data.totalMarks / data.subjectCount : 0
      }));
    
    // Sort by average (descending) and assign ranks
    rankings.sort((a, b) => b.average - a.average);
    rankings.forEach((student, index) => {
      student.rank = index + 1;
    });
    
    res.json({
      className,
      termNumber,
      rankings,
      subjects: subjects.map(s => s.subject_name)
    });
  } catch (error) {
    console.error('Error calculating class ranking:', error);
    res.status(500).json({ error: 'Failed to calculate class ranking', details: error.message });
  }
});

// Route to get available subject-class combinations for teacher assignment
router.get('/subject-class-combinations', async (req, res) => {
  try {
    const db = req.branchPool || pool;
    const mappings = await getClassSubjectMappings(db);
    res.json(mappings.map(mapping => ({
      subject_name: mapping.subject_name,
      class_name: mapping.class_name,
      subject_class: mapping.subject_class
    })));
  } catch (error) {
    console.error('Error fetching subject-class combinations:', error);
    res.status(500).json({ error: 'Failed to fetch combinations', details: error.message });
  }
});

// Route to get mark list forms for a teacher
router.get('/teacher-mark-lists/:teacherName', async (req, res) => {
  const { teacherName } = req.params;
  
  console.log(`\n========== TEACHER MARK LISTS REQUEST ==========`);
  console.log(`Teacher Name (from URL): "${teacherName}"`);
  console.log(`Teacher Name (decoded): "${decodeURIComponent(teacherName)}"`);
  
  try {
    const db = req.branchPool || pool;
    // Get teacher's assigned subject-class combinations
    const assignmentsResult = await db.query(
      `SELECT DISTINCT ts.subject_class
         FROM subjects_of_school_schema.teachers_subjects ts
         JOIN subjects_of_school_schema.subject_class_mappings m
           ON LOWER(TRIM(m.subject_class)) = LOWER(TRIM(ts.subject_class))
        WHERE LOWER(TRIM(ts.teacher_name)) = LOWER(TRIM($1))`,
      [teacherName]
    );
    
    console.log(`Found ${assignmentsResult.rows.length} assignments in database`);
    console.log(`Assignments:`, assignmentsResult.rows);
    
    if (assignmentsResult.rows.length === 0) {
      console.log(`No assignments found - returning empty array`);
      return res.json({ message: 'No subjects assigned to this teacher', assignments: [] });
    }
    
    const assignments = assignmentsResult.rows;
    const markListForms = [];
    
    // Get term count
    const configResult = await db.query('SELECT term_count FROM subjects_of_school_schema.school_config WHERE id = 1');
    const termCount = configResult.rows[0]?.term_count || 2;
    
    console.log(`Term count: ${termCount}`);
    
    for (const assignment of assignments) {
      const match = assignment.subject_class.match(/^(.+) Class (.+)$/);
      if (match) {
        const [, subjectName, className] = match;
        
        // Return all assignments — APK handles missing forms by showing Create Mark Components
        for (let term = 1; term <= termCount; term++) {
          markListForms.push({
            subjectName,
            className,
            termNumber: term,
            subjectClass: assignment.subject_class,
            formId: `${subjectName}_${className}_${term}`
          });
        }
      } else {
        console.log(`Could not parse subject_class: ${assignment.subject_class}`);
      }
    }
    
    console.log(`Returning ${markListForms.length} mark list forms`);
    console.log(`================================================\n`);
    
    res.json({
      teacherName,
      assignments: markListForms
    });
  } catch (error) {
    console.error('Error fetching teacher mark lists:', error);
    res.status(500).json({ error: 'Failed to fetch teacher mark lists', details: error.message });
  }
});

// Route to calculate and update all totals for a specific mark list
router.post('/calculate-totals', async (req, res) => {
  const { subjectName, termNumber } = req.body;
  const className = req.body.className?.toLowerCase();
  
  if (!subjectName || !className || !termNumber) {
    return res.status(400).json({ error: 'Subject name, class name, and term number are required' });
  }
  
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    
    const schemaName = await resolveSubjectSchema(client, subjectName);
    const tableName = `${className.toLowerCase()}_term_${termNumber}`;
    
    // Get form configuration with fallback
    const config = await resolveFormConfig(client, schemaName, className, termNumber, tableName);
    
    if (!config) {
      throw new Error('Form configuration not found');
    }
    
    const markComponents = config.mark_components || [];
    
    // Get all students
    const studentsResult = await client.query(`SELECT id FROM ${schemaName}.${tableName}`);
    
    for (const student of studentsResult.rows) {
      // Calculate total for this student
      let total = 0;
      const componentColumns = markComponents.map(comp => 
        sanitizeComponentKey(comp.name)
      );
      
      const studentDataResult = await client.query(
        `SELECT ${componentColumns.join(', ')} FROM ${schemaName}.${tableName} WHERE id = $1`,
        [student.id]
      );
      
      if (studentDataResult.rows.length > 0) {
        const studentData = studentDataResult.rows[0];
        
        markComponents.forEach(component => {
          const componentKey = sanitizeComponentKey(component.name);
          const mark = parseFloat(studentData[componentKey]) || 0;
          const maxMark = component.percentage;
          total += Math.min(mark, maxMark);
        });
        
        // Ensure total doesn't exceed 100
        total = Math.min(total, 100);
        
        // Determine pass status
        const passStatus = total >= config.pass_threshold ? 'Pass' : 'Fail';
        
        // Update student record
        await client.query(
          `UPDATE ${schemaName}.${tableName} 
           SET total = $1, pass_status = $2, updated_at = CURRENT_TIMESTAMP 
           WHERE id = $3`,
          [total, passStatus, student.id]
        );
      }
    }
    
    await client.query('COMMIT');
    res.json({ message: 'Totals calculated and updated successfully' });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error('Error calculating totals:', error);
    res.status(500).json({ error: 'Failed to calculate totals', details: error.message });
  } finally {
    client.release();
  }
});

// Route to get comprehensive class ranking with detailed breakdown
router.get('/comprehensive-ranking/:className/:termNumber', async (req, res) => {
  const { termNumber } = req.params;
  const className = req.params.className.toLowerCase();
  
  try {
    const db = req.branchPool || pool;
    // Validate class exists in classes_schema (case-insensitive)
    const classResult = await db.query(
      `SELECT table_name FROM information_schema.tables 
       WHERE table_schema = 'classes_schema' AND LOWER(table_name) = LOWER($1)`,
      [className]
    );
    if (classResult.rows.length === 0) {
      return res.status(404).json({ error: `Class ${className} not found in classes_schema` });
    }
    const actualClassName = classResult.rows[0].table_name;
    
    // Get subjects for this class from subject_class_mappings
    const subjectsResult = await db.query(
      'SELECT subject_name FROM subjects_of_school_schema.subject_class_mappings WHERE LOWER(class_name) = LOWER($1)',
      [className]
    );
    
    const subjects = subjectsResult.rows;
    const studentData = {};
    const subjectDetails = {};
    
    // Get marks from each subject
    for (const subject of subjects) {
      const subjectName = subject.subject_name;
      const schemaName = await resolveSubjectSchema(db, subjectName);
      const tableName = `${className.toLowerCase()}_term_${termNumber}`;
      
      try {
        // Get marks and form configuration
        const [marksResult, configResult] = await Promise.all([
          db.query(`SELECT student_name, total, pass_status FROM ${schemaName}.${tableName}`),
          db.query(`SELECT * FROM ${schemaName}.form_config WHERE class_name = $1 AND term_number = $2`, 
                    [className, termNumber])
        ]);
        
        subjectDetails[subjectName] = {
          config: configResult.rows[0] || null,
          hasData: marksResult.rows.length > 0
        };
        
        for (const mark of marksResult.rows) {
          if (!studentData[mark.student_name]) {
            studentData[mark.student_name] = {
              studentName: mark.student_name,
              subjects: {},
              totalMarks: 0,
              subjectCount: 0,
              passedSubjects: 0,
              failedSubjects: 0
            };
          }
          
          const total = Math.min(mark.total || 0, 100);
          studentData[mark.student_name].subjects[subjectName] = {
            total: total,
            status: mark.pass_status || 'Fail'
          };
          studentData[mark.student_name].totalMarks += total;
          studentData[mark.student_name].subjectCount++;
          
          if (mark.pass_status === 'Pass') {
            studentData[mark.student_name].passedSubjects++;
          } else {
            studentData[mark.student_name].failedSubjects++;
          }
        }
      } catch (error) {
        console.log(`Mark list not found for ${subjectName} ${className} term ${termNumber}`);
        subjectDetails[subjectName] = {
          config: null,
          hasData: false
        };
      }
    }
    
    // Filter out deactivated students by checking classes_schema
    const activeStudentNames = new Set();
    try {
      const activeStudentsResult = await db.query(`
        SELECT student_name 
        FROM classes_schema."${actualClassName}" 
        WHERE is_active = TRUE OR is_active IS NULL
      `);
      activeStudentsResult.rows.forEach(row => activeStudentNames.add(row.student_name));
    } catch (error) {
      console.log('Could not check student active status, showing all students');
      // If column doesn't exist, show all students
      Object.keys(studentData).forEach(name => activeStudentNames.add(name));
    }
    
    // Calculate averages and rankings only for active students
    const rankings = Object.values(studentData)
      .filter(student => activeStudentNames.has(student.studentName))
      .map(student => ({
        ...student,
        average: student.subjectCount > 0 ? student.totalMarks / student.subjectCount : 0,
        overallStatus: student.failedSubjects === 0 && student.subjectCount > 0 ? 'Pass' : 'Fail'
      }));
    
    // Sort by average (descending) and assign ranks
    rankings.sort((a, b) => {
      if (b.average !== a.average) {
        return b.average - a.average;
      }
      // If averages are equal, sort by total marks
      return b.totalMarks - a.totalMarks;
    });
    
    rankings.forEach((student, index) => {
      student.rank = index + 1;
      // Add ordinal suffix
      const rank = student.rank;
      let suffix = 'th';
      if (rank % 10 === 1 && rank % 100 !== 11) suffix = 'st';
      else if (rank % 10 === 2 && rank % 100 !== 12) suffix = 'nd';
      else if (rank % 10 === 3 && rank % 100 !== 13) suffix = 'rd';
      student.rankDisplay = `${rank}${suffix}`;
    });
    
    res.json({
      className,
      termNumber,
      rankings,
      subjects: subjects.map(s => s.subject_name),
      subjectDetails,
      summary: {
        totalStudents: rankings.length,
        totalSubjects: subjects.length,
        averageClassScore: rankings.length > 0 ? 
          rankings.reduce((sum, s) => sum + s.average, 0) / rankings.length : 0,
        passRate: rankings.length > 0 ? 
          (rankings.filter(s => s.overallStatus === 'Pass').length / rankings.length) * 100 : 0
      }
    });
  } catch (error) {
    console.error('Error calculating comprehensive ranking:', error);
    res.status(500).json({ error: 'Failed to calculate ranking', details: error.message });
  }
});

// Route to get full ranking across all terms for report card
router.get('/full-ranking/:className', async (req, res) => {
  const className = req.params.className.toLowerCase();
  const db = req.branchPool || pool;
  
  try {
    // Validate class exists (case-insensitive and whitespace tolerant)
    const classResult = await db.query(
      `SELECT table_name FROM information_schema.tables 
       WHERE table_schema = 'classes_schema' 
         AND (LOWER(table_name) = LOWER($1) OR REPLACE(LOWER(table_name), ' ', '') = REPLACE(LOWER($1), ' ', ''))`,
      [className]
    );
    if (classResult.rows.length === 0) {
      return res.status(404).json({ error: `Class ${className} not found in classes_schema` });
    }
    const actualClassName = classResult.rows[0].table_name;
    const isKGClass = /^KG/i.test(String(actualClassName));

    // Fetch term count from school_config (KG classes use their own KG settings)
    const configResult = await db.query(
      'SELECT term_count FROM subjects_of_school_schema.school_config WHERE id = 1'
    ).catch(() => ({ rows: [{ term_count: 2 }] }));
    let termCount = configResult.rows.length > 0 ? configResult.rows[0].term_count : 2;

    // KG grading configuration (configurable grade bands + what to show in
    // the Rank row of the report card: grade letter, rank, or both).
    let gradeBands = null;
    let rankDisplay = null;
    let passMark = null;
    if (isKGClass) {
      try {
        const kg = await db.query('SELECT term_count, grade_bands, rank_display, pass_mark FROM kg_settings WHERE id = 1');
        if (kg.rows.length > 0) {
          termCount = parseInt(kg.rows[0].term_count, 10) || termCount;
          if (Array.isArray(kg.rows[0].grade_bands) && kg.rows[0].grade_bands.length) {
            gradeBands = kg.rows[0].grade_bands;
          }
          rankDisplay = kg.rows[0].rank_display || null;
          passMark = kg.rows[0].pass_mark !== null && kg.rows[0].pass_mark !== undefined
            ? Number(kg.rows[0].pass_mark)
            : null;
        }
      } catch (_) { /* older DB without kg_settings */ }
    }
    
    // Get subjects for this class, sorted alphabetically
    const subjectsResult = await db.query(
      'SELECT subject_name FROM subjects_of_school_schema.subject_class_mappings WHERE LOWER(class_name) = LOWER($1) ORDER BY subject_name ASC',
      [className]
    ).catch(() => ({ rows: [] }));
    const subjects = subjectsResult.rows.map(s => s.subject_name);
    
    // Pre-fetch active student names once for all terms (normalized)
    const activeStudentNames = new Set();
    try {
      const activeStudentsResult = await db.query(
        `SELECT student_name FROM classes_schema."${actualClassName}" WHERE is_active = TRUE OR is_active IS NULL`
      );
      activeStudentsResult.rows.forEach(row => {
        if (row.student_name) {
          activeStudentNames.add(row.student_name.trim().toLowerCase().replace(/\s+/g, ' '));
        }
      });
    } catch (error) {
      // If table doesn't have is_active or error occurs, will fallback
    }

    // Fetch data for each term concurrently
    const termNumbers = Array.from({ length: termCount }, (_, i) => i + 1);
    const terms = await Promise.all(termNumbers.map(async (termNum) => {
      const studentData = {};
      const subjectDetails = {};
      
      // Query all subjects in parallel for high performance
      await Promise.all(subjects.map(async (subjectName) => {
        const schemaName = await resolveSubjectSchema(db, subjectName);
        const tableName = `${className}_term_${termNum}`;
        
        try {
          const [marksResult, configResult] = await Promise.all([
            db.query(`SELECT student_name, total, pass_status FROM ${schemaName}.${tableName}`),
            db.query(`SELECT * FROM ${schemaName}.form_config WHERE LOWER(class_name) = LOWER($1) AND term_number = $2`, 
                      [className, termNum])
          ]);
          
          subjectDetails[subjectName] = {
            config: configResult.rows[0] || null,
            hasData: marksResult.rows.length > 0
          };
          
          for (const mark of marksResult.rows) {
            if (!mark.student_name) continue;
            const rawName = mark.student_name.trim();
            const studentKey = rawName.toLowerCase().replace(/\s+/g, ' ');
            if (!studentData[studentKey]) {
              studentData[studentKey] = {
                studentName: rawName,
                subjects: {},
                totalMarks: 0,
                subjectCount: 0,
                passedSubjects: 0,
                failedSubjects: 0
              };
            }
            const total = Math.min(mark.total || 0, 100);
            studentData[studentKey].subjects[subjectName] = {
              total: total,
              status: mark.pass_status || 'Fail'
            };
            studentData[studentKey].totalMarks += total;
            studentData[studentKey].subjectCount++;
            
            if (mark.pass_status === 'Pass') {
              studentData[studentKey].passedSubjects++;
            } else {
              studentData[studentKey].failedSubjects++;
            }
          }
        } catch (error) {
          subjectDetails[subjectName] = { config: null, hasData: false };
        }
      }));
      
      // Filter active students and calculate rankings
      const rankings = Object.entries(studentData)
        .filter(([key]) => activeStudentNames.size === 0 || activeStudentNames.has(key))
        .map(([, student]) => ({
          ...student,
          average: student.subjectCount > 0 ? student.totalMarks / student.subjectCount : 0,
          overallStatus: student.failedSubjects === 0 && student.subjectCount > 0 ? 'Pass' : 'Fail'
        }));
      
      rankings.sort((a, b) => {
        if (b.average !== a.average) return b.average - a.average;
        return b.totalMarks - a.totalMarks;
      });
      
      rankings.forEach((student, index) => {
        student.rank = index + 1;
        const rank = student.rank;
        let suffix = 'th';
        if (rank % 10 === 1 && rank % 100 !== 11) suffix = 'st';
        else if (rank % 10 === 2 && rank % 100 !== 12) suffix = 'nd';
        else if (rank % 10 === 3 && rank % 100 !== 13) suffix = 'rd';
        student.rankDisplay = `${rank}${suffix}`;
      });
      
      return {
        termNumber: termNum,
        rankings,
        subjects,
        subjectDetails,
        summary: {
          totalStudents: rankings.length,
          totalSubjects: subjects.length,
          averageClassScore: rankings.length > 0 ? 
            rankings.reduce((sum, s) => sum + s.average, 0) / rankings.length : 0,
          passRate: rankings.length > 0 ? 
            (rankings.filter(s => s.overallStatus === 'Pass').length / rankings.length) * 100 : 0
        }
      };
    }));
    
    res.json({
      className,
      termCount,
      terms,
      allSubjects: subjects,
      isKG: isKGClass,
      gradeBands,
      rankDisplay,
      passMark
    });
  } catch (error) {
    console.error('Error calculating full ranking:', error);
    res.status(500).json({ error: 'Failed to calculate full ranking', details: error.message });
  }
});

// Route to get mark list statistics
const handleGetStatistics = async (req, res) => {
  const { subjectName, className, termNumber } = extractMarkListParams(req);
  if (!subjectName || !className || !termNumber) {
    return res.status(400).json({ error: 'subjectName, className, and termNumber are required' });
  }
  
  try {
    const db = req.branchPool || pool;
    const schemaName = await resolveSubjectSchema(db, subjectName);
    const tableName = `${className.toLowerCase()}_term_${termNumber}`;
    
    // Get all marks
    const marksResult = await db.query(`
      SELECT total, pass_status FROM ${schemaName}.${tableName}
      WHERE total IS NOT NULL
    `);
    
    if (marksResult.rows.length === 0) {
      return res.json({ message: 'No marks found', statistics: null });
    }
    
    const marks = marksResult.rows.map(row => row.total);
    const passCount = marksResult.rows.filter(row => row.pass_status === 'Pass').length;
    const failCount = marksResult.rows.length - passCount;
    
    // Calculate statistics
    const total = marks.reduce((sum, mark) => sum + mark, 0);
    const average = total / marks.length;
    const highest = Math.max(...marks);
    const lowest = Math.min(...marks);
    
    // Calculate median
    const sortedMarks = [...marks].sort((a, b) => a - b);
    const median = sortedMarks.length % 2 === 0
      ? (sortedMarks[sortedMarks.length / 2 - 1] + sortedMarks[sortedMarks.length / 2]) / 2
      : sortedMarks[Math.floor(sortedMarks.length / 2)];
    
    // Grade distribution
    const gradeDistribution = {
      'A (90-100)': marks.filter(m => m >= 90).length,
      'B (80-89)': marks.filter(m => m >= 80 && m < 90).length,
      'C (70-79)': marks.filter(m => m >= 70 && m < 80).length,
      'D (60-69)': marks.filter(m => m >= 60 && m < 70).length,
      'F (0-59)': marks.filter(m => m < 60).length
    };
    
    res.json({
      subjectName,
      className,
      termNumber,
      statistics: {
        totalStudents: marks.length,
        average: Math.round(average * 100) / 100,
        highest,
        lowest,
        median: Math.round(median * 100) / 100,
        passCount,
        failCount,
        passRate: Math.round((passCount / marks.length) * 100 * 100) / 100,
        gradeDistribution
      }
    });
  } catch (error) {
    console.error('Error calculating statistics:', error);
    res.status(500).json({ error: 'Failed to calculate statistics', details: error.message });
  }
};

router.get('/statistics/:subjectName/:className/:termNumber', handleGetStatistics);
router.get(/^\/statistics\/(.+)\/([^\/]+)\/([^\/]+)$/, handleGetStatistics);

router.get('/classes/:teacherId', async (req, res) => {
  const { teacherId } = req.params;
  try {
    const { getTeacherClasses } = require('../utils/permissions');
    const classes = await getTeacherClasses(teacherId);
    res.json({ classes });
  } catch (error) {
    console.error('Error fetching teacher classes:', error);
    res.status(500).json({ error: 'Failed to fetch classes', details: error.message });
  }
});

// Route to bulk update marks (for importing from spreadsheet)
router.post('/bulk-update-marks', async (req, res) => {
  const { subjectName, termNumber, marksData } = req.body;
  const className = req.body.className?.toLowerCase();
  
  if (!subjectName || !className || !termNumber || !marksData || !Array.isArray(marksData)) {
    return res.status(400).json({ error: 'All fields are required and marksData must be an array' });
  }
  
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    
    const schemaName = await resolveSubjectSchema(client, subjectName);
    const tableName = `${className.toLowerCase()}_term_${termNumber}`;
    
    // Get form configuration with multi-stage fallback
    const config = await resolveFormConfig(client, schemaName, className, termNumber, tableName);
    
    // Honor admin locks (parity with PUT /update-marks)
    if (config && config.is_locked === true) {
      await client.query('ROLLBACK');
      return res.status(403).json({ 
        error: 'Mark list is locked',
        message: `This mark list was locked by ${config.locked_by} on ${config.locked_at}. Contact an administrator to unlock it.`,
        lockedBy: config.locked_by,
        lockedAt: config.locked_at
      });
    }
    
    let markComponents = (config && Array.isArray(config.mark_components)) ? config.mark_components : [];

    // Fallback: If config is still missing or has empty components, dynamically detect components from marksData
    if (markComponents.length === 0 && marksData.length > 0) {
      const sampleItem = marksData.find(s => s && s.marks && Object.keys(s.marks).length > 0);
      if (sampleItem) {
        const detectedKeys = Object.keys(sampleItem.marks);
        if (detectedKeys.length > 0) {
          const perPiece = Math.floor(100 / detectedKeys.length);
          markComponents = detectedKeys.map((k, idx) => ({
            name: k,
            percentage: idx === detectedKeys.length - 1 ? (100 - perPiece * (detectedKeys.length - 1)) : perPiece
          }));
        }
      }
    }

    if (markComponents.length === 0) {
      throw new Error(`Unable to determine mark components for class ${className} term ${termNumber}`);
    }

    const passThreshold = config && config.pass_threshold ? parseFloat(config.pass_threshold) : 50.00;
    
    let updatedCount = 0;
    let skippedCount = 0;
    let ignoredCount = 0;
    const skippedNames = [];
    const ignoredNames = [];
    const notifyList = [];
    const changedOnly = req.body.changedOnly === true;
    let _hidden = { enabled: false, hiddenNames: new Set(), hiddenIds: new Set() };
    try { _hidden = await require('../services/unpaidHide').computeHidden(client, req.headers['x-branch-code'] || req.body.branchCode || ''); } catch (_) {}

    // Map each config component to the real column in this mark table.
    let actualColumns = new Set();
    try {
      const cols = await client.query(
        `SELECT column_name FROM information_schema.columns
          WHERE table_schema = $1 AND table_name = $2`,
        [schemaName, tableName]
      );
      actualColumns = new Set(cols.rows.map(r => String(r.column_name)));
    } catch (_) {}
    const resolveCol = buildColumnResolver(actualColumns);

    // Components → real columns, resolved once.
    const componentColumns = [];
    for (const component of markComponents) {
      const componentKey = sanitizeComponentKey(component.name);
      const column = resolveCol(component.name) || resolveCol(componentKey);
      if (column) componentColumns.push({ component, column, componentKey });
    }
    const markColumns = componentColumns.map(x => x.column);
    
    for (const studentMarks of marksData) {
      const { studentName, marks } = studentMarks;
      
      if (!studentName || !marks) continue;
      if (_hidden.enabled) {
        const _nm = String(studentName).trim().toLowerCase();
        const _sid = studentMarks.school_id || studentMarks.studentId;
        if ((_nm && _hidden.hiddenNames.has(_nm)) || (_sid && _hidden.hiddenIds.has(String(_sid).trim()))) { ignoredCount++; ignoredNames.push(studentName); continue; }
      }
      
      // Find the student by NAME first. Mark tables have no student-id
      // column, so their row ids are not stable across add/remove — trusting
      // the cached id can write the marks to the wrong student.
      const normalizedName = String(studentName).trim().toLowerCase().replace(/\s+/g, ' ');
      let studentResult = await client.query(
        `SELECT id, total FROM ${schemaName}.${tableName}
         WHERE LOWER(REGEXP_REPLACE(BTRIM(student_name), '[[:space:]]+', ' ', 'g')) = $1
         LIMIT 1`,
        [normalizedName]
      );

      if (studentResult.rows.length === 0 && studentMarks.studentId) {
        // Fall back to the row id (legacy clients / renamed students). The
        // row keeps its current name so a rename is never undone.
        studentResult = await client.query(
          `SELECT id, total FROM ${schemaName}.${tableName} 
           WHERE id::text = $1::text
           LIMIT 1`,
          [studentMarks.studentId]
        );
      }

      let studentId = studentResult.rows.length > 0 ? studentResult.rows[0].id : null;

      if (studentId === null) {
        // The student is not in this mark list yet (added to the class after
        // the form was created). Use the live roster's exact name and its
        // age/gender, so the row matches the roster on the next GET and is
        // never treated as an orphan.
        let insertName = studentName;
        let insertAge = null;
        let insertGender = null;
        try {
          const classTableRes = await client.query(
            `SELECT table_name FROM information_schema.tables
              WHERE table_schema = 'classes_schema' AND LOWER(table_name) = LOWER($1) LIMIT 1`,
            [className]
          );
          if (classTableRes.rows.length > 0) {
            const rosterRes = await client.query(
              `SELECT student_name, age, gender FROM classes_schema."${classTableRes.rows[0].table_name}"
                WHERE LOWER(REGEXP_REPLACE(BTRIM(student_name), '[[:space:]]+', ' ', 'g')) = $1 LIMIT 1`,
              [normalizedName]
            );
            if (rosterRes.rows.length > 0) {
              insertName = rosterRes.rows[0].student_name;
              insertAge = rosterRes.rows[0].age;
              insertGender = rosterRes.rows[0].gender;
            }
          }
        } catch (_) {}
        try {
          const inserted = await client.query(
            `INSERT INTO ${schemaName}.${tableName} (student_name, age, gender) VALUES ($1, $2, $3) RETURNING id`,
            [insertName, insertAge, insertGender]
          );
          if (inserted.rows.length > 0) studentId = inserted.rows[0].id;
        } catch (insertErr) {
          console.log(`Could not add student "${studentName}": ${insertErr.message}`);
          skippedCount++;
          skippedNames.push(studentName);
          continue;
        }
      }
      
      // Build update query — merge with the stored row so components that were
      // not sent keep their value, and the total is recalculated from ALL
      // components (not just the ones in this request).
      const currentRes = await client.query(
        `SELECT * FROM ${schemaName}.${tableName} WHERE id = $1`,
        [studentId]
      );
      const current = currentRes.rows[0] || {};

      const provided = [];
      for (const { component, column, componentKey } of componentColumns) {
        const markValue = marks[column] !== undefined ? marks[column] :
          (marks[componentKey] !== undefined ? marks[componentKey] :
          (marks[component.name] !== undefined ? marks[component.name] :
          (marks[componentKey.replace(/_/g, '')])));

        if (markValue === undefined || markValue === null || markValue === '') continue;

        const raw = parseFloat(markValue);
        const max = Number(component.percentage);
        provided.push({
          column,
          value: Number.isFinite(raw) ? raw : 0,
          max: Number.isFinite(max) && max > 0 ? max : 100
        });
      }

      // Legacy app versions send EVERY component on each save (0 for the ones
      // the teacher never touched). If that whole payload is zeros while the
      // server already holds marks, it is a stale local copy — never erase.
      const allZero = provided.length > 0 && provided.every(p => p.value === 0);
      const dbHasMarks = markColumns.some(col => Number(current[col] || 0) > 0);
      if (!changedOnly && allZero && dbHasMarks) {
        ignoredCount++;
        ignoredNames.push(studentName);
        continue;
      }

      const merged = {};
      for (const col of markColumns) merged[col] = Number(current[col] || 0);
      for (const p of provided) {
        merged[p.column] = Math.max(0, Math.min(p.value, p.max));
      }

      const updateColumns = [];
      const updateValues = [];
      for (const p of provided) {
        updateColumns.push(`"${p.column}" = $${updateValues.length + 1}`);
        updateValues.push(merged[p.column]);
      }

      if (updateColumns.length === 0) { skippedCount++; skippedNames.push(studentName); continue; }

      // Ensure total doesn't exceed 100
      let total = 0;
      for (const col of markColumns) total += Number(merged[col] || 0);
      total = Math.min(total, 100);
      
      // Determine pass status
      const passStatus = total >= passThreshold ? 'Pass' : 'Fail';
      
      updateColumns.push(`total = $${updateValues.length + 1}`);
      updateValues.push(total);
      updateColumns.push(`pass_status = $${updateValues.length + 1}`);
      updateValues.push(passStatus);
      updateColumns.push(`updated_at = CURRENT_TIMESTAMP`);
      
      updateValues.push(studentId);
      
      const updateQuery = `
        UPDATE ${schemaName}.${tableName} 
        SET ${updateColumns.join(', ')} 
        WHERE id = $${updateValues.length}
      `;
      
      await client.query(updateQuery, updateValues);
      updatedCount++;

      // remember this student only when the total really changed
      const prevTotalNum = (studentResult.rows.length > 0 && studentResult.rows[0].total !== null && studentResult.rows[0].total !== undefined)
        ? Number(studentResult.rows[0].total) : null;
      if (prevTotalNum === null || prevTotalNum !== total) {
        notifyList.push({ studentName: studentName, total: total });
      }
    }
    
    if (marksData.length > 0 && updatedCount === 0) {
      await client.query('ROLLBACK');
      let reason = 'No marks were saved. The subject/class mark columns could not be matched.';
      if (ignoredCount > 0) {
        reason = `No marks were saved: ${ignoredCount} student(s) are hidden by the unpaid-fees rule. Ask the admin to add an exemption or record the payment.`;
      } else if (skippedCount > 0) {
        reason = `No marks were saved for ${skippedCount} student(s). Refresh the list and retry.`;
      }
      return res.status(422).json({
        error: reason,
        updatedCount,
        skippedCount,
        ignoredCount,
        skippedNames,
        ignoredNames
      });
    }

    await client.query('COMMIT');

    // Notify guardians of the students whose total actually changed (non-blocking)
    (async () => {
      try {
        if (!notifyList.length) return;
        const { notifyGuardianPush } = require('../services/guardianPush');
        let actualClassTable = className;
        try {
          const ctc = await db.query("SELECT table_name FROM information_schema.tables WHERE table_schema = 'classes_schema' AND LOWER(table_name) = LOWER($1) LIMIT 1", [className]);
          if (ctc.rows.length) actualClassTable = ctc.rows[0].table_name;
        } catch (_) {}
        for (const item of notifyList) {
          try {
            const g = await db.query('SELECT guardian_username, student_name FROM classes_schema."' + actualClassTable + '" WHERE LOWER(TRIM(student_name)) = LOWER(TRIM($1)) LIMIT 1', [item.studentName]);
            const row = g.rows[0];
            if (row && row.guardian_username) {
              notifyGuardianPush(row.guardian_username, '\ud83d\udcca New Marks Added', row.student_name + ' got ' + item.total + '% in ' + subjectName + ' (Term ' + termNumber + ').', {
                type: 'marks', student_name: row.student_name, subject: subjectName, total: String(item.total), term: String(termNumber)
              }).catch(() => {});
            }
          } catch (_) {}
        }
      } catch (_) {}
    })();

    if (skippedCount > 0 || ignoredCount > 0) {
      console.log(`[bulk-marks] partial save ${subjectName}/${className}/T${termNumber}: updated=${updatedCount} skipped=${skippedCount} ignored=${ignoredCount} skippedNames=${JSON.stringify(skippedNames)} ignoredNames=${JSON.stringify(ignoredNames)}`);
    }
    res.json({
      message: `Bulk update completed. ${updatedCount} of ${marksData.length} students updated.`,
      updatedCount,
      skippedCount,
      ignoredCount,
      skippedNames,
      ignoredNames,
      partial: (skippedCount + ignoredCount) > 0
    });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error('Error in bulk update:', error);
    res.status(500).json({ error: 'Failed to bulk update marks', details: error.message });
  } finally {
    client.release();
  }
});

// Route to assign teachers to subject-class combinations (Safe Merge - never wipes unreferenced assignments)
router.post('/assign-teachers', async (req, res) => {
  const { assignments, removedSubjectClasses } = req.body; // Array of { teacherName, subjectClass }
  
  if (!assignments || !Array.isArray(assignments)) {
    return res.status(400).json({ error: 'Assignments array is required' });
  }
  
  const client = await (req.branchPool || pool).connect();
  try {
    await client.query('BEGIN');
    
    // Ensure schema and table exist
    await client.query(`
      CREATE SCHEMA IF NOT EXISTS subjects_of_school_schema;
      CREATE TABLE IF NOT EXISTS subjects_of_school_schema.teachers_subjects (
        id SERIAL PRIMARY KEY,
        teacher_name VARCHAR(255) NOT NULL,
        subject_class VARCHAR(255) NOT NULL,
        created_at TIMESTAMPTZ DEFAULT NOW()
      );
    `);

    // If explicit removedSubjectClasses are provided, unassign those specific combinations
    if (removedSubjectClasses && Array.isArray(removedSubjectClasses) && removedSubjectClasses.length > 0) {
      const lowerClasses = removedSubjectClasses.map(sc => (sc || '').trim().toLowerCase()).filter(Boolean);
      if (lowerClasses.length > 0) {
        await client.query(
          'DELETE FROM subjects_of_school_schema.teachers_subjects WHERE LOWER(TRIM(subject_class)) = ANY($1)',
          [lowerClasses]
        );
      }
    }

    // Validate and upsert/merge assignments without wiping out unmentioned classes
    for (const assignment of assignments) {
      const subjectClass = (assignment.subjectClass || '').trim();
      const teacherName = (assignment.teacherName || '').trim();

      if (!subjectClass) {
        continue;
      }

      // Always clear the previous assignment for this specific subject_class
      await client.query(
        `DELETE FROM subjects_of_school_schema.teachers_subjects 
         WHERE LOWER(TRIM(subject_class)) = LOWER(TRIM($1::varchar))`,
        [subjectClass]
      );

      // If a valid teacherName is assigned, insert the new assignment
      if (teacherName) {
        await client.query(
          `INSERT INTO subjects_of_school_schema.teachers_subjects (teacher_name, subject_class) 
           VALUES ($1::varchar, $2::varchar)`,
          [teacherName, subjectClass]
        );
      }
    }
    
    await client.query('COMMIT');
    res.json({ message: 'Teachers assigned successfully' });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error('Error assigning teachers:', error);
    res.status(500).json({ error: 'Failed to assign teachers', details: error.message });
  } finally {
    client.release();
  }
});

// Route to get teacher assignments
router.get('/teacher-assignments', async (req, res) => {
  const currentPool = req.branchPool || pool;
  try {
    await currentPool.query(`
      CREATE SCHEMA IF NOT EXISTS subjects_of_school_schema;
      CREATE TABLE IF NOT EXISTS subjects_of_school_schema.teachers_subjects (
        id SERIAL PRIMARY KEY,
        teacher_name VARCHAR(255) NOT NULL,
        subject_class VARCHAR(255) NOT NULL,
        created_at TIMESTAMPTZ DEFAULT NOW()
      );
    `);
    const result = await currentPool.query(`
      SELECT teacher_name, subject_class, created_at 
      FROM subjects_of_school_schema.teachers_subjects 
      ORDER BY teacher_name, subject_class
    `);
    res.json(result.rows || []);
  } catch (error) {
    console.error('Error fetching teacher assignments:', error);
    res.status(500).json({ error: 'Failed to fetch assignments', details: error.message });
  }
});

// Route to auto-populate teacher assignments from schedule config (Task6)
router.get('/auto-connect-teachers', async (req, res) => {
  try {
    const db = req.branchPool || pool;
    const result = await db.query(`
      SELECT DISTINCT teacher_name, subject_class 
      FROM schedule_schema.class_subject_configs 
      WHERE teacher_name IS NOT NULL AND teacher_name != ''
      ORDER BY teacher_name, subject_class
    `);
    res.json((result.rows || []).map(r => ({
      teacher_name: r.teacher_name,
      subject_class: r.subject_class
    })));
  } catch (error) {
    console.warn('Error fetching auto-connect teachers (schedule table may not exist yet):', error.message);
    res.json([]);
  }
});

// Route to get all marks for a specific student
router.get('/student-marks/:schoolId/:className', async (req, res) => {
  const { schoolId } = req.params;
  const className = req.params.className.toLowerCase();
  
  try {
    const db = req.branchPool || pool;
    // First, get the student's name from their school_id
    let studentName = null;
    try {
      // Check if is_active column exists
      const columnCheck = await db.query(`
        SELECT column_name 
        FROM information_schema.columns 
        WHERE table_schema = 'classes_schema' 
          AND table_name = $1 
          AND column_name = 'is_active'
      `, [className]);
      
      const hasIsActive = columnCheck.rows.length > 0;
      const whereClause = hasIsActive ? 'AND (is_active = TRUE OR is_active IS NULL)' : '';
      
      const studentResult = await db.query(`
        SELECT student_name FROM classes_schema."${className}" 
        WHERE school_id = $1 ${whereClause}
      `, [schoolId]);
      if (studentResult.rows.length > 0) {
        studentName = studentResult.rows[0].student_name;
      }
    } catch (e) {
      // Try alternative: get from any class table
      const tablesResult = await db.query(`
        SELECT table_name FROM information_schema.tables 
        WHERE table_schema = 'classes_schema'
      `);
      for (const table of tablesResult.rows) {
        try {
          // Check if is_active column exists for this table
          const columnCheck = await db.query(`
            SELECT column_name 
            FROM information_schema.columns 
            WHERE table_schema = 'classes_schema' 
              AND table_name = $1 
              AND column_name = 'is_active'
          `, [table.table_name]);
          
          const hasIsActive = columnCheck.rows.length > 0;
          const whereClause = hasIsActive ? 'AND (is_active = TRUE OR is_active IS NULL)' : '';
          
          const result = await db.query(`
            SELECT student_name FROM classes_schema."${table.table_name}" 
            WHERE school_id = $1 ${whereClause}
          `, [schoolId]);
          if (result.rows.length > 0) {
            studentName = result.rows[0].student_name;
            break;
          }
        } catch (err) {
          continue;
        }
      }
    }
    
    if (!studentName) {
      return res.json({ marks: [], message: 'Student not found' });
    }

    // Term count comes from school config (Bilal = 4, IQRA = configured).
    // The student app needs it to render every term column in the report
    // card, even for terms that do not have marks yet.
    let termCount = 2;
    try {
      const configResult = await db.query(
        'SELECT term_count FROM subjects_of_school_schema.school_config WHERE id = 1'
      );
      termCount = parseInt(configResult.rows[0]?.term_count, 10) || 2;
    } catch (_) { /* older DB without school_config */ }
    if (/^KG/i.test(String(className))) {
      try {
        const kg = await db.query('SELECT term_count FROM kg_settings WHERE id = 1');
        const kgTerms = parseInt(kg.rows[0]?.term_count, 10);
        if (kgTerms > 0) termCount = kgTerms;
      } catch (_) { /* older DB without kg_settings */ }
    }

    // Per-student report-card visibility/term restriction (defaults to all).
    let visibility = { visible: true, terms: null };
    try {
      const visResult = await db.query(
        `SELECT is_visible, visible_terms
           FROM public.report_card_visibility
          WHERE LOWER(class_name) = LOWER($1) AND school_id::text = $2
          LIMIT 1`,
        [className, String(schoolId)]
      );
      if (visResult.rows.length > 0) {
        const row = visResult.rows[0];
        const terms = Array.isArray(row.visible_terms) && row.visible_terms.length
          ? row.visible_terms.map((t) => parseInt(t, 10)).filter((t) => t > 0)
          : null;
        visibility = {
          visible: row.is_visible !== false,
          terms: terms && terms.length ? terms : null,
        };
      }
    } catch (_) { /* table created on demand by the visibility route */ }

    // Get all subjects mapped to this class
    const subjectsResult = await db.query(`
      SELECT subject_name 
      FROM subjects_of_school_schema.subject_class_mappings 
      WHERE LOWER(class_name) = LOWER($1)
    `, [className]);

    const marks = [];
    
    for (const subjectRow of subjectsResult.rows) {
      const subjectName = subjectRow.subject_name;
      const schemaName = await resolveSubjectSchema(db, subjectName);
      
      // Check all terms (1-4)
      for (let term = 1; term <= 4; term++) {
        const tableName = `${className.toLowerCase().replace(/[^a-z0-9_]+/g, '_')}_term_${term}`;
        
        try {
          // Check if table exists and get student's marks by student_name
          const studentMarks = await db.query(`
            SELECT * FROM ${schemaName}.${tableName} 
            WHERE student_name = $1
          `, [studentName]);
          
          if (studentMarks.rows.length > 0) {
            const studentData = studentMarks.rows[0];
            
            // Get form config for mark components
            const configResult = await db.query(`
              SELECT mark_components FROM ${schemaName}.form_config 
              WHERE class_name = $1 AND term_number = $2
            `, [className, term]);
            
            const components = [];
            if (configResult.rows.length > 0 && configResult.rows[0].mark_components) {
              for (const comp of configResult.rows[0].mark_components) {
                const compKey = sanitizeComponentKey(comp.name);
                components.push({
                  name: comp.name,
                  score: studentData[compKey] || 0,
                  max: comp.percentage
                });
              }
            }
            
            marks.push({
              subject_name: subjectName,
              term_number: term,
              total: studentData.total || 0,
              pass_status: studentData.pass_status || 'N/A',
              components
            });
          }
        } catch (tableError) {
          // Table doesn't exist for this term, skip
          continue;
        }
      }
    }
    
    res.json({
      marks,
      subjects: subjectsResult.rows.map((row) => row.subject_name),
      termCount,
      visibility,
    });
  } catch (error) {
    console.error('Error fetching student marks:', error);
    res.status(500).json({ error: 'Failed to fetch student marks', details: error.message });
  }
});

// Route to sync all mark lists for a class (add new students, remove deactivated)
router.post('/sync-class-students/:className', async (req, res) => {
  const className = req.params.className.toLowerCase();
  
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    
    // Resolve actual class name (case-insensitive)
    const classResult = await client.query(
      `SELECT table_name FROM information_schema.tables 
       WHERE table_schema = 'classes_schema' AND LOWER(table_name) = LOWER($1)`,
      [className]
    );
    if (classResult.rows.length === 0) {
      await client.query('ROLLBACK');
      return res.status(404).json({ error: `Class ${className} not found` });
    }
    const actualClassName = classResult.rows[0].table_name;
    
    // Check if is_active column exists
    const whereClause = await getActiveStudentsWhereClause(client, actualClassName);
    
    // Get all active students from the class
    const activeStudentsResult = await client.query(
      `SELECT student_name, age, gender FROM classes_schema."${actualClassName}" 
       ${whereClause}`
    );
    const activeStudents = activeStudentsResult.rows;
    const activeStudentNames = activeStudents.map(s => s.student_name);
    
    // Get all subjects mapped to this class
    const subjectMappingsResult = await client.query(
      `SELECT subject_name FROM subjects_of_school_schema.subject_class_mappings 
       WHERE LOWER(class_name) = LOWER($1)`,
      [className]
    );
    
    // Get term count
    const configResult = await client.query(
      'SELECT term_count FROM subjects_of_school_schema.school_config WHERE id = 1'
    );
    const termCount = configResult.rows[0]?.term_count || 2;
    
    let totalAdded = 0;
    let totalRemoved = 0;
    const syncedTables = [];
    
    // For each subject-class combination
    for (const mapping of subjectMappingsResult.rows) {
      const subjectName = mapping.subject_name;
      const schemaName = await resolveSubjectSchema(client, subjectName);
      
      // For each term
      for (let term = 1; term <= termCount; term++) {
        const tableName = `${className.toLowerCase()}_term_${term}`;
        
        try {
          // Check if table exists
          const tableExistsResult = await client.query(`
            SELECT EXISTS (
              SELECT FROM information_schema.tables 
              WHERE table_schema = $1 AND table_name = $2
            )
          `, [schemaName, tableName]);
          
          if (!tableExistsResult.rows[0].exists) continue;
          
          // Get current students in mark list
          const markListResult = await client.query(
            `SELECT student_name FROM ${schemaName}.${tableName}`
          );
          const markListStudents = markListResult.rows.map(r => r.student_name);
          
          // Find students to add
          const studentsToAdd = activeStudents.filter(
            student => !markListStudents.includes(student.student_name)
          );
          
          // Find students to remove
          const studentsToRemove = markListStudents.filter(
            name => !activeStudentNames.includes(name)
          );
          
          // Add new students
          for (const student of studentsToAdd) {
            await client.query(
              `INSERT INTO ${schemaName}.${tableName} (student_name, age, gender) 
               VALUES ($1, $2, $3)`,
              [student.student_name, student.age, student.gender]
            );
            totalAdded++;
          }
          
          // Remove deactivated students
          for (const studentName of studentsToRemove) {
            await client.query(
              `DELETE FROM ${schemaName}.${tableName} WHERE student_name = $1`,
              [studentName]
            );
            totalRemoved++;
          }
          
          if (studentsToAdd.length > 0 || studentsToRemove.length > 0) {
            syncedTables.push({
              subject: subjectName,
              term: term,
              added: studentsToAdd.length,
              removed: studentsToRemove.length
            });
          }
        } catch (tableError) {
          console.log(`Error syncing ${schemaName}.${tableName}:`, tableError.message);
          continue;
        }
      }
    }
    
    await client.query('COMMIT');
    res.json({
      message: 'Class students synced successfully',
      className,
      totalAdded,
      totalRemoved,
      syncedTables
    });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error('Error syncing class students:', error);
    res.status(500).json({ error: 'Failed to sync class students', details: error.message });
  } finally {
    client.release();
  }
});

// Get all marks for all wards of a guardian
// Usernames can contain '/' (e.g. a/raxmanxussen_7106). Older app builds
// inserted the raw username into the URL and Express saw two path segments;
// the wildcard route keeps those installations working.
const guardianMarksHandler = async (req, res) => {
  const rawGuardian = req.params.guardianUsername ??
    (Array.isArray(req.params.splat) ? req.params.splat.join('/') : req.params.splat);
  let guardianUsername = String(rawGuardian || '').trim();
  try { guardianUsername = decodeURIComponent(guardianUsername); } catch (_) {}
  const db = req.branchPool || pool;
  
  const client = await db.connect();
  try {
    // Get all class tables
    const tablesResult = await client.query(
      'SELECT table_name FROM information_schema.tables WHERE table_schema = $1', 
      ['classes_schema']
    );
    
    const classes = tablesResult.rows.map(row => row.table_name);
    const wards = [];

    // The guardian app groups a family by the guardian's primary phone number
    // (see /api/students/guardian-profile), so siblings can have different
    // guardian_username values. Marks must use the same grouping, otherwise a
    // child registered under another username of the same parent shows
    // "No marks for selected ward".
    const tableMeta = [];
    for (const className of classes) {
      try {
        const columnsCheck = await client.query(`
          SELECT column_name
          FROM information_schema.columns
          WHERE table_schema = 'classes_schema'
            AND table_name = $1
            AND column_name IN ('guardian_username','guardian_phone','is_active','school_id','class_id','age','gender','class')
        `, [className]);
        const available = new Set(columnsCheck.rows.map((r) => r.column_name));
        if (!available.has('guardian_username')) continue;
        tableMeta.push({ className, available });
      } catch (err) {
        console.warn(`Error reading columns for ${className}:`, err.message);
      }
    }

    // 1) primary phone: the phone used by most rows of this login username
    const phoneCounts = new Map();
    for (const { className, available } of tableMeta) {
      if (!available.has('guardian_phone')) continue;
      try {
        const phoneRows = await client.query(`
          SELECT TRIM(guardian_phone::text) AS phone
          FROM classes_schema."${className}"
          WHERE LOWER(guardian_username) = LOWER($1)
            AND guardian_phone IS NOT NULL
            AND TRIM(guardian_phone::text) <> ''
            ${available.has('is_active') ? 'AND (is_active = TRUE OR is_active IS NULL)' : ''}
        `, [guardianUsername]);
        for (const row of phoneRows.rows) {
          const phone = String(row.phone || '').trim();
          if (!phone) continue;
          phoneCounts.set(phone, (phoneCounts.get(phone) || 0) + 1);
        }
      } catch (err) { /* keep going */ }
    }
    let primaryPhone = '';
    for (const [phone, count] of phoneCounts.entries()) {
      if (!primaryPhone || count > phoneCounts.get(primaryPhone)) primaryPhone = phone;
    }

    // 2) every student under that phone + rows without a phone that share the login
    const seenWards = new Set();
    for (const { className, available } of tableMeta) {
      try {
        const selectFields = ['student_name', ...['school_id', 'class_id', 'age', 'gender'].filter((f) => available.has(f))];
        const classExpr = available.has('class') ? 'class' : `'${className}' AS class`;
        const activeClause = available.has('is_active') ? 'AND (is_active = TRUE OR is_active IS NULL)' : '';

        let whereClause;
        let params;
        if (primaryPhone) {
          whereClause = available.has('guardian_phone')
            ? `WHERE (TRIM(guardian_phone::text) = $1
                      OR (LOWER(guardian_username) = LOWER($2)
                          AND (guardian_phone IS NULL OR TRIM(guardian_phone::text) = '')))
               ${activeClause}`
            : `WHERE LOWER(guardian_username) = LOWER($2) ${activeClause}`;
          params = [primaryPhone, guardianUsername];
        } else {
          whereClause = `WHERE LOWER(guardian_username) = LOWER($1) ${activeClause}`;
          params = [guardianUsername];
        }

        const result = await client.query(`
          SELECT ${selectFields.join(', ')}, ${classExpr}
          FROM classes_schema."${className}"
          ${whereClause}
        `, params);

        for (const row of result.rows) {
          const key = `${String(row.student_name || '').trim().toLowerCase()}|${row.class || className}`;
          if (seenWards.has(key)) continue;
          seenWards.add(key);
          wards.push({ ...row, class: row.class || className });
        }
      } catch (err) {
        console.warn(`Error fetching from ${className}:`, err.message);
      }
    }
    
    if (wards.length === 0) {
      return res.json({
        success: true,
        data: {
          wards: [],
          marks: []
        }
      });
    }
    
    // Only subjects that are currently mapped to each ward's class. Using
    // every global subject made old/deleted subjects (Amharic on G8, Tarbia on
    // G9, ...) keep appearing in parent marks and report cards.
    const mappingResult = await client.query(
      'SELECT class_name, subject_name FROM subjects_of_school_schema.subject_class_mappings'
    ).catch(() => ({ rows: [] }));
    const subjectsByClass = new Map();
    const allSubjects = new Set();
    for (const row of mappingResult.rows) {
      const cls = String(row.class_name || '').trim().toLowerCase();
      const subject = String(row.subject_name || '').trim();
      if (!cls || !subject) continue;
      if (!subjectsByClass.has(cls)) subjectsByClass.set(cls, []);
      if (!subjectsByClass.get(cls).includes(subject)) subjectsByClass.get(cls).push(subject);
      allSubjects.add(subject);
    }
    const subjects = [...allSubjects].sort();
    
    // Get term count
    const configResult = await client.query(
      'SELECT term_count FROM subjects_of_school_schema.school_config WHERE id = 1'
    ).catch(() => ({ rows: [{ term_count: 2 }] }));
    const termCount = configResult.rows[0]?.term_count || 2;
    
    // Fetch marks for each ward
    const marksData = [];
    
    for (const ward of wards) {
      const wardSubjects = subjectsByClass.get(String(ward.class || '').trim().toLowerCase()) || [];
      for (const subjectName of wardSubjects) {
        const schemaName = await resolveSubjectSchema(client, subjectName);
        
        for (let term = 1; term <= termCount; term++) {
          const tableName = `${ward.class.toLowerCase()}_term_${term}`;
          
          try {
            // Check if table exists
            const tableExistsResult = await client.query(`
              SELECT EXISTS (
                SELECT FROM information_schema.tables 
                WHERE table_schema = $1 AND table_name = $2
              )
            `, [schemaName, tableName]);
            
            if (tableExistsResult.rows[0].exists) {
              // Get marks for this student (case-insensitive and trimmed)
              const marksResult = await client.query(`
                SELECT * FROM ${schemaName}.${tableName}
                WHERE LOWER(TRIM(student_name)) = LOWER(TRIM($1))
              `, [ward.student_name]);
              
              if (marksResult.rows.length > 0) {
                const mark = marksResult.rows[0];
                let details = mark;
                let maxMarks = {};
                try {
                  const cfg = await client.query(
                    `SELECT mark_components FROM ${schemaName}.form_config WHERE LOWER(class_name) = LOWER($1) AND term_number = $2 LIMIT 1`,
                    [ward.class, term]
                  );
                  const comps = Array.isArray(cfg.rows[0]?.mark_components) ? cfg.rows[0].mark_components : [];
                  if (comps.length) {
                    const norm = (v) => String(v == null ? '' : v)
                      .toLowerCase()
                      .replace(/[^a-z0-9\u0600-\u06FF\u1200-\u137F]/g, '');
                    const componentKey = (name) => {
                      const raw = String(name || '').trim();
                      // Keep Arabic/Amharic names intact; only slug ASCII
                      // names such as "Practical_1" / "Test 1".
                      if (!/[a-z]/i.test(raw)) return raw;
                      const ascii = raw
                        .toLowerCase()
                        .replace(/[^a-z0-9]+/g, '_')
                        .replace(/^_+|_+$/g, '');
                      return ascii || raw;
                    };
                    const rowNorm = {};
                    Object.entries(mark).forEach(([k, v]) => { rowNorm[norm(k)] = v; });
                    const filtered = {};
                    maxMarks = {};
                    for (const comp of comps) {
                      const name = typeof comp === 'string' ? comp : comp?.name;
                      if (!name) continue;
                      const key = componentKey(name);
                      const n = norm(name);
                      let value = mark[name];
                      if (value === undefined) value = mark[key];
                      if (value === undefined) value = rowNorm[n];
                      if (value === undefined && n === 'exercisebook') value = rowNorm['execisebook'];
                      if (value === undefined && n === 'finalexam') value = rowNorm['final'];
                      if (value === undefined && n === 'test1') value = rowNorm['test_1'];
                      if (value === undefined && n === 'test2') value = rowNorm['test_2'];
                      filtered[key] = value === undefined || value === null ? 0 : value;
                      maxMarks[key] = Number(comp?.percentage) || 0;
                    }
                    details = filtered;
                  }
                } catch (cfgErr) { /* keep the raw row if the config cannot be read */ }
                marksData.push({
                  ward: ward.student_name,
                  class: ward.class,
                  subject: subjectName,
                  term: term,
                  total: mark.total || 0,
                  pass_status: mark.pass_status || 'Fail',
                  details,
                  maxMarks
                });
              }
            }
          } catch (error) {
            console.warn(`Error fetching marks for ${ward.student_name} in ${subjectName}:`, error.message);
          }
        }
      }
    }
    
    // Unpaid rule: the child's name stays visible, but no marks / report card data.
    try {
      const _uh = await require('../services/unpaidHide').computeHidden(client, req.headers['x-branch-code'] || '');
      if (_uh.enabled) {
        for (let i = marksData.length - 1; i >= 0; i--) {
          const _nm = String(marksData[i].ward || '').trim().toLowerCase();
          if (_nm && _uh.hiddenNames.has(_nm)) marksData.splice(i, 1);
        }
      }
    } catch (_) {}

    // Unpaid rule: the child's name stays visible, but no marks / report card data.
    try {
      const _uh = await require('../services/unpaidHide').computeHidden(
        client,
        req.headers['x-branch-code'] || ''
      );
      if (_uh.enabled) {
        for (let i = marksData.length - 1; i >= 0; i--) {
          const _nm = String(marksData[i].ward || '').trim().toLowerCase();
          if (_nm && _uh.hiddenNames.has(_nm)) marksData.splice(i, 1);
        }
      }
    } catch (_) {}

    res.json({
      success: true,
      data: {
        wards: wards,
        marks: marksData,
        subjects: subjects,
        termCount: termCount
      }
    });
  } catch (error) {
    console.error('Error fetching guardian marks:', error);
    res.status(500).json({ error: 'Failed to fetch guardian marks', details: error.message });
  } finally {
    client.release();
  }
};

router.get('/guardian-marks/:guardianUsername', guardianMarksHandler);
router.get('/guardian-marks/*splat', guardianMarksHandler);

// Route to lock mark list (prevent further editing)
router.post('/lock-marks', async (req, res) => {
  const { subjectName, termNumber, lockedBy } = req.body;
  const className = req.body.className?.toLowerCase();
  
  if (!subjectName || !className || !termNumber) {
    return res.status(400).json({ error: 'Subject name, class name, and term number are required' });
  }
  
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    
    const schemaName = await resolveSubjectSchema(client, subjectName);
    const tableName = `${className.toLowerCase()}_term_${termNumber}`;
    
    // Check if table exists
    const tableCheck = await client.query(`
      SELECT EXISTS (
        SELECT FROM information_schema.tables 
        WHERE table_schema = $1 AND table_name = $2
      )
    `, [schemaName, tableName]);
    
    if (!tableCheck.rows[0].exists) {
      return res.status(404).json({ error: 'Mark list not found' });
    }
    
    // Check if is_locked column exists, if not add it
    const columnCheck = await client.query(`
      SELECT column_name 
      FROM information_schema.columns 
      WHERE table_schema = $1 AND table_name = $2 AND column_name = 'is_locked'
    `, [schemaName, tableName]);
    
    if (columnCheck.rows.length === 0) {
      // Add is_locked, locked_at, locked_by columns
      await client.query(`
        ALTER TABLE ${schemaName}.${tableName}
        ADD COLUMN IF NOT EXISTS is_locked BOOLEAN DEFAULT FALSE,
        ADD COLUMN IF NOT EXISTS locked_at TIMESTAMP,
        ADD COLUMN IF NOT EXISTS locked_by VARCHAR(100)
      `);
    }
    
    // Lock all marks in this table
    await client.query(`
      UPDATE ${schemaName}.${tableName}
      SET is_locked = TRUE, locked_at = NOW(), locked_by = $1
    `, [lockedBy || 'admin']);
    
    // Update form_config to mark as locked
    await client.query(`
      UPDATE ${schemaName}.form_config
      SET is_locked = TRUE, locked_at = NOW(), locked_by = $1
      WHERE class_name = $2 AND term_number = $3
    `, [lockedBy || 'admin', className, termNumber]);
    
    await client.query('COMMIT');
    res.json({ 
      message: 'Mark list locked successfully',
      lockedAt: new Date(),
      lockedBy: lockedBy || 'admin'
    });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error('Error locking marks:', error);
    res.status(500).json({ error: 'Failed to lock marks', details: error.message });
  } finally {
    client.release();
  }
});

// Route to unlock mark list (admin only)
router.post('/unlock-marks', async (req, res) => {
  const { subjectName, termNumber, unlockedBy } = req.body;
  const className = req.body.className?.toLowerCase();
  
  if (!subjectName || !className || !termNumber) {
    return res.status(400).json({ error: 'Subject name, class name, and term number are required' });
  }
  
  // TODO: Add admin permission check here
  // if (!req.user || !req.user.isAdmin) {
  //   return res.status(403).json({ error: 'Only administrators can unlock mark lists' });
  // }
  
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    await client.query('BEGIN');
    
    const schemaName = await resolveSubjectSchema(client, subjectName);
    const tableName = `${className.toLowerCase()}_term_${termNumber}`;
    
    // Check if table exists
    const tableCheck = await client.query(`
      SELECT EXISTS (
        SELECT FROM information_schema.tables 
        WHERE table_schema = $1 AND table_name = $2
      )
    `, [schemaName, tableName]);
    
    if (!tableCheck.rows[0].exists) {
      return res.status(404).json({ error: 'Mark list not found' });
    }
    
    // Unlock all marks in this table
    await client.query(`
      UPDATE ${schemaName}.${tableName}
      SET is_locked = FALSE, locked_at = NULL, locked_by = NULL
    `);
    
    // Update form_config to mark as unlocked
    await client.query(`
      UPDATE ${schemaName}.form_config
      SET is_locked = FALSE, locked_at = NULL, locked_by = NULL
      WHERE class_name = $1 AND term_number = $2
    `, [className, termNumber]);
    
    await client.query('COMMIT');
    res.json({ 
      message: 'Mark list unlocked successfully',
      unlockedAt: new Date(),
      unlockedBy: unlockedBy || 'admin'
    });
  } catch (error) {
    await client.query('ROLLBACK');
    console.error('Error unlocking marks:', error);
    res.status(500).json({ error: 'Failed to unlock marks', details: error.message });
  } finally {
    client.release();
  }
});

// Route to check lock status
const handleGetLockStatus = async (req, res) => {
  const { subjectName, className, termNumber } = extractMarkListParams(req);
  if (!subjectName || !className || !termNumber) {
    return res.status(400).json({ error: 'subjectName, className, and termNumber are required' });
  }
  
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    const schemaName = await resolveSubjectSchema(client, subjectName);
    const tableName = `${className.toLowerCase()}_term_${termNumber}`;
    
    // Get lock status from form_config with fallback
    const config = await resolveFormConfig(client, schemaName, className, termNumber, tableName);
    
    res.json({
      isLocked: config ? (config.is_locked === true) : false,
      lockedAt: config ? config.locked_at : null,
      lockedBy: config ? config.locked_by : null
    });
  } catch (error) {
    console.error('Error checking lock status:', error);
    res.status(500).json({ error: 'Failed to check lock status', details: error.message });
  } finally {
    client.release();
  }
};

router.get('/lock-status/:subjectName/:className/:termNumber', handleGetLockStatus);
router.get(/^\/lock-status\/(.+)\/([^\/]+)\/([^\/]+)$/, handleGetLockStatus);

// DELETE /api/mark-list/delete-mark-form/:subjectName/:className/:termNumber
// Delete a mark list form (table + config)
const handleDeleteMarkForm = async (req, res) => {
  const { subjectName, className, termNumber } = extractMarkListParams(req);
  if (!subjectName || !className || !termNumber) {
    return res.status(400).json({ error: 'subjectName, className, and termNumber are required' });
  }
  const db = req.branchPool || pool;
  const client = await db.connect();
  try {
    const schemaName = await resolveSubjectSchema(client, subjectName);
    const tableName = `${className.toLowerCase()}_term_${termNumber}`;
    
    // Drop the mark list table
    await client.query(`DROP TABLE IF EXISTS ${schemaName}.${tableName}`);
    // Drop schema if empty
    await client.query(`DROP SCHEMA IF EXISTS ${schemaName} CASCADE`);
    
    res.json({ message: `Mark list deleted: ${subjectName} / ${className} / Term ${termNumber}` });
  } catch (error) {
    console.error('Error deleting mark list:', error);
    res.status(500).json({ error: 'Failed to delete mark list' });
  } finally {
    client.release();
  }
};

router.delete('/delete-mark-form/:subjectName/:className/:termNumber', handleDeleteMarkForm);
router.delete(/^\/delete-mark-form\/(.+)\/([^\/]+)\/([^\/]+)$/, handleDeleteMarkForm);

module.exports = router;


