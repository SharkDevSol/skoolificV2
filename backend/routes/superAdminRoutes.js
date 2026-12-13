const express = require('express');
const router = express.Router();
const bcrypt = require('bcrypt');
const jwt = require('jsonwebtoken');
const { Pool } = require('pg');
const path = require('path');
require('dotenv').config({ path: path.join(__dirname, '../.env') });

const dbManager = require('../services/DatabaseConnectionManager');
const { authenticateToken, authorizeRoles } = require('../middleware/auth');
const { JWT_SECRET } = require('../middleware/jwtValidator');
const dailyReport = require('../services/dailyReport');

const DB_NAME = process.env.DB_NAME || 'iqrab1';
const DB_USER = process.env.DB_USER || 'iqra';
const DB_PASSWORD = String(process.env.DB_PASSWORD || '');
const DB_HOST = process.env.DB_HOST || 'localhost';
const DB_PORT = parseInt(process.env.DB_PORT || '5432');

function getMasterPool() {
  return new Pool({
    host: DB_HOST, port: DB_PORT, database: DB_NAME,
    user: DB_USER, password: DB_PASSWORD, max: 5
  });
}

async function ensureSuperAdminsTable(pool) {
  await pool.query(`
    CREATE TABLE IF NOT EXISTS super_admins (
      id SERIAL PRIMARY KEY,
      username VARCHAR(100) UNIQUE NOT NULL,
      password_hash VARCHAR(255) NOT NULL,
      full_name VARCHAR(150),
      email VARCHAR(150),
      is_active BOOLEAN DEFAULT true,
      permissions JSONB DEFAULT '{}'::jsonb,
      last_login TIMESTAMP,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )
  `);
  await pool.query(`ALTER TABLE super_admins ADD COLUMN IF NOT EXISTS permissions JSONB DEFAULT '{}'::jsonb`);
}

const OWNER_USERNAMES = ['khalif', 'kuso'];
const ALL_TABS = ['home', 'students', 'attendance', 'marks', 'faults', 'finance', 'expenses', 'sms', 'payroll', 'users', 'settings'];
const DEFAULT_TABS = ['home', 'students', 'attendance', 'marks', 'faults', 'sms', 'settings'];

function isOwnerUsername(username) {
  return OWNER_USERNAMES.includes(String(username || '').trim().toLowerCase());
}

// Permissions: { tabs: [...], manageUsers: bool }
function normalizePermissions(row) {
  let p = row && row.permissions;
  if (typeof p === 'string') {
    try { p = JSON.parse(p); } catch (e) { p = {}; }
  }
  if (!p || typeof p !== 'object' || Array.isArray(p)) p = {};
  const owner = isOwnerUsername(row && row.username);
  const rawTabs = Array.isArray(p.tabs) ? p.tabs.filter((t) => ALL_TABS.includes(t)) : [];
  const tabs = rawTabs.length ? rawTabs : (owner ? ALL_TABS : DEFAULT_TABS);
  return {
    tabs,
    manageUsers: p.manageUsers === true || owner,
    owner
  };
}

// ============================================
// AUTH
// ============================================
router.post('/login', async (req, res) => {
  const pool = getMasterPool();
  try {
    const { username, password } = req.body;
    if (!username || !password) {
      return res.status(400).json({ error: 'Username and password are required' });
    }

    await ensureSuperAdminsTable(pool);

    const result = await pool.query(
      'SELECT * FROM super_admins WHERE username = $1 AND is_active = true',
      [username]
    );

    if (result.rows.length === 0) {
      return res.status(401).json({ error: 'Invalid credentials' });
    }

    const admin = result.rows[0];
    const isValid = await bcrypt.compare(password, admin.password_hash);
    if (!isValid) {
      return res.status(401).json({ error: 'Invalid credentials' });
    }

    const token = jwt.sign(
      {
        id: admin.id,
        username: admin.username,
        role: 'super_admin',
        fullName: admin.full_name || admin.username
      },
      JWT_SECRET,
      { expiresIn: '24h', issuer: 'school-management-system', audience: 'school-app' }
    );

    await pool.query('UPDATE super_admins SET last_login = CURRENT_TIMESTAMP WHERE id = $1', [admin.id]);

    const permissions = normalizePermissions(admin);

    res.json({
      success: true,
      token,
      user: {
        id: admin.id,
        username: admin.username,
        fullName: admin.full_name || admin.username,
        role: 'super_admin',
        permissions
      }
    });
  } catch (error) {
    console.error('Super Admin login error:', error);
    res.status(500).json({ error: 'Login failed', message: error.message });
  } finally {
    await pool.end().catch(() => {});
  }
});

router.post('/setup', async (req, res) => {
  // One-time bootstrap: create the first super admin account
  const pool = getMasterPool();
  try {
    const { username, password, fullName } = req.body;
    if (!username || !password) {
      return res.status(400).json({ error: 'Username and password are required' });
    }
    await ensureSuperAdminsTable(pool);
    const existing = await pool.query('SELECT id FROM super_admins WHERE username = $1', [username]);
    if (existing.rows.length > 0) {
      return res.status(400).json({ error: 'Username already exists' });
    }
    const hash = await bcrypt.hash(password, 10);
    await pool.query(
      'INSERT INTO super_admins (username, password_hash, full_name) VALUES ($1, $2, $3)',
      [username, hash, fullName || username]
    );
    res.json({ success: true, message: 'Super admin created' });
  } catch (error) {
    console.error('Super admin setup error:', error);
    res.status(500).json({ error: 'Setup failed', message: error.message });
  } finally {
    await pool.end().catch(() => {});
  }
});

// ============================================
// HELPERS
// ============================================
// Branches allowed in the Super Admin app (IQRA2, IQRA3, IQRA4, IQRA5)
const ALLOWED_BRANCHES = ['IQRA2', 'IQRA3', 'IQRA4', 'IQRA5'];

async function getSelectedBranches(branchCode) {
  const branches = await dbManager.getAllBranches();
  const allowed = branches.filter(
    (b) => ALLOWED_BRANCHES.includes(String(b.branch_code).toUpperCase())
  );
  // A school backend such as Noble/Bilal has its own branch code, not IQRA2-5.
  const usable = allowed.length > 0 ? allowed : branches;
  if (!branchCode || String(branchCode).toUpperCase() === 'ALL') {
    return usable;
  }
  const code = String(branchCode).toUpperCase();
  return usable.filter((b) => String(b.branch_code).toUpperCase() === code);
}

async function getPoolSafe(branch) {
  try {
    return await dbManager.getPool(branch.branch_code);
  } catch (e) {
    return null;
  }
}

async function hasColumn(pool, schema, table, column) {
  const r = await pool.query(
    `SELECT 1 FROM information_schema.columns WHERE table_schema = $1 AND table_name = $2 AND column_name = $3`,
    [schema, table, column]
  );
  return r.rows.length > 0;
}

// ============================================
// REPORTS
// ============================================

// ---- STUDENTS: totals by class and by branch ----
router.get('/report/students', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const branches = await getSelectedBranches(req.query.branchCode);
    const classTotals = {};

    // One metadata query + one aggregated UNION ALL query per branch, branches in parallel.
    const results = await Promise.all(branches.map(async (b) => {
      const pool = await getPoolSafe(b);
      if (!pool) {
        return { entry: { branchCode: b.branch_code, branchName: b.branch_name, error: 'Database unreachable' }, classes: [] };
      }
      try {
        const meta = (await pool.query(
          `SELECT t.table_name,
                  COALESCE(BOOL_OR(c.column_name = 'is_active'), FALSE) AS has_active,
                  COALESCE(BOOL_OR(c.column_name = 'gender'), FALSE) AS has_gender
           FROM information_schema.tables t
           LEFT JOIN information_schema.columns c
             ON c.table_schema = t.table_schema AND c.table_name = t.table_name
            AND c.column_name IN ('is_active', 'gender')
           WHERE t.table_schema = 'classes_schema'
           GROUP BY t.table_name
           ORDER BY t.table_name`
        )).rows;

        const classes = [];
        let total = 0, male = 0, female = 0;

        if (meta.length > 0) {
          const parts = meta.map((m) => {
            const where = m.has_active ? `WHERE (is_active IS NULL OR is_active = TRUE)` : '';
            const maleExpr = m.has_gender ? `COUNT(*) FILTER (WHERE lower(gender) = 'male')::int` : '0::int';
            const femaleExpr = m.has_gender ? `COUNT(*) FILTER (WHERE lower(gender) = 'female')::int` : '0::int';
            const safeName = String(m.table_name).replace(/'/g, "''");
            return `SELECT '${safeName}' AS class_name, COUNT(*)::int AS students, ${maleExpr} AS male, ${femaleExpr} AS female FROM classes_schema."${m.table_name}" ${where}`;
          });
          const rows = (await pool.query(
            `SELECT class_name, students, male, female FROM (${parts.join(' UNION ALL ')}) agg ORDER BY class_name`
          )).rows;
          for (const r of rows) {
            classes.push({ className: r.class_name, students: r.students, male: r.male, female: r.female });
            total += r.students; male += r.male; female += r.female;
          }
        }

        return {
          entry: { branchCode: b.branch_code, branchName: b.branch_name, total, male, female, classes },
          classes
        };
      } catch (e) {
        return { entry: { branchCode: b.branch_code, branchName: b.branch_name, error: e.message }, classes: [] };
      }
    }));

    const byBranch = results.map(r => r.entry);
    let grandTotal = 0, grandMale = 0, grandFemale = 0;
    for (const r of results) {
      for (const c of r.classes) {
        if (!classTotals[c.className]) classTotals[c.className] = { className: c.className, students: 0, male: 0, female: 0 };
        classTotals[c.className].students += c.students;
        classTotals[c.className].male += c.male;
        classTotals[c.className].female += c.female;
        grandTotal += c.students; grandMale += c.male; grandFemale += c.female;
      }
    }

    res.json({
      success: true,
      data: {
        grandTotal, grandMale, grandFemale,
        byBranch,
        byClass: Object.values(classTotals).sort((a, c) => a.className.localeCompare(c.className))
      }
    });
  } catch (error) {
    console.error('Students report error:', error);
    res.status(500).json({ error: 'Failed to build students report', message: error.message });
  }
});

