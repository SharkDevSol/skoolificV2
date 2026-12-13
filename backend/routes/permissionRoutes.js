/**
 * Attendance permission requests.
 *
 * Parent app: a guardian selects a student, one or more dates (Ethiopian
 * picker, past/today/future allowed), writes a reason and sends.
 * Staff app: only the assigned class teacher sees the request and can
 * Call / Approve / Reject. Approving writes PERMISSION (LEAVE) attendance
 * for every selected day and notifies the parent.
 */

const express = require('express');
const router = express.Router();
const pool = require('../config/db');
const dbManager = require('../services/DatabaseConnectionManager');
const jwt = require('jsonwebtoken');
const ethCal = require('../utils/ethiopianCalendar');
const { syncWeeklyGrid } = require('../services/weeklyAttendanceSync');

let branchAuth = null;
try {
  branchAuth = require('../middleware/branchAuth');
} catch (_) {}

const branchMiddleware = (req, res, next) => {
  const authHeader = req.headers['authorization'];
  if (authHeader && branchAuth) {
    if (typeof branchAuth.authenticateWithBranchAllowExpired === 'function') {
      return branchAuth.authenticateWithBranchAllowExpired(req, res, next);
    }
    if (typeof branchAuth.authenticateWithBranch === 'function') {
      return branchAuth.authenticateWithBranch(req, res, next);
    }
  }
  if (branchAuth && typeof branchAuth.validateBranchCode === 'function') {
    return branchAuth.validateBranchCode(req, res, next);
  }
  next();
};

router.use(branchMiddleware);

async function getDb(req) {
  if (req.branchPool) return req.branchPool;
  let branchCode = req.headers['x-branch-code'] || req.query.branchCode;
  if (!branchCode && req.headers.authorization) {
    try {
      const decoded = jwt.decode(req.headers.authorization.split(' ')[1]);
      branchCode = decoded?.branchCode || decoded?.branch_code;
    } catch (_) {}
  }
  if (branchCode && dbManager) {
    try {
      return await dbManager.getPool(String(branchCode).toUpperCase());
    } catch (_) {}
  }
  return pool;
}

function validIdentifier(value) {
  return /^[a-zA-Z0-9_]+$/.test(String(value || ''));
}

function toYmd(value) {
  const raw = String(value || '').trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(raw)) return null;
  const d = new Date(`${raw}T00:00:00Z`);
  if (Number.isNaN(d.getTime())) return null;
  return raw;
}

function ethParts(value) {
  let d;
  if (value instanceof Date) {
    d = new Date(value.getFullYear(), value.getMonth(), value.getDate(), 12);
  } else {
    const ymd = toYmd(value) || String(value || '').slice(0, 10);
    d = new Date(`${ymd}T12:00:00Z`);
  }
  if (Number.isNaN(d.getTime())) {
    d = new Date();
  }
  const eth = ethCal.toEthiopian(d);
  return {
    year: Number(eth.year),
    month: Number(eth.month),
    day: Number(eth.day),
    dayOfWeek: ethCal.getEthiopianDayOfWeek(Number(eth.year), Number(eth.month), Number(eth.day)),
    weekNumber: Math.ceil(Number(eth.day) / 7),
  };
}

async function ensureTables(db) {
  await db.query('CREATE SCHEMA IF NOT EXISTS school_schema_points');
  await db.query(`
    CREATE TABLE IF NOT EXISTS school_schema_points.permission_requests (
      id SERIAL PRIMARY KEY,
      guardian_username VARCHAR(150) NOT NULL,
      student_name VARCHAR(150) NOT NULL,
      class_name VARCHAR(100) NOT NULL,
      school_id VARCHAR(80),
      guardian_phone VARCHAR(40),
      reason TEXT NOT NULL,
      status VARCHAR(20) NOT NULL DEFAULT 'pending',
      reviewed_by VARCHAR(150),
      reviewed_at TIMESTAMPTZ,
      created_at TIMESTAMPTZ DEFAULT NOW(),
      updated_at TIMESTAMPTZ DEFAULT NOW()
    )
  `);
  await db.query(`
    CREATE INDEX IF NOT EXISTS permission_requests_class_idx
      ON school_schema_points.permission_requests (class_name, status)
  `);
  await db.query(`
    CREATE TABLE IF NOT EXISTS school_schema_points.permission_request_days (
      id SERIAL PRIMARY KEY,
      request_id INTEGER NOT NULL REFERENCES school_schema_points.permission_requests(id) ON DELETE CASCADE,
      request_date DATE NOT NULL,
      eth_year INTEGER,
      eth_month INTEGER,
      eth_day INTEGER,
      attendance_marked BOOLEAN DEFAULT false,
      UNIQUE (request_id, request_date)
    )
  `);
}

async function teacherRows(db, className) {
  try {
    const res = await db.query(
      `SELECT ct.teacher_name, ct.global_staff_id,
              COALESCE(su.username, ct.teacher_name) AS username
         FROM school_schema_points.class_teachers ct
         LEFT JOIN staff_users su ON su.global_staff_id = ct.global_staff_id
        WHERE LOWER(TRIM(ct.assigned_class)) = LOWER(TRIM($1))
          AND (ct.is_active = TRUE OR ct.is_active IS NULL)`,
      [className]
    );
    return res.rows;
  } catch (_) {
    try {
      const res = await db.query(
        `SELECT teacher_name, global_staff_id, teacher_name AS username
           FROM school_schema_points.class_teachers
          WHERE LOWER(TRIM(assigned_class)) = LOWER(TRIM($1))
            AND (is_active = TRUE OR is_active IS NULL)`,
        [className]
      );
      return res.rows;
    } catch (_) {
      return [];
    }
  }
}

async function teacherClasses(db, teacherName) {
  if (!teacherName) return [];
  try {
    const res = await db.query(
      `SELECT assigned_class FROM school_schema_points.class_teachers
        WHERE (LOWER(TRIM(teacher_name)) = LOWER(TRIM($1))
               OR global_staff_id IN (SELECT global_staff_id FROM staff_users
                                       WHERE LOWER(username) = LOWER($1)))
          AND (is_active = TRUE OR is_active IS NULL)`,
      [teacherName]
    );
    return res.rows.map((r) => r.assigned_class);
  } catch (_) {
    try {
      const res = await db.query(
        `SELECT assigned_class FROM school_schema_points.class_teachers
          WHERE LOWER(TRIM(teacher_name)) = LOWER(TRIM($1))
            AND (is_active = TRUE OR is_active IS NULL)`,
        [teacherName]
      );
      return res.rows.map((r) => r.assigned_class);
    } catch (_) {
      return [];
    }
  }
}

async function guardianPhone(db, className, schoolId, studentName) {
  if (!validIdentifier(className)) return '';
  try {
    const res = await db.query(
      `SELECT guardian_phone FROM classes_schema."${className}"
        WHERE ($1 <> '' AND TRIM(school_id::text) = TRIM($1))
           OR LOWER(TRIM(student_name)) = LOWER(TRIM($2))
        LIMIT 1`,
      [String(schoolId || ''), String(studentName || '')]
    );
    const phone = String(res.rows[0]?.guardian_phone || '').trim();
    if (phone) return phone;
  } catch (_) {}

  // Fallback: any active class row for the same guardian with a phone.
  try {
    const tables = (await db.query(
      `SELECT c.table_name FROM information_schema.columns c
         JOIN information_schema.tables t
           ON t.table_schema = c.table_schema AND t.table_name = c.table_name
        WHERE c.table_schema = 'classes_schema'
          AND c.column_name = 'guardian_phone'
          AND t.table_type = 'BASE TABLE'
        LIMIT 60`
    )).rows.map((r) => r.table_name);
    for (const table of tables) {
      if (!validIdentifier(table)) continue;
      const res = await db.query(
        `SELECT guardian_phone FROM classes_schema."${table}"
          WHERE LOWER(TRIM(student_name)) = LOWER(TRIM($1))
            AND guardian_phone IS NOT NULL AND TRIM(guardian_phone::text) <> ''
          LIMIT 1`,
        [String(studentName || '')]
      ).catch(() => ({ rows: [] }));
      const phone = String(res.rows[0]?.guardian_phone || '').trim();
      if (phone) return phone;
    }
  } catch (_) {}
  return '';
}

let pushReady = false;
async function staffPush(usernames, title, body, data) {
  const list = [...new Set((usernames || []).map((u) => String(u || '').trim()).filter(Boolean))];
  if (!list.length) return;
  try {
    const svc = require('../services/PushNotificationService');
    if (!pushReady) {
      await svc.initialize().catch(() => {});
      pushReady = true;
    }
    await Promise.all(list.map((u) =>
      svc.sendToUser(u, 'staff', { title, body, data }).catch(() => {})
    ));
  } catch (e) {
    console.warn('Staff permission push skipped:', e.message);
  }
}