// ---- ATTENDANCE: by class and status, filterable by viewMode (month, week, date) ----
router.get('/report/attendance', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const branches = await getSelectedBranches(req.query.branchCode);
    const viewMode = req.query.viewMode || 'month'; // 'month' | 'week' | 'date' | 'range'
    const year = req.query.year ? parseInt(req.query.year) : 2019;
    const month = req.query.month ? parseInt(req.query.month) : 2; // Default Tikimt (Month 2)
    const week = req.query.week ? parseInt(req.query.week) : null;
    const day = req.query.day ? parseInt(req.query.day) : null;
    const date = req.query.date ? String(req.query.date).trim() : null;
    const fromDay = req.query.fromDay ? parseInt(req.query.fromDay) : null;
    const toDay = req.query.toDay ? parseInt(req.query.toDay) : null;

    const filters = [];
    const values = [];

    if (viewMode === 'range') {
      if (year) { values.push(year); filters.push(`ethiopian_year = $${values.length}`); }
      if (month) { values.push(month); filters.push(`ethiopian_month = $${values.length}`); }
      if (fromDay) { values.push(fromDay); filters.push(`ethiopian_day >= $${values.length}`); }
      if (toDay) { values.push(toDay); filters.push(`ethiopian_day <= $${values.length}`); }
    } else if (viewMode === 'date') {
      if (date) {
        values.push(date);
        filters.push(`date = $${values.length}`);
      } else {
        if (year) { values.push(year); filters.push(`ethiopian_year = $${values.length}`); }
        if (month) { values.push(month); filters.push(`ethiopian_month = $${values.length}`); }
        if (day) { values.push(day); filters.push(`ethiopian_day = $${values.length}`); }
      }
    } else if (viewMode === 'week') {
      if (year) { values.push(year); filters.push(`ethiopian_year = $${values.length}`); }
      if (month) { values.push(month); filters.push(`ethiopian_month = $${values.length}`); }
      if (week) { values.push(week); filters.push(`week_number = $${values.length}`); }
    } else {
      // Monthly view
      if (year) { values.push(year); filters.push(`ethiopian_year = $${values.length}`); }
      if (month) { values.push(month); filters.push(`ethiopian_month = $${values.length}`); }
    }

    const whereSql = filters.length > 0 ? `WHERE ${filters.join(' AND ')}` : '';

    const results = await Promise.all(branches.map(async (b) => {
      const pool = await getPoolSafe(b);
      if (!pool) {
        return { entry: { branchCode: b.branch_code, branchName: b.branch_name, error: 'Database unreachable' }, p: 0, l: 0, a: 0, perm: 0 };
      }
      try {
        const rows = (await pool.query(
          `SELECT class_name, status, COUNT(*)::int AS c
           FROM academic_student_attendance
           ${whereSql}
           GROUP BY class_name, status ORDER BY class_name`,
          values
        )).rows;

        const classMap = {};
        for (const r of rows) {
          if (!classMap[r.class_name]) {
            classMap[r.class_name] = { className: r.class_name, present: 0, late: 0, absent: 0, permission: 0 };
          }
          const st = String(r.status || '').toUpperCase();
          if (st === 'PRESENT') classMap[r.class_name].present += r.c;
          else if (st === 'LATE') classMap[r.class_name].late += r.c;
          else if (st === 'LEAVE' || st === 'PERMISSION') classMap[r.class_name].permission += r.c;
          else classMap[r.class_name].absent += r.c;
        }

        // Class teacher, roster size, marked count and unmarked-student reasons.
        const countsByClass = {};
        for (const [key, value] of Object.entries(classMap)) {
          countsByClass[key.toLowerCase()] = value;
        }
        const rosterRes = await pool.query(
          `SELECT table_name FROM information_schema.tables WHERE table_schema='classes_schema' ORDER BY table_name`
        ).catch(() => ({ rows: [] }));
        const teacherRes = await pool.query(
          `SELECT assigned_class, teacher_name FROM school_schema_points.class_teachers WHERE is_active = TRUE`
        ).catch(() => ({ rows: [] }));
        const teacherByClass = new Map();
        for (const t of teacherRes.rows) {
          const cls = String(t.assigned_class || '').trim().toLowerCase();
          if (cls) teacherByClass.set(cls, t.teacher_name);
        }
        const detailRows = await pool.query(
          `SELECT class_name, student_name, status
             FROM academic_student_attendance
             ${whereSql}`,
          values
        ).catch(() => ({ rows: [] }));
        const markedNamesByClass = new Map();
        for (const r of detailRows.rows) {
          const key = String(r.class_name || '').toLowerCase();
          if (!markedNamesByClass.has(key)) markedNamesByClass.set(key, new Set());
          markedNamesByClass.get(key).add(String(r.student_name || '').trim().toLowerCase());
        }
        let hidden = { hiddenNames: new Set(), hiddenIds: new Set(), enabled: false };
        try {
          hidden = await require('../services/unpaidHide').computeHidden(pool, b.branch_code);
        } catch (_) {}
        const classDetails = [];
        for (const row of rosterRes.rows) {
          const className = row.table_name;
          const key = className.toLowerCase();
          const counts = countsByClass[key] || { present: 0, late: 0, absent: 0, permission: 0 };
          const roster = await pool.query(
            `SELECT student_name, school_id FROM classes_schema."${className}"
              WHERE student_name IS NOT NULL AND TRIM(student_name) <> ''`
          ).catch(() => ({ rows: [] }));
          const marked = markedNamesByClass.get(key) || new Set();
          const unmarkedStudents = [];
          for (const student of roster.rows) {
            const name = String(student.student_name || '').trim();
            if (!name || marked.has(name.toLowerCase())) continue;
            const reason = (hidden.hiddenIds.has(String(student.school_id || '').trim()) ||
                hidden.hiddenNames.has(name.toLowerCase()))
              ? 'Unpaid — hidden from attendance'
              : 'Not marked by staff';
            unmarkedStudents.push({ name, reason });
          }
          const teacher = teacherByClass.get(key)
            || teacherByClass.get(className.replace(/[A-Za-z]$/, '').toLowerCase())
            || null;
          const total = counts.present + counts.late + counts.absent + counts.permission;
          classDetails.push({
            className,
            teacher: teacher || 'Not assigned',
            assigned: !!teacher,
            students: roster.rows.length,
            present: counts.present,
            late: counts.late,
            absent: counts.absent,
            permission: counts.permission,
            total,
            marked: marked.size,
            unmarked: unmarkedStudents.length,
            unmarkedStudents: unmarkedStudents.slice(0, 250),
            status: marked.size === 0
              ? 'No attendance'
              : unmarkedStudents.length === 0
                ? 'Complete'
                : 'Partial',
          });
        }

        const classes = classDetails;
        let p = 0, l = 0, a = 0, perm = 0;
        for (const c of classes) {
          c.total = c.present + c.late + c.absent + c.permission;
          c.rate = c.total > 0 ? Math.round(((c.present + c.late) / c.total) * 100) : 0;
          p += c.present; l += c.late; a += c.absent; perm += c.permission;
        }
        const total = p + l + a + perm;

        // Leaderboards for this branch under this time window
        const leaderWhere = whereSql ? `${whereSql} AND` : 'WHERE';

        const mostAbsent = (await pool.query(
          `SELECT student_id, student_name, class_name, COUNT(*)::int AS count
           FROM academic_student_attendance
           ${leaderWhere} status = 'ABSENT'
           GROUP BY student_id, student_name, class_name
           ORDER BY count DESC
           LIMIT 15`,
          values
        )).rows;

        const mostPresent = (await pool.query(
          `SELECT student_id, student_name, class_name, COUNT(*)::int AS count
           FROM academic_student_attendance
           ${leaderWhere} status = 'PRESENT'
           GROUP BY student_id, student_name, class_name
           ORDER BY count DESC
           LIMIT 15`,
          values
        )).rows;

        const mostLate = (await pool.query(
          `SELECT student_id, student_name, class_name, COUNT(*)::int AS count
           FROM academic_student_attendance
           ${leaderWhere} status = 'LATE'
           GROUP BY student_id, student_name, class_name
           ORDER BY count DESC
           LIMIT 15`,
          values
        )).rows;

        const mostPermission = (await pool.query(
          `SELECT student_id, student_name, class_name, COUNT(*)::int AS count
           FROM academic_student_attendance
           ${leaderWhere} (status = 'LEAVE' OR status = 'PERMISSION')
           GROUP BY student_id, student_name, class_name
           ORDER BY count DESC
           LIMIT 15`,
          values
        )).rows;

        return {
          entry: {
            branchCode: b.branch_code, branchName: b.branch_name,
            present: p, late: l, absent: a, permission: perm, total,
            rate: total > 0 ? Math.round(((p + l) / total) * 100) : 0,
            classes,
            mostAbsent,
            mostPresent,
            mostLate,
            mostPermission
          },
          p, l, a, perm
        };
      } catch (e) {
        return { entry: { branchCode: b.branch_code, branchName: b.branch_name, error: e.message }, p: 0, l: 0, a: 0, perm: 0 };
      }
    }));

    const byBranch = results.map(r => r.entry);
    let grandPresent = 0, grandLate = 0, grandAbsent = 0, grandPermission = 0, grandTotal = 0;
    for (const r of results) {
      grandPresent += r.p; grandLate += r.l; grandAbsent += r.a; grandPermission += r.perm;
      grandTotal += (r.p + r.l + r.a + r.perm);
    }

    res.json({
      success: true,
      filters: { viewMode, year, month, week, day, date, fromDay, toDay },
      data: {
        viewMode,
        year,
        month,
        week,
        day,
        date,
        grandTotal,
        grandPresent,
        grandLate,
        grandAbsent,
        grandPermission,
        grandRate: grandTotal > 0 ? Math.round(((grandPresent + grandLate) / grandTotal) * 100) : 0,
        byBranch
      }
    });
  } catch (error) {
    console.error('Attendance report error:', error);
    res.status(500).json({ error: 'Failed to build attendance report', message: error.message });
  }
});

// ---- MARKS: Big Mark students by class, branch, and subjects ----
router.get('/report/marks', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const branches = await getSelectedBranches(req.query.branchCode);
    const termNum = req.query.term ? parseInt(req.query.term) : 1;
    const termPattern = `%_term_${termNum}`;

    const normSubject = (value) => String(value || '')
      .toLowerCase()
      .replace(/\bclass\b/g, ' ')
      .replace(/[^a-z0-9]+/g, '')
      .trim();
    const subjectAliases = (value) => {
      const n = normSubject(value);
      const out = new Set([n]);
      if (n.includes('environmentalscience') || n === 'science') {
        out.add('science');
        out.add('environmentalscience');
        out.add('generalscience');
      }
      if (n.includes('generalscience')) {
        out.add('science');
        out.add('generalscience');
      }
      if (n === 'social' || n === 'socialstudies' || n === 'socialstudy') {
        out.add('social');
        out.add('socialstudies');
        out.add('socialstudy');
      }
      if (n === 'citizenship' || n === 'citizen' || n === 'civics') {
        out.add('citizenship');
        out.add('citizen');
        out.add('civics');
      }
      if (n === 'ict' || n === 'it') {
        out.add('ict');
        out.add('it');
      }
      if (n === 'tarbiya' || n === 'terbiya' || n === 'tarbia') {
        out.add('tarbiya');
        out.add('terbiya');
        out.add('tarbia');
      }
      if (n === 'somali' || n === 'soomali') {
        out.add('somali');
        out.add('soomali');
      }
      return out;
    };
    const subjectSchemaName = (value) => {
      const n = String(value || '').toLowerCase().replace(/[^a-z0-9_]+/g, '_').replace(/^_+|_+$/g, '');
      return `subject_${n}_schema`;
    };

    const SUBJECT_MAP = {
      amharic: 'Amharic',
      arabic: 'Arabic',
      biology: 'Biology',
      career: 'Career',
      chemistry: 'Chemistry',
      citizen: 'Citizenship',
      civics: 'Civics',
      economics: 'Economics',
      english: 'English',
      g_s: 'General Science',
      g_science: 'General Science',
      geography: 'Geography',
      history: 'History',
      mathematics: 'Mathematics',
      moral: 'Moral',
      physics: 'Physics',
      science: 'Science',
      social: 'Social Studies',
      somali: 'Somali',
      soomali: 'Somali',
      terbiya: 'Terbiya'
    };

    const results = await Promise.all(branches.map(async (b) => {
      const pool = await getPoolSafe(b);
      if (!pool) {
        return {
          entry: { branchCode: b.branch_code, branchName: b.branch_name, error: 'Database unreachable', classes: [] },
          gradedStudents: 0,
          subjectsCount: 0,
          avgPct: 0
        };
      }
      try {
        const tablesRes = await pool.query(`
          SELECT table_schema, table_name 
          FROM information_schema.tables 
          WHERE table_schema LIKE 'subject_%_schema' 
            AND table_name LIKE $1
            AND table_name NOT LIKE '%config%'
          ORDER BY table_name, table_schema
        `, [termPattern]);

        const classTables = {};
        for (const row of tablesRes.rows) {
          const parts = row.table_name.split('_term_');
          const className = parts[0].toUpperCase();
          if (!classTables[className]) classTables[className] = [];
          const rawSubj = row.table_schema.toLowerCase().replace('subject_', '').replace('_schema', '');
          const subjName = SUBJECT_MAP[rawSubj] || (rawSubj.charAt(0).toUpperCase() + rawSubj.slice(1));
          classTables[className].push({
            subject: subjName,
            schema: row.table_schema,
            table: row.table_name
          });
        }

        const classSummaries = [];
        let totalBranchGradedStudents = 0;
        let totalBranchSubjects = 0;
        let branchScoreSum = 0;
        let branchScoreCount = 0;

        for (const [className, subjects] of Object.entries(classTables)) {
          const studentMap = {};
          const topBySubject = [];

          for (const s of subjects) {
            try {
              const rows = (await pool.query(`
                SELECT student_name, gender, test_1, test_2, mid, test_3, assignment, exerc_book, final, total, pass_status
                FROM "${s.schema}"."${s.table}"
                WHERE total > 0
                ORDER BY total DESC
              `)).rows;

              if (rows.length > 0) {
                totalBranchSubjects++;
                topBySubject.push({
                  subject: s.subject,
                  maxScore: parseFloat(rows[0].total),
                  topStudents: rows.slice(0, 3).map(r => ({
                    name: r.student_name,
                    studentName: r.student_name,
                    total: parseFloat(r.total),
                    score: parseFloat(r.total),
                    test1: parseFloat(r.test_1 || 0),
                    mid: parseFloat(r.mid || 0),
                    final: parseFloat(r.final || 0)
                  }))
                });

                for (const r of rows) {
                  const sname = (r.student_name || '').trim();
                  if (!sname) continue;
                  if (!studentMap[sname]) {
                    studentMap[sname] = {
                      name: sname,
                      gender: r.gender,
                      totalScore: 0,
                      subjects: {},
                      subjectCount: 0
                    };
                  }
                  const t = parseFloat(r.total || 0);
                  studentMap[sname].totalScore += t;
                  studentMap[sname].subjectCount += 1;
                  studentMap[sname].subjects[s.subject] = t;

                  branchScoreSum += t;
                  branchScoreCount++;
                }
              }
            } catch (e) {}
          }

          const studentsRanked = Object.values(studentMap)
            .map(st => ({
              name: st.name,
              studentName: st.name,
              gender: st.gender,
              totalScore: Math.round(st.totalScore * 10) / 10,
              avgScore: st.subjectCount > 0 ? Math.round((st.totalScore / st.subjectCount) * 10) / 10 : 0,
              subjectCount: st.subjectCount,
              subjects: Object.entries(st.subjects || {}).map(([subject, score]) => ({ subject, score }))
            }))
            .sort((a, b) => b.totalScore - a.totalScore);

          if (studentsRanked.length > 0) {
            totalBranchGradedStudents += studentsRanked.length;
            const top10 = studentsRanked.slice(0, 10).map((st, i) => ({ ...st, rank: i + 1 }));
            const lowest10 = [...studentsRanked].reverse().slice(0, 10).map((st, i) => ({ ...st, rank: studentsRanked.length - i }));
            const classTotalScore = studentsRanked.reduce((sum, s) => sum + s.totalScore, 0);
            const classAvg = studentsRanked.length > 0 && topBySubject.length > 0
              ? Math.round((classTotalScore / (studentsRanked.length * topBySubject.length)) * 10) / 10
              : (studentsRanked[0]?.avgScore || 0);

            classSummaries.push({
              className,
              totalGradedStudents: studentsRanked.length,
              studentCount: studentsRanked.length,
              subjectsCount: topBySubject.length,
              subjectCount: topBySubject.length,
              highestTotalMark: studentsRanked[0]?.totalScore || 0,
              lowestTotalMark: studentsRanked[studentsRanked.length - 1]?.totalScore || 0,
              classAvgScore: classAvg,
              avgScore: classAvg,
              topStudents: top10,
              bigMarkStudents: top10,
              lowestStudents: lowest10,
              topBySubject,
              subjectTopScorers: topBySubject
            });
          }
        }

        // Mark-list completion: every mapped class + subject, whether the form
        // and table exist, how many students were marked, and the teacher.
        const classListRes = await pool.query(
          `SELECT table_name FROM information_schema.tables WHERE table_schema='classes_schema' ORDER BY table_name`
        );
        const mappingRes = await pool.query(
          `SELECT class_name, subject_name FROM subjects_of_school_schema.subject_class_mappings`
        ).catch(() => ({ rows: [] }));
        const teacherRes = await pool.query(
          `SELECT teacher_name, subject_class FROM subjects_of_school_schema.teachers_subjects`
        ).catch(() => ({ rows: [] }));
        const schemaRows = await pool.query(
          `SELECT schema_name FROM information_schema.schemata WHERE schema_name LIKE 'subject_%_schema'`
        );
        const schemaSet = new Set(schemaRows.rows.map((r) => r.schema_name));
        const teacherByKey = new Map();
        for (const row of teacherRes.rows) {
          const match = String(row.subject_class || '').match(/^(.+?)\s+Class\s+(.+)$/i);
          if (!match) continue;
          const subject = match[1].trim();
          const cls = match[2].trim().toLowerCase();
          for (const alias of subjectAliases(subject)) {
            teacherByKey.set(`${cls}|${alias}`, row.teacher_name);
          }
        }
        const schemaCandidates = (subject) => {
          const direct = subjectSchemaName(subject);
          const n = normSubject(subject);
          const extra = [];
          if (n.includes('science')) extra.push('subject_science_schema', 'subject_g_science_schema', 'subject_environmental_science_schema', 'subject_sayinsinaannoo_schema');
          if (n.includes('social')) extra.push('subject_social_study_schema', 'subject_social_schema');
          if (n.includes('citizen') || n.includes('civic')) extra.push('subject_citizenship_schema', 'subject_civ_schema');
          if (n === 'ict' || n === 'it') extra.push('subject_ict_schema', 'subject_it_schema');
          if (n.includes('tarb') || n.includes('terb')) extra.push('subject_tarbiya_schema', 'subject_tar_schema');
          if (n.includes('somali')) extra.push('subject_somali_schema', 'subject_afan_oromo_schema');
          if (n.includes('moral')) extra.push('subject_moral_schema', 'subject_soc_schema');
          if (n.includes('math')) extra.push('subject_mathematics_schema', 'subject_herrega_schema');
          if (n.includes('environment')) extra.push('subject_environmental_science_schema', 'subject_science_schema');
          return [...new Set([direct, ...extra])];
        };

        const classNamesForForms = classListRes.rows.map((r) => r.table_name);
        const mappingByClass = new Map();
        for (const row of mappingRes.rows) {
          const key = String(row.class_name || '').trim().toUpperCase();
          if (!mappingByClass.has(key)) mappingByClass.set(key, []);
          mappingByClass.get(key).push(String(row.subject_name || '').trim());
        }
        const markLists = [];
        for (const className of classNamesForForms) {
          const subjects = [...new Set(mappingByClass.get(className.toUpperCase()) || [])];
          for (const subject of subjects) {
            const tableName = `${className.toLowerCase()}_term_${termNum}`;
            let schema = null;
            let exists = false;
            for (const candidate of schemaCandidates(subject)) {
              if (!schemaSet.has(candidate)) continue;
              const check = await pool.query(
                'SELECT 1 FROM information_schema.tables WHERE table_schema=$1 AND table_name=$2 LIMIT 1',
                [candidate, tableName]
              );
              if (check.rows.length) {
                schema = candidate;
                exists = true;
                break;
              }
              if (!schema) schema = candidate;
            }
            let students = 0;
            let marked = 0;
            if (exists) {
              try {
                const stats = (await pool.query(
                  `SELECT count(*)::int AS students,
                          count(*) FILTER (WHERE COALESCE(total,0) > 0)::int AS marked
                     FROM "${schema}"."${tableName}"`
                )).rows[0];
                students = stats?.students || 0;
                marked = stats?.marked || 0;
              } catch (_) {}
            }
            const teacher = teacherByKey.get(`${className.toLowerCase()}|${normSubject(subject)}`)
              || [...subjectAliases(subject)].map((a) => teacherByKey.get(`${className.toLowerCase()}|${a}`)).find(Boolean)
              || null;
            let status = 'No form';
            if (exists) {
              if (marked === 0) status = 'Not used';
              else if (students > 0 && marked >= students) status = 'Complete';
              else status = 'Partial';
            }
            markLists.push({
              className,
              subject,
              teacher: teacher || 'Not assigned',
              assigned: !!teacher,
              exists,
              students,
              marked,
              unmarked: Math.max(students - marked, 0),
              status,
            });
          }
        }
        const markListSummary = {
          total: markLists.length,
          used: markLists.filter((m) => m.marked > 0).length,
          notUsed: markLists.filter((m) => m.marked === 0).length,
          notAssigned: markLists.filter((m) => !m.assigned).length,
          complete: markLists.filter((m) => m.status === 'Complete').length,
          partial: markLists.filter((m) => m.status === 'Partial').length,
          noForm: markLists.filter((m) => !m.exists).length,
        };

        const avg = branchScoreCount > 0 ? Math.round((branchScoreSum / branchScoreCount) * 10) / 10 : 0;

        return {
          entry: {
            branchCode: b.branch_code,
            branchName: b.branch_name,
            totalGradedStudents: totalBranchGradedStudents,
            subjectsCount: totalBranchSubjects,
            avgScore: avg,
            classes: classSummaries,
            markLists,
            markListSummary
          },
          gradedStudents: totalBranchGradedStudents,
          subjectsCount: totalBranchSubjects,
          avgPct: avg
        };
      } catch (e) {
        return {
          entry: { branchCode: b.branch_code, branchName: b.branch_name, error: e.message, classes: [] },
          gradedStudents: 0,
          subjectsCount: 0,
          avgPct: 0
        };
      }
    }));

    const byBranch = results.map(r => r.entry);
    let grandGradedStudents = 0;
    let grandSubjectsCount = 0;
    let avgSum = 0;
    let branchWithScores = 0;

    for (const r of results) {
      grandGradedStudents += r.gradedStudents;
      grandSubjectsCount += r.subjectsCount;
      if (r.avgPct > 0) {
        avgSum += r.avgPct;
        branchWithScores++;
      }
    }

    res.json({
      success: true,
      filters: { term: termNum },
      data: {
        term: termNum,
        grandGradedStudents,
        grandSubjectsCount,
        grandAvgScore: branchWithScores > 0 ? Math.round((avgSum / branchWithScores) * 10) / 10 : 0,
        byBranch
      }
    });
  } catch (error) {
    console.error('Marks report error:', error);
    res.status(500).json({ error: 'Failed to build marks report', message: error.message });
  }
});