async function markPermissionDay(db, request, day) {
  const parts = ethParts(day.request_date);
  const studentId = String(request.school_id || '');
  const className = request.class_name;
  if (!validIdentifier(className)) return false;

  // Academic attendance store (reports / guardian attendance page).
  try {
    await db.query(
      `DELETE FROM academic_student_attendance
        WHERE student_id::text = $1 AND class_name = $2
          AND ethiopian_year = $3 AND ethiopian_month = $4 AND ethiopian_day = $5`,
      [studentId, className, parts.year, parts.month, parts.day]
    );
    await db.query(
      `INSERT INTO academic_student_attendance
         (student_id, student_name, class_name, smachine_id,
          ethiopian_year, ethiopian_month, ethiopian_day,
          day_of_week, week_number, check_in_time, status, notes, shift_number)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)`,
      [
        studentId, request.student_name, className, null,
        parts.year, parts.month, parts.day,
        parts.dayOfWeek, parts.weekNumber, '00:00', 'LEAVE',
        `Permission approved: ${request.reason || ''}`.slice(0, 500), 1,
      ]
    );
  } catch (e) {
    console.warn('Academic permission mark warning:', e.message);
  }

  // Class teacher weekly grid (E = permission).
  await syncWeeklyGrid(db, {
    className,
    studentId,
    ethYear: parts.year,
    ethMonth: parts.month,
    ethDay: parts.day,
    status: 'LEAVE',
  });

  await db.query(
    `UPDATE school_schema_points.permission_request_days
        SET attendance_marked = TRUE WHERE id = $1`,
    [day.id]
  );
  return true;
}

function daysLabel(days) {
  return days.map((d) => dayYmd(d.request_date)).join(', ');
}

function dayYmd(value) {
  if (value instanceof Date) {
    return `${value.getFullYear()}-${String(value.getMonth() + 1).padStart(2, '0')}-${String(value.getDate()).padStart(2, '0')}`;
  }
  return toYmd(value) || String(value || '').slice(0, 10);
}

// ---------------------------------------------------------------- PARENT
router.post('/request', async (req, res) => {
  try {
    const db = await getDb(req);
    await ensureTables(db);
    const {
      guardianUsername,
      studentName,
      className,
      schoolId,
      reason,
      phone,
    } = req.body || {};
    const rawDays = Array.isArray(req.body?.days) ? req.body.days : [];
    const days = [...new Set(rawDays.map(toYmd).filter(Boolean))].sort();

    if (!guardianUsername || !studentName || !className) {
      return res.status(400).json({ error: 'Guardian, student and class are required' });
    }
    if (!validIdentifier(className)) {
      return res.status(400).json({ error: 'Invalid class' });
    }
    if (!days.length) {
      return res.status(400).json({ error: 'Select at least one permission day' });
    }
    if (days.length > 60) {
      return res.status(400).json({ error: 'Too many days selected (maximum 60)' });
    }
    const cleanReason = String(reason || '').trim();
    if (!cleanReason) {
      return res.status(400).json({ error: 'Please write the reason for the permission' });
    }

    // The student must belong to this guardian.
    let belongs = false;
    try {
      const own = await db.query(
        `SELECT 1 FROM classes_schema."${className}"
          WHERE LOWER(TRIM(student_name)) = LOWER(TRIM($1))
            AND ($2 = '' OR school_id::text = $2)
            AND (LOWER(TRIM(guardian_username)) = LOWER(TRIM($3))
                 OR ($4 <> '' AND TRIM(guardian_phone::text) = $4))
          LIMIT 1`,
        [studentName, String(schoolId || ''), guardianUsername, String(phone || '')]
      );
      belongs = own.rows.length > 0;
    } catch (_) {
      belongs = true; // older class tables may not carry guardian_username
    }
    if (!belongs) {
      return res.status(403).json({ error: 'This student is not linked to this guardian' });
    }

    const guardianPhoneValue =
      (await guardianPhone(db, className, schoolId, studentName)) || String(phone || '').trim();

    const request = await db.query(
      `INSERT INTO school_schema_points.permission_requests
         (guardian_username, student_name, class_name, school_id, guardian_phone, reason)
       VALUES ($1,$2,$3,$4,$5,$6) RETURNING *`,
      [
        guardianUsername, studentName, className, String(schoolId || ''),
        guardianPhoneValue || null, cleanReason,
      ]
    );
    const row = request.rows[0];
    for (const d of days) {
      const parts = ethParts(d);
      await db.query(
        `INSERT INTO school_schema_points.permission_request_days
           (request_id, request_date, eth_year, eth_month, eth_day)
         VALUES ($1,$2,$3,$4,$5)
         ON CONFLICT (request_id, request_date) DO NOTHING`,
        [row.id, d, parts.year, parts.month, parts.day]
      );
    }

    const teachers = await teacherRows(db, className);
    await staffPush(
      teachers.map((t) => t.username),
      'Permission request',
      `${studentName} (${className}) requested permission for ${days.length} day(s): ${cleanReason}`,
      {
        type: 'permission_request',
        screen: 'permissions',
        requestId: String(row.id),
        studentName,
        className,
        guardianUsername,
        phone: guardianPhoneValue,
      }
    );

    res.json({ success: true, data: { ...row, days } });
  } catch (error) {
    console.error('Create permission request error:', error);
    res.status(500).json({ error: 'Failed to send permission request', message: error.message });
  }
});