// ---- FAULTS: counts by class, filterable by Ethiopian year/month ----
router.get('/report/faults', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const branches = await getSelectedBranches(req.query.branchCode);
    const year = req.query.year ? parseInt(req.query.year) : null;
    const month = req.query.month ? parseInt(req.query.month) : null;

    const results = await Promise.all(branches.map(async (b) => {
      const pool = await getPoolSafe(b);
      if (!pool) {
        return { entry: { branchCode: b.branch_code, branchName: b.branch_name, error: 'Database unreachable' }, total: 0 };
      }
      try {
        const tables = (await pool.query(
          `SELECT table_name FROM information_schema.tables WHERE table_schema = 'class_students_fault' ORDER BY table_name`
        )).rows.map(r => r.table_name);

        const classes = [];
        let total = 0;
        if (tables.length > 0) {
          const cols = (await pool.query(
            `SELECT table_name, column_name FROM information_schema.columns
             WHERE table_schema = 'class_students_fault' AND column_name IN ('ethiopian_year', 'ethiopian_month')`
          )).rows;
          const colMap = {};
          for (const c of cols) {
            if (!colMap[c.table_name]) colMap[c.table_name] = {};
            colMap[c.table_name][c.column_name] = true;
          }

          // Count per table: unfiltered tables in one aggregated query, filtered ones individually.
          const simpleParts = [];
          for (const t of tables) {
            const hasYear = year && colMap[t]?.ethiopian_year;
            const hasMonth = month && colMap[t]?.ethiopian_month;
            const f = [];
            const v = [];
            if (hasYear) { v.push(year); f.push(`ethiopian_year = $${v.length}`); }
            if (hasMonth) { v.push(month); f.push(`ethiopian_month = $${v.length}`); }
            const tWhere = f.length > 0 ? `WHERE ${f.join(' AND ')}` : '';
            const safeName = String(t).replace(/'/g, "''");
            if (v.length === 0) {
              simpleParts.push(`SELECT '${safeName}' AS class_name, COUNT(*)::int AS faults FROM class_students_fault."${t}" ${tWhere}`);
            } else {
              const cnt = (await pool.query(`SELECT COUNT(*)::int AS c FROM class_students_fault."${t}" ${tWhere}`, v)).rows[0].c;
              classes.push({ className: t, faults: cnt });
              total += cnt;
            }
          }
          if (simpleParts.length > 0) {
            const rows = (await pool.query(
              `SELECT class_name, faults FROM (${simpleParts.join(' UNION ALL ')}) agg ORDER BY class_name`
            )).rows;
            for (const r of rows) { classes.push({ className: r.class_name, faults: r.faults }); total += r.faults; }
          }
          classes.sort((a, c) => a.className.localeCompare(c.className));
        }

        return { entry: { branchCode: b.branch_code, branchName: b.branch_name, total, classes }, total };
      } catch (e) {
        return { entry: { branchCode: b.branch_code, branchName: b.branch_name, error: e.message }, total: 0 };
      }
    }));

    const byBranch = results.map(r => r.entry);
    let grandTotal = 0;
    for (const r of results) grandTotal += r.total;

    res.json({
      success: true,
      filters: { year, month },
      data: { grandTotal, byBranch }
    });
  } catch (error) {
    console.error('Faults report error:', error);
    res.status(500).json({ error: 'Failed to build faults report', message: error.message });
  }
});

// ---- FINANCE: monthly payments by class and branch, filterable by Ethiopian month ----
router.get('/report/finance', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const branches = await getSelectedBranches(req.query.branchCode);
    const filterMonth = req.query.month ? parseInt(req.query.month) : null;

    const ethiopianCalendar = require('../utils/ethiopianCalendar');
    const shifted = new Date(Date.now() + 3 * 3600 * 1000);
    const ethiopiaLocal = new Date(Date.UTC(
      shifted.getUTCFullYear(),
      shifted.getUTCMonth(),
      shifted.getUTCDate(),
      12, 0, 0
    ));
    let currentEthMonth = 2;
    try {
      const eth = ethiopianCalendar.toEthiopian(ethiopiaLocal);
      currentEthMonth = eth.year < 2019 ? 1 : eth.month;
    } catch (e) {
      currentEthMonth = 2;
    }

    const ETH_MONTH_NAMES = [
      'Meskerem', 'Tikimt', 'Hidar', 'Tahsas', 'Tir', 'Yekatit',
      'Megabit', 'Miazia', 'Ginbot', 'Sene'
    ];

    const todaySchoolLocal = shifted.toISOString().substring(0, 10);

    const feeSchedule = [
      { category: 'Kindergarten (Iqra 2, 3, 5)', classes: 'KG1A, KG1B, KG2A, KG2B', monthlyFee: 2000, oldRegFee: 700, newRegFee: 900, m1Old: 2700, m1New: 2900 },
      { category: 'Kindergarten (Iqra 4)', classes: 'KG1, KG2', monthlyFee: 1600, oldRegFee: 700, newRegFee: 900, m1Old: 2300, m1New: 2500 },
      { category: 'Primary (Iqra 2, 3, 5)', classes: 'Grade 1 to Grade 6', monthlyFee: 1900, oldRegFee: 800, newRegFee: 1000, m1Old: 2700, m1New: 2900 },
      { category: 'Primary (Iqra 4)', classes: 'Grade 1 to Grade 6', monthlyFee: 1500, oldRegFee: 700, newRegFee: 900, m1Old: 2200, m1New: 2400 },
      { category: 'Junior High (Iqra 2, 3, 5)', classes: 'Grade 7 & Grade 8', monthlyFee: 2200, oldRegFee: 1200, newRegFee: 1400, m1Old: 3400, m1New: 3600 },
      { category: 'Junior High (Iqra 4)', classes: 'Grade 7 & Grade 8', monthlyFee: 1900, oldRegFee: 1200, newRegFee: 1400, m1Old: 3100, m1New: 3300 },
      { category: 'High School (Iqra 2, 3)', classes: 'Grade 9 & Grade 10', monthlyFee: 2500, oldRegFee: 1200, newRegFee: 1400, m1Old: 3700, m1New: 3900 },
      { category: 'Preparatory (Iqra 3)', classes: 'Grade 11 & Grade 12', monthlyFee: 3000, oldRegFee: 1500, newRegFee: 1800, m1Old: 4500, m1New: 4800 }
    ];

    let grandStudents = 0, grandOld = 0, grandNew = 0, grandUnassigned = 0;
    let grandFreeStudents = 0, grandPayingStudents = 0, grandUnpaidUnlocked = 0;
    let grandCollected = 0, grandPendingUnlocked = 0, grandPendingAll = 0, grandAdvance = 0;
    let grandCollectedToday = 0;

    const classTotals = {};
    const byBranch = [];

    const results = await Promise.all(branches.map(async (b) => {
      const pool = await getPoolSafe(b);
      if (!pool) {
        return { entry: { branchCode: b.branch_code, branchName: b.branch_name, error: 'Database unreachable' }, classes: [] };
      }

      try {
        // 1. Fee structures
        const fsRes = await pool.query(`
          SELECT fs.id, fs."gradeLevel", fs.name, fs.description,
                 fsi.description as item_desc, fsi."feeCategory", fsi.amount
          FROM school_comms."FeeStructure" fs
          LEFT JOIN school_comms."FeeStructureItem" fsi ON fs.id = fsi."feeStructureId"
          ORDER BY fs."gradeLevel"
        `);
        const feeMap = new Map();
        for (const row of fsRes.rows) {
          const g = row.gradeLevel;
          if (!feeMap.has(g)) {
            let descObj = {};
            try { descObj = JSON.parse(row.description || '{}'); } catch(e){}
            feeMap.set(g, {
              monthlyFee: parseFloat(row.amount || 0),
              oldRegFee: descObj.oldRegistrationFee || null,
              newRegFee: descObj.newRegistrationFee || null
            });
          }
        }

        for (const [grade, fee] of feeMap.entries()) {
          if (!fee.oldRegFee || !fee.newRegFee) {
            if (String(b.branch_code).toUpperCase() === 'IQRA4') {
              if (grade.startsWith('KG') || ['G1','G2','G3','G4','G5','G6'].includes(grade)) {
                fee.oldRegFee = 700; fee.newRegFee = 900;
              } else {
                fee.oldRegFee = 1200; fee.newRegFee = 1400;
              }
            } else {
              if (grade.startsWith('KG')) {
                fee.oldRegFee = 700; fee.newRegFee = 900;
              } else if (['G1','G1A','G1B','G2','G2A','G2B','G3','G3A','G3B','G4','G4A','G4B','G5','G5B','G6'].includes(grade)) {
                fee.oldRegFee = 800; fee.newRegFee = 1000;
              } else if (['G7','G8','G9','G10'].includes(grade)) {
                fee.oldRegFee = 1200; fee.newRegFee = 1400;
              } else if (['G11','G12'].includes(grade)) {
                fee.oldRegFee = 1500; fee.newRegFee = 1800;
              }
            }
          }
        }

        // 2. Class tables
        const classTablesRes = await pool.query(`
          SELECT table_name FROM information_schema.tables WHERE table_schema = 'classes_schema' ORDER BY table_name;
        `);
        const classNames = classTablesRes.rows.map(r => r.table_name);

        // 3. Invoices (with real receipt numbers from PaymentAllocation & Payment)
        const invRes = await pool.query(`
          SELECT i.id, i."invoiceNumber", 
                 COALESCE(i."receiptNumber", p."receiptNumber") as "receiptNumber",
                 i."studentId", i."feeStructureId",
                 i."totalAmount", i."netAmount", i."paidAmount", i.status, i.metadata, i."updatedAt"
          FROM school_comms."Invoice" i
          LEFT JOIN LATERAL (
            SELECT p2."receiptNumber"
            FROM school_comms."PaymentAllocation" pa
            JOIN school_comms."Payment" p2 ON pa."paymentId" = p2.id
            WHERE pa."invoiceId" = i.id AND p2."receiptNumber" IS NOT NULL
            ORDER BY pa."createdAt" DESC
            LIMIT 1
          ) p ON true
        `);

        const studentInvoices = new Map();
        for (const inv of invRes.rows) {
          const sid = String(inv.studentId).toLowerCase();
          if (!studentInvoices.has(sid)) studentInvoices.set(sid, []);
          const m = (inv.metadata && inv.metadata.monthNumber) ? Number(inv.metadata.monthNumber) : 0;
          studentInvoices.get(sid).push({
            ...inv,
            netAmount: parseFloat(inv.netAmount || 0),
            paidAmount: parseFloat(inv.paidAmount || 0),
            monthNumber: m
          });
        }

        // 4. Payments collected today
        let collectedToday = 0;
        try {
          const payRes = await pool.query(`
            SELECT amount, "paymentDate" FROM school_comms."Payment"
            WHERE status = 'COMPLETED' AND "paymentDate" > now() - interval '48 hours'
          `);
          for (const p of payRes.rows) {
            const localDate = new Date(new Date(p.paymentDate).getTime() + 3 * 3600 * 1000)
              .toISOString().substring(0, 10);
            if (localDate === todaySchoolLocal) {
              collectedToday += parseFloat(p.amount || 0);
            }
          }
        } catch (e) {}

        const branchClasses = [];
        const lockedMonthPayments = [];
        const branchUnassigned = [];
        const branchUnpaidStudents = [];

        let bTotalStudents = 0;
        let bTotalOld = 0;
        let bTotalNew = 0;
        let bTotalNull = 0;
        let bTotalFree = 0;
        let bTotalPaying = 0;
        let bUnpaidUnlocked = 0;

        let bExpectedUnlocked = 0;
        let bCollectedUnlocked = 0;
        let bTotalPendingUnlocked = 0;
        let bTotalPendingAll = 0;
        let bTotalAdvance = 0;
        const bMonthStats = {};
        for (let m = 1; m <= currentEthMonth; m++) bMonthStats[m] = { expected: 0, collected: 0, paidCount: 0 };
        let bFreeRegPaidTotal = 0;

        for (const className of classNames) {
          const colRes = await pool.query(`
            SELECT column_name FROM information_schema.columns 
            WHERE table_schema = 'classes_schema' AND table_name = $1;
          `, [className]);
          const cols = new Set(colRes.rows.map(r => r.column_name));

          const hasIsActive = cols.has('is_active');
          const hasIsFree = cols.has('is_free');
          const hasOldOrNew = cols.has('old_or_new');

          let selectCols = ['school_id', 'class_id', 'student_name'];
          if (hasIsActive) selectCols.push('is_active');
          if (hasIsFree) selectCols.push('is_free');
          if (hasOldOrNew) selectCols.push('old_or_new');

          const whereClause = hasIsActive ? 'WHERE is_active = TRUE OR is_active IS NULL' : '';
          const stRes = await pool.query(`
            SELECT ${selectCols.join(', ')}
            FROM classes_schema."${className}"
            ${whereClause}
            ORDER BY student_name;
          `);

          const students = stRes.rows;
          if (students.length === 0) continue;

          let cOld = 0, cNew = 0, cNull = 0, cFree = 0;
          let cUnpaidUnlocked = 0;
          let cExpectedUnlocked = 0, cCollectedUnlocked = 0, cTotalPendingUnlocked = 0, cTotalPendingAll = 0;
          let cAdvance = 0;
          // Per-month stats for every unlocked month (Meskerem .. current month)
          const cMonthStats = {};
          for (let m = 1; m <= currentEthMonth; m++) cMonthStats[m] = { expected: 0, collected: 0, paidCount: 0 };

          const feeInfo = feeMap.get(className) || { monthlyFee: 0, oldRegFee: 0, newRegFee: 0 };

          let cFreeRegPaid = 0;
          for (const st of students) {
            bTotalStudents++;
            const sIdPadded = String(st.school_id).padStart(4, '0');
            const cIdPadded = String(st.class_id).padStart(12, '0');
            const sid = `00000000-0000-0000-${sIdPadded}-${cIdPadded}`.toLowerCase();

            const isFree = st.is_free === true;
            if (isFree) {
              cFree++;
              bTotalFree++;
            } else {
              bTotalPaying++;
            }

            const rawOldNew = (st.old_or_new || '').toString().trim().toLowerCase();
            if (rawOldNew === 'old') {
              cOld++; bTotalOld++;
            } else if (rawOldNew === 'new') {
              cNew++; bTotalNew++;
            } else {
              cNull++; bTotalNull++;
              branchUnassigned.push({
                branch: b.branch_name,
                branchCode: b.branch_code,
                class: className,
                studentName: st.student_name,
                schoolId: st.school_id,
                classId: st.class_id
              });
            }

            const invoices = studentInvoices.get(sid) || [];

            const studentUnpaidMonths = [];
            let studentTotalDue = 0;

            for (const inv of invoices) {
              if (isFree && inv.monthNumber === 1) {
                // Free students are exempt from monthly tuition; track their registration fee
                cFreeRegPaid += parseFloat(inv.paidAmount || 0);
              }
              if (inv.monthNumber <= currentEthMonth) {
                if (!isFree) {
                  // Only paying students are billed for monthly tuition
                  cExpectedUnlocked += inv.netAmount;
                  cCollectedUnlocked += inv.paidAmount;
                  const ms = cMonthStats[inv.monthNumber];
                  if (ms) {
                    ms.expected += inv.netAmount;
                    ms.collected += inv.paidAmount;
                    if (inv.status === 'PAID') ms.paidCount++;
                  }
                  const due = Math.max(inv.netAmount - inv.paidAmount, 0);
                  if (due > 0) {
                    studentUnpaidMonths.push(ETH_MONTH_NAMES[inv.monthNumber - 1] || `Month ${inv.monthNumber}`);
                    studentTotalDue += due;
                    cTotalPendingUnlocked += due;
                  }
                }
              }

              if (!isFree && inv.status !== 'PAID') {
                cTotalPendingAll += Math.max(inv.netAmount - inv.paidAmount, 0);
              }

              if (inv.monthNumber > currentEthMonth && inv.paidAmount > 0) {
                cAdvance += inv.paidAmount;
                bTotalAdvance += inv.paidAmount;
                const finalReceipt = (inv.receiptNumber && inv.receiptNumber !== 'N/A' && String(inv.receiptNumber).trim())
                  ? String(inv.receiptNumber).trim()
                  : (inv.invoiceNumber && String(inv.invoiceNumber).trim()
                      ? String(inv.invoiceNumber).trim()
                      : `RCP-${String(inv.id).padStart(6, '0')}`);
                lockedMonthPayments.push({
                  branch: b.branch_name,
                  branchCode: b.branch_code,
                  class: className,
                  studentName: st.student_name,
                  monthNumber: inv.monthNumber,
                  monthName: ETH_MONTH_NAMES[inv.monthNumber - 1] || `Month ${inv.monthNumber}`,
                  invoiceNumber: inv.invoiceNumber,
                  receiptNumber: finalReceipt,
                  paidAmount: inv.paidAmount
                });
              }
            }

            if (!isFree && studentUnpaidMonths.length > 0) {
              cUnpaidUnlocked++;
              bUnpaidUnlocked++;
              branchUnpaidStudents.push({
                branch: b.branch_name,
                branchCode: b.branch_code,
                class: className,
                studentName: st.student_name,
                schoolId: st.school_id,
                classId: st.class_id,
                unpaidMonths: studentUnpaidMonths,
                unpaidMonthsCount: studentUnpaidMonths.length,
                totalDue: Math.round(studentTotalDue * 100) / 100
              });
            }
          }

          bExpectedUnlocked += cExpectedUnlocked;
          bCollectedUnlocked += cCollectedUnlocked;
          bTotalPendingUnlocked += cTotalPendingUnlocked;
          bTotalPendingAll += cTotalPendingAll;
          for (const m of Object.keys(cMonthStats)) {
            const src = cMonthStats[m];
            const dst = bMonthStats[m];
            if (!dst) continue;
            dst.expected += src.expected;
            dst.collected += src.collected;
            dst.paidCount += src.paidCount;
          }
          bFreeRegPaidTotal += cFreeRegPaid;

          const cTotalCollected = cCollectedUnlocked + cAdvance + cFreeRegPaid;
          const cRate = cExpectedUnlocked > 0 ? Math.round((cCollectedUnlocked / cExpectedUnlocked) * 100) : 0;

          branchClasses.push({
            className,
            totalStudents: students.length,
            oldStudents: cOld,
            newStudents: cNew,
            unassignedStudents: cNull,
            freeStudents: cFree,
            payingStudents: students.length - cFree,
            monthlyFee: feeInfo.monthlyFee || 0,
            oldRegFee: feeInfo.oldRegFee || 0,
            newRegFee: feeInfo.newRegFee || 0,
            months: Object.keys(cMonthStats).map((m) => ({
              month: Number(m),
              monthName: ETH_MONTH_NAMES[Number(m) - 1] || `Month ${m}`,
              expected: Math.round(cMonthStats[m].expected * 100) / 100,
              collected: Math.round(cMonthStats[m].collected * 100) / 100,
              paidCount: cMonthStats[m].paidCount
            })),
            m1PaidCount: cMonthStats[1] ? cMonthStats[1].paidCount : 0,
            m2PaidCount: cMonthStats[2] ? cMonthStats[2].paidCount : 0,
            unpaidUnlockedCount: cUnpaidUnlocked,
            m1Expected: cMonthStats[1] ? Math.round(cMonthStats[1].expected * 100) / 100 : 0,
            m1Collected: cMonthStats[1] ? Math.round(cMonthStats[1].collected * 100) / 100 : 0,
            m2Expected: cMonthStats[2] ? Math.round(cMonthStats[2].expected * 100) / 100 : 0,
            m2Collected: cMonthStats[2] ? Math.round(cMonthStats[2].collected * 100) / 100 : 0,
            expected: Math.round(cExpectedUnlocked * 100) / 100,
            collected: Math.round(cTotalCollected * 100) / 100,
            collectedUnlocked: Math.round(cCollectedUnlocked * 100) / 100,
            pending: Math.round(cTotalPendingUnlocked * 100) / 100,
            pendingUnlocked: Math.round(cTotalPendingUnlocked * 100) / 100,
            pendingAll: Math.round(cTotalPendingAll * 100) / 100,
            advanceCollected: Math.round(cAdvance * 100) / 100,
            rate: cRate,
            students: students.length
          });
        }

        const bTotalCollected = bCollectedUnlocked + bTotalAdvance + bFreeRegPaidTotal;
        const bRate = bExpectedUnlocked > 0 ? Math.round((bCollectedUnlocked / bExpectedUnlocked) * 100) : 0;

        return {
          entry: {
            branchCode: b.branch_code,
            branchName: b.branch_name,
            totalStudents: bTotalStudents,
            oldStudents: bTotalOld,
            newStudents: bTotalNew,
            unassignedStudents: bTotalNull,
            freeStudents: bTotalFree,
            payingStudents: bTotalPaying,
            unpaidUnlocked: bUnpaidUnlocked,
            expected: Math.round(bExpectedUnlocked * 100) / 100,
            collected: Math.round(bTotalCollected * 100) / 100,
            collectedUnlocked: Math.round(bCollectedUnlocked * 100) / 100,
            pending: Math.round(bTotalPendingUnlocked * 100) / 100,
            pendingUnlocked: Math.round(bTotalPendingUnlocked * 100) / 100,
            pendingAll: Math.round(bTotalPendingAll * 100) / 100,
            advanceCollected: Math.round(bTotalAdvance * 100) / 100,
            collectedToday: Math.round(collectedToday * 100) / 100,
            months: Object.keys(bMonthStats).map((m) => ({
              month: Number(m),
              monthName: ETH_MONTH_NAMES[Number(m) - 1] || `Month ${m}`,
              expected: Math.round(bMonthStats[m].expected * 100) / 100,
              collected: Math.round(bMonthStats[m].collected * 100) / 100,
              paidCount: bMonthStats[m].paidCount
            })),
            m1Expected: bMonthStats[1] ? Math.round(bMonthStats[1].expected * 100) / 100 : 0,
            m1Collected: bMonthStats[1] ? Math.round(bMonthStats[1].collected * 100) / 100 : 0,
            m2Expected: bMonthStats[2] ? Math.round(bMonthStats[2].expected * 100) / 100 : 0,
            m2Collected: bMonthStats[2] ? Math.round(bMonthStats[2].collected * 100) / 100 : 0,
            rate: bRate,
            classes: branchClasses,
            lockedMonthPayments,
            unassignedStudents: branchUnassigned,
            unpaidStudents: branchUnpaidStudents
          },
          branchTotals: {
            totalStudents: bTotalStudents,
            oldStudents: bTotalOld,
            newStudents: bTotalNew,
            unassignedStudents: bTotalNull,
            freeStudents: bTotalFree,
            payingStudents: bTotalPaying,
            unpaidUnlocked: bUnpaidUnlocked,
            expected: bExpectedUnlocked,
            collected: bTotalCollected,
            collectedUnlocked: bCollectedUnlocked,
            pendingUnlocked: bTotalPendingUnlocked,
            pendingAll: bTotalPendingAll,
            advanceCollected: bTotalAdvance,
            collectedToday,
            months: Object.keys(bMonthStats).map((m) => ({
              month: Number(m),
              expected: bMonthStats[m].expected,
              collected: bMonthStats[m].collected,
              paidCount: bMonthStats[m].paidCount
            })),
            m1Expected: bMonthStats[1] ? bMonthStats[1].expected : 0,
            m1Collected: bMonthStats[1] ? bMonthStats[1].collected : 0,
            m2Expected: bMonthStats[2] ? bMonthStats[2].expected : 0,
            m2Collected: bMonthStats[2] ? bMonthStats[2].collected : 0
          }
        };
      } catch (err) {
        console.error(`Error processing branch ${b.branch_code}:`, err);
        return { entry: { branchCode: b.branch_code, branchName: b.branch_name, error: err.message }, classes: [] };
      }
    }));

    let grandExpectedUnlocked = 0;
    let grandCollectedUnlocked = 0;
    const grandMonthStats = {};
    for (let m = 1; m <= currentEthMonth; m++) grandMonthStats[m] = { expected: 0, collected: 0, paidCount: 0 };
    const allUnassignedStudents = [];
    const allUnpaidStudents = [];

    for (const r of results) {
      if (r.entry) {
        byBranch.push(r.entry);
        if (r.entry.unassignedStudents) {
          allUnassignedStudents.push(...r.entry.unassignedStudents);
        }
        if (r.entry.unpaidStudents) {
          allUnpaidStudents.push(...r.entry.unpaidStudents);
        }
      }
      if (r.branchTotals) {
        grandStudents += r.branchTotals.totalStudents;
        grandOld += r.branchTotals.oldStudents;
        grandNew += r.branchTotals.newStudents;
        grandUnassigned += r.branchTotals.unassignedStudents;
        grandFreeStudents += r.branchTotals.freeStudents;
        grandPayingStudents += r.branchTotals.payingStudents;
        grandUnpaidUnlocked += r.branchTotals.unpaidUnlocked;
        grandCollected += r.branchTotals.collected;
        grandCollectedUnlocked += r.branchTotals.collectedUnlocked;
        grandExpectedUnlocked += r.branchTotals.expected;
        grandPendingUnlocked += r.branchTotals.pendingUnlocked;
        grandPendingAll += r.branchTotals.pendingAll;
        grandAdvance += r.branchTotals.advanceCollected;
        grandCollectedToday += r.branchTotals.collectedToday;
        for (const m of r.branchTotals.months || []) {
          const dst = grandMonthStats[m.month];
          if (!dst) continue;
          dst.expected += m.expected || 0;
          dst.collected += m.collected || 0;
          dst.paidCount += m.paidCount || 0;
        }
      }
      for (const c of r.entry?.classes || []) {
        if (!classTotals[c.className]) {
          classTotals[c.className] = {
            className: c.className,
            students: 0,
            totalStudents: 0,
            oldStudents: 0,
            newStudents: 0,
            freeStudents: 0,
            payingStudents: 0,
            unpaidUnlocked: 0,
            m1Expected: 0,
            m1Collected: 0,
            m2Expected: 0,
            m2Collected: 0,
            expected: 0,
            collected: 0,
            pending: 0
          };
        }
        classTotals[c.className].students += c.totalStudents;
        classTotals[c.className].totalStudents += c.totalStudents;
        classTotals[c.className].oldStudents += c.oldStudents;
        classTotals[c.className].newStudents += c.newStudents;
        classTotals[c.className].freeStudents += c.freeStudents;
        classTotals[c.className].payingStudents += c.payingStudents;
        classTotals[c.className].unpaidUnlocked += c.unpaidUnlockedCount;
        classTotals[c.className].m1Expected += c.m1Expected || 0;
        classTotals[c.className].m1Collected += c.m1Collected || 0;
        classTotals[c.className].m2Expected += c.m2Expected || 0;
        classTotals[c.className].m2Collected += c.m2Collected || 0;
        classTotals[c.className].expected += c.expected || 0;
        classTotals[c.className].collected += c.collected || 0;
        classTotals[c.className].pending += c.pendingUnlocked || 0;
      }
    }

    const grandRate = grandExpectedUnlocked > 0 ? Math.round((grandCollectedUnlocked / grandExpectedUnlocked) * 100) : 0;

    const light = ['1', 'true'].includes(String(req.query.light || '').toLowerCase());
    const data = {
        academicYear: '2019 E.C. (2026/2027 G.C.)',
        currentEthMonth,
        currentEthMonthName: ETH_MONTH_NAMES[currentEthMonth - 1] || `Month ${currentEthMonth}`,
        grandStudents,
        grandOld,
        grandNew,
        grandUnassigned,
        grandFreeStudents,
        grandPayingStudents,
        grandUnpaidUnlocked,
        grandExpected: Math.round(grandExpectedUnlocked * 100) / 100,
        grandCollected: Math.round(grandCollected * 100) / 100,
        grandCollectedUnlocked: Math.round(grandCollectedUnlocked * 100) / 100,
        grandPending: Math.round(grandPendingUnlocked * 100) / 100,
        grandPendingUnlocked: Math.round(grandPendingUnlocked * 100) / 100,
        grandPendingAll: Math.round(grandPendingAll * 100) / 100,
        grandAdvance: Math.round(grandAdvance * 100) / 100,
        grandCollectedToday: Math.round(grandCollectedToday * 100) / 100,
        grandMonths: Object.keys(grandMonthStats).map((m) => ({
          month: Number(m),
          monthName: ETH_MONTH_NAMES[Number(m) - 1] || `Month ${m}`,
          expected: Math.round(grandMonthStats[m].expected * 100) / 100,
          collected: Math.round(grandMonthStats[m].collected * 100) / 100,
          paidCount: grandMonthStats[m].paidCount
        })),
        grandM1Expected: grandMonthStats[1] ? Math.round(grandMonthStats[1].expected * 100) / 100 : 0,
        grandM1Collected: grandMonthStats[1] ? Math.round(grandMonthStats[1].collected * 100) / 100 : 0,
        grandM2Expected: grandMonthStats[2] ? Math.round(grandMonthStats[2].expected * 100) / 100 : 0,
        grandM2Collected: grandMonthStats[2] ? Math.round(grandMonthStats[2].collected * 100) / 100 : 0,
        grandRate,
        feeSchedule,
        byBranch,
        byClass: Object.values(classTotals).sort((a, c) => a.className.localeCompare(c.className)),
        unassignedStudents: allUnassignedStudents,
        unpaidStudents: allUnpaidStudents
    };

    // Home screen asks for light=1: totals only, no per-student lists.
    if (light) {
      data.unpaidStudents = [];
      data.unassignedStudents = [];
      data.byClass = [];
      data.byBranch = (data.byBranch || []).map((b) => ({
        branchCode: b.branchCode,
        branchName: b.branchName,
        error: b.error,
        totalStudents: b.totalStudents,
        oldStudents: b.oldStudents,
        newStudents: b.newStudents,
        freeStudents: b.freeStudents,
        payingStudents: b.payingStudents,
        unpaidUnlocked: b.unpaidUnlocked,
        expected: b.expected,
        collected: b.collected,
        pending: b.pending,
        advanceCollected: b.advanceCollected,
        rate: b.rate,
        months: b.months,
        classes: []
      }));
    }

    res.json({
      success: true,
      filters: { month: filterMonth },
      data
    });
  } catch (error) {
    console.error('Finance report error:', error);
    res.status(500).json({ error: 'Failed to build finance report', message: error.message });
  }
});