router.get('/my', async (req, res) => {
  try {
    const db = await getDb(req);
    await ensureTables(db);
    const guardian = String(req.query.guardianUsername || '').trim();
    if (!guardian) return res.status(400).json({ error: 'guardianUsername is required' });
    const requests = await db.query(
      `SELECT * FROM school_schema_points.permission_requests
        WHERE LOWER(guardian_username) = LOWER($1)
        ORDER BY created_at DESC LIMIT 100`,
      [guardian]
    );
    const ids = requests.rows.map((r) => r.id);
    let days = [];
    if (ids.length) {
      const d = await db.query(
        `SELECT * FROM school_schema_points.permission_request_days
          WHERE request_id = ANY($1) ORDER BY request_date`,
        [ids]
      );
      days = d.rows;
    }
    const data = requests.rows.map((r) => ({
      ...r,
      days: days
        .filter((d) => d.request_id === r.id)
        .map((d) => ({ ...d, request_date: dayYmd(d.request_date) })),
    }));
    res.json({ success: true, data });
  } catch (error) {
    console.error('List guardian permission requests error:', error);
    res.status(500).json({ error: 'Failed to load permissions', message: error.message });
  }
});

// ---------------------------------------------------------------- STAFF
router.get('/requests', async (req, res) => {
  try {
    const db = await getDb(req);
    await ensureTables(db);
    const teacherName = String(req.query.teacherName || '').trim();
    const className = String(req.query.className || '').trim();
    const status = String(req.query.status || '').trim().toLowerCase();

    const params = [];
    const where = [];
    if (className) {
      params.push(className);
      where.push(`LOWER(TRIM(class_name)) = LOWER(TRIM($${params.length}))`);
    } else if (teacherName) {
      const classes = await teacherClasses(db, teacherName);
      if (!classes.length) {
        return res.json({ success: true, data: [] });
      }
      params.push(classes);
      where.push(`class_name = ANY($${params.length})`);
    }
    if (status && status !== 'all') {
      params.push(status);
      where.push(`status = $${params.length}`);
    }
    const sql = `SELECT * FROM school_schema_points.permission_requests
                 ${where.length ? 'WHERE ' + where.join(' AND ') : ''}
                 ORDER BY CASE WHEN status = 'pending' THEN 0 ELSE 1 END,
                          created_at DESC LIMIT 200`;
    const requests = await db.query(sql, params);
    const ids = requests.rows.map((r) => r.id);
    let days = [];
    if (ids.length) {
      const d = await db.query(
        `SELECT * FROM school_schema_points.permission_request_days
          WHERE request_id = ANY($1) ORDER BY request_date`,
        [ids]
      );
      days = d.rows;
    }
    const data = requests.rows.map((r) => ({
      ...r,
      days: days
        .filter((d) => d.request_id === r.id)
        .map((d) => ({ ...d, request_date: dayYmd(d.request_date) })),
    }));
    res.json({ success: true, data });
  } catch (error) {
    console.error('List staff permission requests error:', error);
    res.status(500).json({ error: 'Failed to load permission requests', message: error.message });
  }
});