// ---- REGISTRATIONS: new vs old students (by registration fee) + students added by date ----
router.get('/report/registrations', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const branches = await getSelectedBranches(req.query.branchCode);
    const from = req.query.from || null; // YYYY-MM-DD
    const to = req.query.to || null;     // YYYY-MM-DD

    const byBranch = [];
    let grandTotal = 0, grandNew = 0, grandOld = 0, grandUnknown = 0, grandAdded = 0, grandAddedToday = 0;

    // Today (school-local = UTC+3)
    const todaySchoolLocal = new Date(Date.now() + 3 * 3600 * 1000).toISOString().substring(0, 10);

    const results = await Promise.all(branches.map(async (b) => {
      const pool = await getPoolSafe(b);
      if (!pool) {
        return { entry: { branchCode: b.branch_code, branchName: b.branch_name, error: 'Database unreachable' } };
      }
      try {
        const meta = (await pool.query(
          `SELECT t.table_name,
                  COALESCE(BOOL_OR(c.column_name = 'old_or_new'), FALSE) AS has_old_new,
                  COALESCE(BOOL_OR(c.column_name = 'is_active'), FALSE) AS has_active
           FROM information_schema.tables t
           LEFT JOIN information_schema.columns c
             ON c.table_schema = t.table_schema AND c.table_name = t.table_name
            AND c.column_name IN ('old_or_new', 'is_active')
           WHERE t.table_schema = 'classes_schema'
           GROUP BY t.table_name
           ORDER BY t.table_name`
        )).rows;
        const tables = meta.map(r => r.table_name);

        // Fee structures (latest active wins)
        const fsRes = await pool.query(`
          SELECT fs."gradeLevel", fs.description
          FROM school_comms."FeeStructure" fs
          WHERE fs."isActive" = true
          ORDER BY fs.id DESC
        `);
        const fsByClass = {};
        for (const row of fsRes.rows) {
          if (fsByClass[row.gradeLevel]) continue;
          let newRegFee = 0;
          let oldRegFee = 0;
          try {
            let desc = (row.description || '{}')
              .replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, '&');
            const monthsData = JSON.parse(desc);
            newRegFee = parseFloat(monthsData.newRegistrationFee) || 0;
            oldRegFee = parseFloat(monthsData.oldRegistrationFee) || 0;
          } catch (e) { /* no reg fees */ }
          fsByClass[row.gradeLevel] = { newRegFee, oldRegFee };
        }

        const classes = [];
        const added = [];
        let total = 0, newCount = 0, oldCount = 0, unknownCount = 0, addedToday = 0;

        // Preload students per class, then bulk-fetch month-1 invoices and
        // machine-id registration dates (3 queries total instead of ~3 per student).
        const metaByClass = {};
        for (const m of meta) metaByClass[m.table_name] = m;

        const classRows = [];
        for (const cls of tables) {
          const m = metaByClass[cls] || {};
          const where = m.has_active ? `WHERE (is_active IS NULL OR is_active = TRUE)` : '';
          const students = await pool.query(
            m.has_old_new
              ? `SELECT school_id, class_id, student_name, smachine_id, old_or_new FROM classes_schema."${cls}" ${where}`
              : `SELECT school_id, class_id, student_name, smachine_id, NULL AS old_or_new FROM classes_schema."${cls}" ${where}`
          );
          classRows.push({ cls, rows: students.rows });
        }

        const sidOf = (st) => `00000000-0000-0000-${String(st.school_id).padStart(4, '0')}-${String(st.class_id).padStart(12, '0')}`;

        const invBySid = new Map();
        try {
          const invRows = (await pool.query(
            `SELECT "studentId"::text AS sid, "issueDate", metadata FROM school_comms."Invoice"
             WHERE (metadata->>'monthNumber')::int = 1`
          )).rows;
          for (const r of invRows) {
            if (r.sid && !invBySid.has(r.sid)) invBySid.set(r.sid, r);
          }
        } catch (e) { /* invoices table may be missing */ }

        const smachineIds = new Set();
        for (const cr of classRows) {
          for (const st of cr.rows) {
            if (st.smachine_id) smachineIds.add(String(st.smachine_id));
          }
        }
        const gmiBySm = new Map();
        if (smachineIds.size > 0) {
          try {
            const g = (await pool.query(
              `SELECT smachine_id::text AS sm, created_at FROM school_schema_points.global_machine_ids
               WHERE smachine_id::text = ANY($1::text[])`,
              [[...smachineIds]]
            )).rows;
            for (const r of g) gmiBySm.set(r.sm, r.created_at);
          } catch (e) { /* tracker table may be missing */ }
        }

        for (const cr of classRows) {
          const cls = cr.cls;
          const fs = fsByClass[cls] || { newRegFee: 0, oldRegFee: 0 };
          const clsStats = { className: cls, total: 0, newCount: 0, oldCount: 0, unknownCount: 0 };

          for (const st of cr.rows) {
            const sid = sidOf(st);

            // Month-1 invoice gives the charged registration fee + a fallback date
            const inv = invBySid.get(sid);
            let regFee = 0;
            let invDate = null;
            if (inv) {
              regFee = parseFloat(inv.metadata?.registrationFee || 0);
              invDate = inv.issueDate;
            }

            // Registration date: machine ID tracker first, month-1 invoice date as fallback
            let regDate = invDate;
            if (st.smachine_id) {
              const createdAt = gmiBySm.get(String(st.smachine_id));
              if (createdAt) regDate = createdAt;
            }

            // New vs Old: the student's registration fee type (old_or_new field), fallback to the charged reg fee
            let type = 'unknown';
            const declared = st.old_or_new ? String(st.old_or_new).toLowerCase() : '';
            if (declared === 'old') type = 'old';
            else if (declared === 'new') type = 'new';
            else if (regFee > 0 && fs.oldRegFee > 0 && regFee === fs.oldRegFee) type = 'old';
            else if (regFee > 0 && fs.newRegFee > 0 && regFee === fs.newRegFee) type = 'new';

            clsStats.total++;
            if (type === 'new') { clsStats.newCount++; newCount++; }
            else if (type === 'old') { clsStats.oldCount++; oldCount++; }
            else { clsStats.unknownCount++; unknownCount++; }

            // Added by date (school-local date = UTC + 3h)
            if (regDate) {
              const localDate = new Date(new Date(regDate).getTime() + 3 * 3600 * 1000)
                .toISOString().substring(0, 10);
              if (from && to && localDate >= from && localDate <= to) {
                added.push({
                  studentName: st.student_name,
                  className: cls,
                  branchCode: b.branch_code,
                  branchName: b.branch_name,
                  date: localDate,
                  type,
                  regFee
                });
              }
              if (localDate === todaySchoolLocal) addedToday++;
            }
          }

          classes.push(clsStats);
          total += clsStats.total;
        }

        classes.sort((a, c) => a.className.localeCompare(c.className));
        added.sort((a, z) => (z.date || '').localeCompare(a.date || ''));

        return {
          entry: {
            branchCode: b.branch_code,
            branchName: b.branch_name,
            total, newCount, oldCount, unknownCount,
            addedCount: added.length,
            addedToday,
            classes,
            added
          },
          total, newCount, oldCount, unknownCount, addedCount: added.length, addedToday
        };
      } catch (e) {
        return { entry: { branchCode: b.branch_code, branchName: b.branch_name, error: e.message } };
      }
    }));

    for (const r of results) {
      byBranch.push(r.entry);
      grandTotal += r.total || 0;
      grandNew += r.newCount || 0;
      grandOld += r.oldCount || 0;
      grandUnknown += r.unknownCount || 0;
      grandAdded += r.addedCount || 0;
      grandAddedToday += r.addedToday || 0;
    }

    res.json({
      success: true,
      filters: { from, to },
      data: {
        grandTotal, grandNew, grandOld, grandUnknown, grandAdded, grandAddedToday,
        byBranch
      }
    });
  } catch (error) {
    console.error('Registrations report error:', error);
    res.status(500).json({ error: 'Failed to build registrations report', message: error.message });
  }
});