router.post('/:id/approve', async (req, res) => {
  try {
    const db = await getDb(req);
    await ensureTables(db);
    const id = parseInt(req.params.id, 10);
    const teacherName = String(req.body?.teacherName || '').trim();
    if (!Number.isFinite(id)) return res.status(400).json({ error: 'Invalid request id' });

    const request = await db.query(
      'SELECT * FROM school_schema_points.permission_requests WHERE id = $1',
      [id]
    );
    if (!request.rows.length) return res.status(404).json({ error: 'Request not found' });
    const row = request.rows[0];
    if (row.status === 'approved') {
      return res.json({ success: true, data: row, already: true });
    }

    if (teacherName) {
      const classes = await teacherClasses(db, teacherName);
      if (classes.length && !classes.some((c) => String(c).toLowerCase() === String(row.class_name).toLowerCase())) {
        return res.status(403).json({ error: 'You are not the class teacher for this class' });
      }
    }

    const days = await db.query(
      'SELECT * FROM school_schema_points.permission_request_days WHERE request_id = $1 ORDER BY request_date',
      [id]
    );
    for (const day of days.rows) {
      await markPermissionDay(db, row, day);
    }

    const updated = await db.query(
      `UPDATE school_schema_points.permission_requests
          SET status = 'approved', reviewed_by = $1, reviewed_at = NOW(), updated_at = NOW()
        WHERE id = $2 RETURNING *`,
      [teacherName || null, id]
    );

    const { notifyGuardianPush } = require('../services/guardianPush');
    notifyGuardianPush(
      row.guardian_username,
      'Permission approved',
      `${row.student_name}: permission approved.`,
      {
        type: 'permission',
        status: 'approved',
        requestId: String(id),
        studentName: row.student_name,
        className: row.class_name,
        _i18n: {
          titleKey: 'permission_approved_title',
          key: 'permission_approved_body',
          params: [row.student_name, daysLabel(days.rows)],
        },
      }
    ).catch(() => {});

    res.json({ success: true, data: { ...updated.rows[0], days: days.rows } });
  } catch (error) {
    console.error('Approve permission error:', error);
    res.status(500).json({ error: 'Failed to approve permission', message: error.message });
  }
});

router.post('/:id/reject', async (req, res) => {
  try {
    const db = await getDb(req);
    await ensureTables(db);
    const id = parseInt(req.params.id, 10);
    const teacherName = String(req.body?.teacherName || '').trim();
    if (!Number.isFinite(id)) return res.status(400).json({ error: 'Invalid request id' });

    const request = await db.query(
      'SELECT * FROM school_schema_points.permission_requests WHERE id = $1',
      [id]
    );
    if (!request.rows.length) return res.status(404).json({ error: 'Request not found' });
    const row = request.rows[0];

    if (teacherName) {
      const classes = await teacherClasses(db, teacherName);
      if (classes.length && !classes.some((c) => String(c).toLowerCase() === String(row.class_name).toLowerCase())) {
        return res.status(403).json({ error: 'You are not the class teacher for this class' });
      }
    }

    const updated = await db.query(
      `UPDATE school_schema_points.permission_requests
          SET status = 'rejected', reviewed_by = $1, reviewed_at = NOW(), updated_at = NOW()
        WHERE id = $2 RETURNING *`,
      [teacherName || null, id]
    );
    const days = await db.query(
      'SELECT * FROM school_schema_points.permission_request_days WHERE request_id = $1 ORDER BY request_date',
      [id]
    );

    const { notifyGuardianPush } = require('../services/guardianPush');
    notifyGuardianPush(
      row.guardian_username,
      'Permission rejected',
      `${row.student_name}: permission was rejected.`,
      {
        type: 'permission',
        status: 'rejected',
        requestId: String(id),
        studentName: row.student_name,
        className: row.class_name,
        _i18n: {
          titleKey: 'permission_rejected_title',
          key: 'permission_rejected_body',
          params: [row.student_name, daysLabel(days.rows)],
        },
      }
    ).catch(() => {});

    res.json({ success: true, data: { ...updated.rows[0], days: days.rows } });
  } catch (error) {
    console.error('Reject permission error:', error);
    res.status(500).json({ error: 'Failed to reject permission', message: error.message });
  }
});

module.exports = router;