// ---- BRANCHES list ----
router.get('/branches', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const allBranches = await dbManager.getAllBranches();
    const allowed = allBranches.filter(
      (b) => ALLOWED_BRANCHES.includes(String(b.branch_code).toUpperCase())
    );
    const branches = allowed.length > 0 ? allowed : allBranches;
    res.json({ success: true, branches, total: branches.length });
  } catch (error) {
    console.error('Error fetching branches:', error);
    res.status(500).json({ error: 'Failed to fetch branches' });
  }
});

// ---- BRANCH ADMIN ACCOUNTS (IQRA2-5) ----
// Lets a super admin (e.g. khalif) change the login username/password of the
// admin page for each branch without opening that branch's app.
router.get('/branch-admins', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const branches = await dbManager.getAllBranches();
    const filtered = branches.filter((b) => ALLOWED_BRANCHES.includes(String(b.branch_code).toUpperCase()));
    const allowed = filtered.length > 0 ? filtered : branches;
    const data = [];
    for (const b of allowed) {
      const entry = { branchCode: b.branch_code, branchName: b.branch_name || b.branch_code, username: null, name: null };
      const pool = await getPoolSafe(b);
      if (!pool) { entry.error = 'Branch database unavailable'; data.push(entry); continue; }
      try {
        const r = await pool.query('SELECT id, username, name FROM admin_users ORDER BY id LIMIT 1');
        if (r.rows[0]) { entry.username = r.rows[0].username; entry.name = r.rows[0].name; }
        else entry.error = 'No admin account in this branch';
      } catch (e) { entry.error = e.message; }
      data.push(entry);
    }
    res.json({ success: true, data });
  } catch (error) {
    console.error('Branch admins list error:', error);
    res.status(500).json({ error: 'Failed to load branch admins' });
  }
});

router.put('/branch-admins/:branchCode', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const code = String(req.params.branchCode || '').toUpperCase();
    const branches = await dbManager.getAllBranches();
    const branch = branches.find((b) => String(b.branch_code).toUpperCase() === code);
    if (!branch) return res.status(404).json({ error: 'Branch not found' });
    const pool = await getPoolSafe(branch);
    if (!pool) return res.status(400).json({ error: 'Branch database unavailable' });

    const { username, newPassword } = req.body || {};
    const row = (await pool.query('SELECT id FROM admin_users ORDER BY id LIMIT 1')).rows[0];
    if (!row) return res.status(404).json({ error: 'No admin account found for this branch' });

    const updates = [];
    const values = [];
    if (username && String(username).trim()) {
      const uname = String(username).trim();
      const dup = await pool.query('SELECT id FROM admin_users WHERE LOWER(username) = LOWER($1) AND id <> $2', [uname, row.id]);
      if (dup.rows.length > 0) return res.status(400).json({ error: 'Username already exists in this branch' });
      updates.push('username = $' + (values.length + 1));
      values.push(uname);
    }
    if (newPassword) {
      if (String(newPassword).length < 4) return res.status(400).json({ error: 'Password must be at least 4 characters' });
      const hash = await bcrypt.hash(String(newPassword), 10);
      updates.push('password_hash = $' + (values.length + 1));
      values.push(hash);
    }
    if (updates.length === 0) return res.status(400).json({ error: 'Nothing to change' });

    values.push(row.id);
    await pool.query('UPDATE admin_users SET ' + updates.join(', ') + ' WHERE id = $' + values.length, values);
    res.json({ success: true, message: code + ' admin updated successfully' });
  } catch (error) {
    console.error('Branch admin update error:', error);
    res.status(500).json({ error: 'Failed to update branch admin', details: error.message });
  }
});

// ---- SUPER ADMIN APP DEVICE REGISTRATION (push notifications) ----
router.post('/register-device', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  const pool = getMasterPool();
  try {
    const { fcm_token, platform } = req.body || {};
    if (!fcm_token) return res.status(400).json({ error: 'fcm_token is required' });
    await pool.query(`
      CREATE TABLE IF NOT EXISTS super_admin_devices (
        id SERIAL PRIMARY KEY,
        username VARCHAR(100),
        fcm_token TEXT NOT NULL UNIQUE,
        platform VARCHAR(20) DEFAULT 'android',
        active BOOLEAN DEFAULT TRUE,
        created_at TIMESTAMPTZ DEFAULT NOW(),
        updated_at TIMESTAMPTZ DEFAULT NOW()
      )
    `);
    await pool.query(
      `INSERT INTO super_admin_devices (username, fcm_token, platform)
       VALUES ($1, $2, $3)
       ON CONFLICT (fcm_token) DO UPDATE SET
         active = TRUE,
         username = EXCLUDED.username,
         platform = EXCLUDED.platform,
         updated_at = NOW()`,
      [req.user && req.user.username ? req.user.username : null, fcm_token, platform || 'android']
    );
    res.json({ success: true });
  } catch (error) {
    res.status(500).json({ error: 'Failed to register device', details: error.message });
  } finally {
    await pool.end().catch(() => {});
  }
});

// ---- DAILY REPORT NOTIFICATIONS ----
router.get('/daily-report/settings', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const data = await dailyReport.getSettings();
    res.json({ success: true, data });
  } catch (e) {
    res.status(500).json({ error: 'Failed to load daily report settings', details: e.message });
  }
});

router.put('/daily-report/settings', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const { daily_report_enabled, recipients, send_hour } = req.body || {};
    const data = await dailyReport.updateSettings({ daily_report_enabled, recipients, send_hour });
    res.json({ success: true, data });
  } catch (e) {
    res.status(500).json({ error: 'Failed to save daily report settings', details: e.message });
  }
});

router.get('/daily-report/preview', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const data = await dailyReport.buildSummary();
    res.json({ success: true, data });
  } catch (e) {
    res.status(500).json({ error: 'Failed to build the daily summary', details: e.message });
  }
});

router.post('/daily-report/send', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const result = await dailyReport.sendDailyReport({ force: true });
    res.json({ success: true, data: result });
  } catch (e) {
    res.status(500).json({ error: 'Failed to send the daily report', details: e.message });
  }
});

// ---- WHO AM I: permissions for the signed-in super admin ----
router.get('/me', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  const pool = getMasterPool();
  try {
    await ensureSuperAdminsTable(pool);
    const r = await pool.query('SELECT id, username, full_name, email, is_active, permissions FROM super_admins WHERE id = $1', [req.user?.id]);
    if (!r.rows.length) return res.status(404).json({ error: 'Account not found' });
    const row = r.rows[0];
    res.json({
      success: true,
      data: {
        id: row.id,
        username: row.username,
        fullName: row.full_name || row.username,
        email: row.email,
        isActive: row.is_active !== false,
        permissions: normalizePermissions(row)
      }
    });
  } catch (error) {
    console.error('Super admin me error:', error);
    res.status(500).json({ error: 'Failed to load the account', message: error.message });
  } finally {
    await pool.end().catch(() => {});
  }
});

// ---- ACCOUNT: change username / password ----
router.put('/account', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  const pool = getMasterPool();
  try {
    const { currentPassword, newUsername, newPassword } = req.body;
    if (!currentPassword) {
      return res.status(400).json({ error: 'Current password is required' });
    }
    const adminId = req.user?.id;
    if (!adminId) {
      return res.status(400).json({ error: 'Account id missing from token' });
    }

    const result = await pool.query('SELECT * FROM super_admins WHERE id = $1', [adminId]);
    if (result.rows.length === 0) {
      return res.status(404).json({ error: 'Account not found' });
    }
    const admin = result.rows[0];

    const isValid = await bcrypt.compare(currentPassword, admin.password_hash);
    if (!isValid) {
      return res.status(401).json({ error: 'Current password is incorrect' });
    }

    const updates = [];
    const values = [];
    if (newUsername && String(newUsername).trim() !== admin.username) {
      const dup = await pool.query('SELECT id FROM super_admins WHERE username = $1 AND id <> $2', [String(newUsername).trim(), adminId]);
      if (dup.rows.length > 0) {
        return res.status(400).json({ error: 'Username already taken' });
      }
      updates.push(`username = $${values.length + 1}`);
      values.push(String(newUsername).trim());
    }
    if (newPassword) {
      if (String(newPassword).length < 4) {
        return res.status(400).json({ error: 'New password must be at least 4 characters' });
      }
      const hash = await bcrypt.hash(String(newPassword), 10);
      updates.push(`password_hash = $${values.length + 1}`);
      values.push(hash);
    }

    if (updates.length === 0) {
      return res.status(400).json({ error: 'Nothing to change' });
    }

    values.push(adminId);
    await pool.query(`UPDATE super_admins SET ${updates.join(', ')} WHERE id = $${values.length}`, values);
    res.json({ success: true, message: 'Account updated successfully' });
  } catch (error) {
    console.error('Super admin account update error:', error);
    res.status(500).json({ error: 'Failed to update account', message: error.message });
  } finally {
    await pool.end().catch(() => {});
  }
});

// ============================================
// PAYROLL (all branches) — visible to khalif / accounts with the payroll tab
// ============================================
router.get('/report/payroll', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    const branches = await getSelectedBranches(req.query.branchCode);
    const ETH_MONTH_NAMES = [
      'Meskerem', 'Tikimt', 'Hidar', 'Tahsas', 'Tir', 'Yekatit',
      'Megabit', 'Miazia', 'Ginbot', 'Sene'
    ];
    const ethiopianCalendar = require('../utils/ethiopianCalendar');
    const shifted = new Date(Date.now() + 3 * 3600 * 1000);
    const ethiopiaLocal = new Date(Date.UTC(
      shifted.getUTCFullYear(), shifted.getUTCMonth(), shifted.getUTCDate(), 12, 0, 0
    ));
    let currentEthMonth = 2;
    let currentEthYear = 2019;
    try {
      const eth = ethiopianCalendar.toEthiopian(ethiopiaLocal);
      currentEthYear = eth.year;
      currentEthMonth = eth.year < 2019 ? 1 : eth.month;
    } catch (e) {
      currentEthMonth = 2;
    }
    const year = parseInt(req.query.ethYear, 10) || currentEthYear;
    // For the current year only show months that have started; past years show all 10.
    const lastMonth = year === currentEthYear ? currentEthMonth : 10;

    const result = await Promise.all(branches.map(async (b) => {
      const entry = {
        branchCode: b.branch_code,
        branchName: b.branch_name || b.branch_code,
        months: [],
        doneCount: 0,
        pendingCount: 0,
        totalNet: 0,
        staffTotal: 0
      };
      const pool = await getPoolSafe(b);
      if (!pool) { entry.error = 'Database unreachable'; return entry; }
      try {
        const exists = await pool.query(
          `SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema='public' AND table_name='hr_payroll_runs') AS e`
        );
        if (!exists.rows[0].e) {
          entry.error = 'Payroll table not created in this branch yet';
          return entry;
        }
        const runs = await pool.query(
          `SELECT id, ethiopian_year, ethiopian_month, status, locked, total_gross, total_deductions, total_net,
                  done_by, done_at, created_at
             FROM hr_payroll_runs
            WHERE ethiopian_year = $1
            ORDER BY ethiopian_month DESC`,
          [year]
        );
        const byMonth = new Map();
        for (const r of runs.rows) {
          const prev = byMonth.get(r.ethiopian_month);
          if (prev) {
            // keep the most advanced run for the month
            const rank = { POSTED: 4, PAID: 3, APPROVED: 2, DRAFT: 1 };
            if ((rank[r.status] || 0) <= (rank[prev.status] || 0)) continue;
          }
          byMonth.set(r.ethiopian_month, r);
        }
        for (let m = 1; m <= lastMonth; m++) {
          const run = byMonth.get(m);
          let staffCount = 0;
          if (run) {
            try {
              const c = await pool.query('SELECT COUNT(*)::int AS c FROM hr_payroll_items WHERE run_id = $1', [run.id]);
              staffCount = c.rows[0].c;
            } catch (e) { /* ignore */ }
          }
          const isDone = !!run && (run.status === 'PAID' || run.status === 'POSTED' || run.locked === true || !!run.done_at);
          if (run) {
            if (isDone) entry.doneCount++; else entry.pendingCount++;
            entry.totalNet += parseFloat(run.total_net || 0);
            entry.staffTotal += staffCount;
          } else {
            entry.pendingCount++;
          }
          entry.months.push({
            month: m,
            monthName: ETH_MONTH_NAMES[m - 1] || `Month ${m}`,
            started: m <= currentEthMonth && year === currentEthYear || year < currentEthYear,
            done: isDone,
            status: run ? run.status : null,
            runId: run ? run.id : null,
            staffCount,
            totalGross: run ? parseFloat(run.total_gross || 0) : 0,
            totalDeductions: run ? parseFloat(run.total_deductions || 0) : 0,
            totalNet: run ? parseFloat(run.total_net || 0) : 0,
            doneBy: run ? run.done_by : null,
            doneAt: run && run.done_at ? run.done_at : null
          });
        }
        entry.totalNet = Math.round(entry.totalNet * 100) / 100;
      } catch (err) {
        entry.error = err.message;
      }
      return entry;
    }));

    const grandDone = result.reduce((s, b) => s + (b.doneCount || 0), 0);
    const grandPending = result.reduce((s, b) => s + (b.pendingCount || 0), 0);
    const grandNet = result.reduce((s, b) => s + (b.totalNet || 0), 0);

    res.json({
      success: true,
      data: {
        ethYear: year,
        currentEthYear,
        currentEthMonth,
        currentEthMonthName: ETH_MONTH_NAMES[currentEthMonth - 1] || `Month ${currentEthMonth}`,
        branches: result,
        grandDone,
        grandPending,
        grandNet: Math.round(grandNet * 100) / 100
      }
    });
  } catch (error) {
    console.error('Payroll report error:', error);
    res.status(500).json({ error: 'Failed to build the payroll report', message: error.message });
  }
});

// ============================================
// SUPER ADMIN ACCOUNTS (create / edit access) — khalif only
// ============================================
async function loadRequester(req) {
  const pool = getMasterPool();
  await ensureSuperAdminsTable(pool);
  const r = await pool.query('SELECT * FROM super_admins WHERE id = $1', [req.user?.id]);
  if (!r.rows.length) { await pool.end().catch(() => {}); return null; }
  const perms = normalizePermissions(r.rows[0]);
  if (!perms.manageUsers) { await pool.end().catch(() => {}); return null; }
  return { pool, me: r.rows[0], perms };
}

router.get('/users', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  let ctx = null;
  try {
    ctx = await loadRequester(req);
    if (!ctx) return res.status(403).json({ error: 'You do not have permission to manage accounts' });
    const r = await ctx.pool.query(
      'SELECT id, username, full_name, email, is_active, last_login, created_at, permissions FROM super_admins ORDER BY id'
    );
    res.json({
      success: true,
      data: r.rows.map((row) => ({
        id: row.id,
        username: row.username,
        fullName: row.full_name || row.username,
        email: row.email,
        isActive: row.is_active !== false,
        lastLogin: row.last_login,
        createdAt: row.created_at,
        permissions: normalizePermissions(row)
      }))
    });
  } catch (error) {
    console.error('List super admins error:', error);
    res.status(500).json({ error: 'Failed to load accounts', message: error.message });
  } finally {
    if (ctx) await ctx.pool.end().catch(() => {});
  }
});

router.post('/users', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  let ctx = null;
  try {
    ctx = await loadRequester(req);
    if (!ctx) return res.status(403).json({ error: 'You do not have permission to manage accounts' });
    const username = String(req.body.username || '').trim().toLowerCase();
    const password = String(req.body.password || '');
    const fullName = String(req.body.fullName || req.body.full_name || '').trim() || username;
    const perms = req.body.permissions && typeof req.body.permissions === 'object' ? req.body.permissions : {};
    if (!/^[a-z0-9._-]{3,50}$/.test(username)) {
      return res.status(400).json({ error: 'Username must be 3-50 characters (letters, numbers, . _ -)' });
    }
    if (password.length < 6) {
      return res.status(400).json({ error: 'Password must be at least 6 characters' });
    }
    const dup = await ctx.pool.query('SELECT id FROM super_admins WHERE LOWER(username) = $1', [username]);
    if (dup.rows.length) return res.status(400).json({ error: 'Username already exists' });
    const hash = await bcrypt.hash(password, 10);
    const tabs = Array.isArray(perms.tabs) ? perms.tabs.filter((t) => ALL_TABS.includes(t)) : DEFAULT_TABS;
    const stored = { tabs, manageUsers: perms.manageUsers === true };
    const ins = await ctx.pool.query(
      `INSERT INTO super_admins (username, password_hash, full_name, permissions)
       VALUES ($1, $2, $3, $4::jsonb)
       RETURNING id, username, full_name, is_active, permissions`,
      [username, hash, fullName, JSON.stringify(stored)]
    );
    res.json({ success: true, data: ins.rows[0] });
  } catch (error) {
    console.error('Create super admin error:', error);
    res.status(500).json({ error: 'Failed to create the account', message: error.message });
  } finally {
    if (ctx) await ctx.pool.end().catch(() => {});
  }
});

router.put('/users/:id', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  let ctx = null;
  try {
    ctx = await loadRequester(req);
    if (!ctx) return res.status(403).json({ error: 'You do not have permission to manage accounts' });
    const id = parseInt(req.params.id, 10);
    if (!id) return res.status(400).json({ error: 'Invalid account id' });
    const target = await ctx.pool.query('SELECT * FROM super_admins WHERE id = $1', [id]);
    if (!target.rows.length) return res.status(404).json({ error: 'Account not found' });
    const row = target.rows[0];
    if (isOwnerUsername(row.username) && id !== ctx.me.id) {
      return res.status(400).json({ error: 'The owner account cannot be edited here' });
    }

    const updates = [];
    const values = [];
    if (req.body.fullName !== undefined || req.body.full_name !== undefined) {
      updates.push(`full_name = $${values.length + 1}`);
      values.push(String(req.body.fullName ?? req.body.full_name));
    }
    if (req.body.isActive !== undefined || req.body.is_active !== undefined) {
      const active = req.body.isActive ?? req.body.is_active;
      if (!(isOwnerUsername(row.username) && active === false)) {
        updates.push(`is_active = $${values.length + 1}`);
        values.push(!!active);
      }
    }
    if (req.body.password) {
      const pw = String(req.body.password);
      if (pw.length < 6) return res.status(400).json({ error: 'Password must be at least 6 characters' });
      updates.push(`password_hash = $${values.length + 1}`);
      values.push(await bcrypt.hash(pw, 10));
    }
    if (req.body.permissions && typeof req.body.permissions === 'object') {
      const tabs = Array.isArray(req.body.permissions.tabs)
        ? req.body.permissions.tabs.filter((t) => ALL_TABS.includes(t))
        : DEFAULT_TABS;
      const stored = { tabs, manageUsers: req.body.permissions.manageUsers === true };
      updates.push(`permissions = $${values.length + 1}::jsonb`);
      values.push(JSON.stringify(stored));
    }
    if (!updates.length) return res.status(400).json({ error: 'Nothing to change' });
    values.push(id);
    const upd = await ctx.pool.query(
      `UPDATE super_admins SET ${updates.join(', ')} WHERE id = $${values.length}
       RETURNING id, username, full_name, is_active, permissions`,
      values
    );
    res.json({ success: true, data: upd.rows[0] });
  } catch (error) {
    console.error('Update super admin error:', error);
    res.status(500).json({ error: 'Failed to update the account', message: error.message });
  } finally {
    if (ctx) await ctx.pool.end().catch(() => {});
  }
});

router.delete('/users/:id', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  let ctx = null;
  try {
    ctx = await loadRequester(req);
    if (!ctx) return res.status(403).json({ error: 'You do not have permission to manage accounts' });
    const id = parseInt(req.params.id, 10);
    if (!id) return res.status(400).json({ error: 'Invalid account id' });
    if (id === ctx.me.id) return res.status(400).json({ error: 'You cannot delete your own account' });
    const target = await ctx.pool.query('SELECT username FROM super_admins WHERE id = $1', [id]);
    if (!target.rows.length) return res.status(404).json({ error: 'Account not found' });
    if (isOwnerUsername(target.rows[0].username)) {
      return res.status(400).json({ error: 'The owner account cannot be deleted' });
    }
    await ctx.pool.query('DELETE FROM super_admins WHERE id = $1', [id]);
    res.json({ success: true });
  } catch (error) {
    console.error('Delete super admin error:', error);
    res.status(500).json({ error: 'Failed to delete the account', message: error.message });
  } finally {
    if (ctx) await ctx.pool.end().catch(() => {});
  }
});

module.exports = router;