const express = require('express');
const router = express.Router();
const pool = require('../config/db');
const { authenticateWithBranch } = require('../middleware/branchAuth');

/* ------------------------------------------------------------------ helpers */

function safeClass(name) {
  const v = String(name || '').trim();
  if (!/^[A-Za-z0-9_]+$/.test(v)) throw new Error('Invalid class name');
  return v;
}

function parseDate(v, fallback) {
  const d = v ? new Date(String(v) + 'T00:00:00') : fallback;
  return Number.isNaN(d.getTime()) ? fallback : d;
}

function ymd(d) {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

async function notifyClassTeacher(db, className, title, body, data) {
  try {
    let rows = [];
    try {
      const r = await db.query(
        `SELECT COALESCE(su.username, ct.teacher_name) AS username
           FROM school_schema_points.class_teachers ct
           LEFT JOIN staff_users su ON su.global_staff_id = ct.global_staff_id
          WHERE LOWER(TRIM(ct.assigned_class)) = LOWER(TRIM($1))
            AND (ct.is_active = TRUE OR ct.is_active IS NULL)`,
        [className]
      );
      rows = r.rows;
    } catch (_) {
      const r = await db.query(
        `SELECT teacher_name AS username
           FROM school_schema_points.class_teachers
          WHERE LOWER(TRIM(assigned_class)) = LOWER(TRIM($1))
            AND (is_active = TRUE OR is_active IS NULL)`,
        [className]
      ).catch(() => ({ rows: [] }));
      rows = r.rows;
    }
    const usernames = [...new Set(rows.map((r) => String(r.username || '').trim()).filter(Boolean))];
    if (!usernames.length) return;
    const svc = require('../services/PushNotificationService');
    await svc.initialize().catch(() => {});
    await Promise.all(usernames.map((u) =>
      svc.sendToUser(u, 'staff', { title, body, data }).catch(() => {})
    ));
  } catch (e) {
    console.warn('Staff homework push skipped:', e.message);
  }
}

function normStatus(v) {
  const s = String(v || '').trim().toUpperCase();
  if (!s) return null;
  if (s === 'P' || s === 'PRESENT') return 'present';
  if (s === 'A' || s === 'ABSENT') return 'absent';
  if (s === 'L' || s === 'LATE') return 'late';
  if (s === 'E' || s === 'PE' || s === 'PERMISSION' || s === 'LEAVE' || s === 'EXCUSED') return 'permission';
  return null;
}

async function getSchoolDayNames(db) {
  try {
    const settings = await db.query(
      'SELECT school_days FROM academic_student_attendance_settings ORDER BY id LIMIT 1'
    );
    const rawDays = settings.rows[0]?.school_days;
    if (Array.isArray(rawDays) && rawDays.length) {
      return rawDays.map(d => String(d).toLowerCase());
    }
  } catch (_) {}
  return ['monday', 'tuesday', 'wednesday', 'thursday', 'friday'];
}

function schoolDaysBetween(from, to, schoolDayNames) {
  const dayNames = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
  const today = new Date();
  today.setHours(23, 59, 59, 999);
  const end = to < today ? to : today;
  const days = [];
  for (let cursor = new Date(from); cursor <= end; cursor.setDate(cursor.getDate() + 1)) {
    const name = dayNames[(cursor.getDay() + 6) % 7];
    if (schoolDayNames.includes(name)) days.push(ymd(cursor));
  }
  return days;
}

async function classAttendanceTotals(db, className, from, to, schoolDayNames) {
  const schema = `class_${className}_weekly_attendance`;
  const tables = (await db.query(
    `SELECT table_name FROM information_schema.tables
      WHERE table_schema = $1 AND table_name LIKE 'week_%'`,
    [schema]
  )).rows.map(r => r.table_name);

  const dayColumns = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
  const totals = { present: 0, absent: 0, late: 0, permission: 0 };
  const markedDates = new Set();
  const studentKeys = new Set();

  for (const table of tables) {
    const match = table.match(/^week_(\d{4})_(\d{2})_(\d{2})$/);
    if (!match) continue;
    const weekStart = new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]));
    if (Number.isNaN(weekStart.getTime())) continue;
    const weekEnd = new Date(weekStart);
    weekEnd.setDate(weekEnd.getDate() + 6);
    if (weekEnd < from || weekStart > to) continue;

    const rows = (await db.query(`SELECT * FROM "${schema}"."${table}"`)).rows;
    for (const row of rows) {
      const studentKey = String(row.school_id || row.student_name || '').trim();
      if (studentKey) studentKeys.add(studentKey);
      for (let index = 0; index < 7; index++) {
        const date = new Date(weekStart);
        date.setDate(date.getDate() + index);
        if (date < from || date > to) continue;
        const status = normStatus(row[dayColumns[index]]);
        if (!status) continue;
        totals[status] += 1;
        markedDates.add(ymd(date));
      }
    }
  }

  const marked = totals.present + totals.absent + totals.late + totals.permission;
  const schoolDays = schoolDaysBetween(from, to, schoolDayNames);
  const studentCount = studentKeys.size;
  const possible = studentCount * (schoolDays.length || 0);
  const rate = possible
    ? Math.min(100, (totals.present / possible) * 100)
    : (marked ? Math.min(100, (totals.present / marked) * 100) : 0);
  return {
    className,
    ...totals,
    totalMarked: marked,
    students: studentCount,
    markedDays: markedDates.size,
    schoolDays: schoolDays.length,
    rate: Number(rate.toFixed(1)),
  };
}

/**
 * Return the live roster for a class from classes_schema. The smart report
 * must show the students who are actually in the class even when nobody has
 * marked attendance in the selected period yet (for example the current
 * week). Without this the report showed "0 students" for a 45-student class.
 */
async function loadClassRoster(db, className) {
  try {
    const table = await db.query(
      `SELECT table_name FROM information_schema.tables
        WHERE table_schema = 'classes_schema' AND LOWER(table_name) = LOWER($1)
        LIMIT 1`,
      [className]
    );
    if (!table.rows.length) return [];
    const actual = String(table.rows[0].table_name);
    if (!/^[A-Za-z0-9_]+$/.test(actual)) return [];

    const activeCol = await db.query(
      `SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'classes_schema' AND table_name = $1 AND column_name = 'is_active'`,
      [actual]
    );
    const activeFilter = activeCol.rows.length
      ? 'AND (cs.is_active = TRUE OR cs.is_active IS NULL)'
      : '';

    const rows = await db.query(`
      SELECT DISTINCT ON (TRIM(cs.school_id::text))
             TRIM(cs.school_id::text) AS school_id,
             COALESCE(TRIM(cs.class_id::text), TRIM(cs.school_id::text)) AS class_id,
             TRIM(cs.student_name) AS student_name
        FROM classes_schema."${actual}" cs
       WHERE cs.school_id IS NOT NULL
         AND cs.student_name IS NOT NULL
         AND TRIM(cs.student_name) <> ''
         ${activeFilter}
       ORDER BY TRIM(cs.school_id::text), cs.id DESC
    `);
    return rows.rows;
  } catch (error) {
    console.warn(`Smart report roster unavailable for ${className}:`, error.message);
    return [];
  }
}

async function getClassTeacher(db, className) {
  const where = `LOWER(TRIM(assigned_class)) = LOWER(TRIM($1))
                 AND (is_active = TRUE OR is_active IS NULL)`;
  try {
    const result = await db.query(
      `SELECT teacher_name, global_staff_id
         FROM school_schema_points.class_teachers
        WHERE ${where}
        ORDER BY updated_at DESC NULLS LAST, id DESC
        LIMIT 1`,
      [className]
    );
    return result.rows[0] || null;
  } catch (_) {
    try {
      const result = await db.query(
        `SELECT teacher_name, global_staff_id
           FROM school_schema_points.class_teachers
          WHERE ${where}
          LIMIT 1`,
        [className]
      );
      return result.rows[0] || null;
    } catch (_) {
      return null;
    }
  }
}

/* --------------------------------------------------------------- attendance */

router.get('/attendance', authenticateWithBranch, async (req, res) => {
  try {
    const className = safeClass(req.query.className);
    const to = parseDate(req.query.to, new Date());
    const defaultFrom = new Date(to);
    defaultFrom.setDate(defaultFrom.getDate() - 29);
    const from = parseDate(req.query.from, defaultFrom);
    if (from > to) return res.status(400).json({ error: 'from must be before to' });

    const db = req.branchPool || pool;
    const schema = `class_${className}_weekly_attendance`;
    const tables = (await db.query(
      `SELECT table_name FROM information_schema.tables WHERE table_schema = $1 AND table_name LIKE 'week_%'`,
      [schema]
    )).rows.map(r => r.table_name);

    const dayNames = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
    const students = new Map();
    const dayTotals = new Map();
    const weekTotals = new Map();

    const getStudent = (schoolId, name, classId) => {
      const key = String(schoolId || name).trim();
      if (!students.has(key)) {
        students.set(key, {
          schoolId: String(schoolId || ''),
          classId: classId ? String(classId) : '',
          name: String(name || ''),
          present: 0,
          absent: 0,
          late: 0,
          permission: 0,
          records: [],
          longestAbsent: 0,
          longestLate: 0,
          longestPermission: 0,
        });
      }
      return students.get(key);
    };

    for (const table of tables) {
      const m = table.match(/^week_(\d{4})_(\d{2})_(\d{2})$/);
      if (!m) continue;
      const weekStart = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]));
      if (Number.isNaN(weekStart.getTime())) continue;
      const weekEnd = new Date(weekStart);
      weekEnd.setDate(weekEnd.getDate() + 6);
      if (weekEnd < from || weekStart > to) continue;

      const rows = (await db.query(`SELECT * FROM "${schema}"."${table}"`)).rows;
      const weekKey = ymd(weekStart);
      if (!weekTotals.has(weekKey)) {
        weekTotals.set(weekKey, { start: weekKey, end: ymd(weekEnd), present: 0, absent: 0, late: 0, permission: 0 });
      }
      const wk = weekTotals.get(weekKey);

      for (const row of rows) {
        const student = getStudent(row.school_id, row.student_name, row.class_id);
        for (let i = 0; i < 7; i++) {
          const date = new Date(weekStart);
          date.setDate(date.getDate() + i);
          if (date < from || date > to) continue;
          const status = normStatus(row[dayNames[i]]);
          if (!status) continue;
          const key = ymd(date);
          student.records.push({ date: key, status });
          student[status]++;
          if (!dayTotals.has(key)) dayTotals.set(key, { date: key, present: 0, absent: 0, late: 0, permission: 0 });
          dayTotals.get(key)[status]++;
          wk[status]++;
        }
      }
    }

    // Merge the live class roster so every student appears in the report even
    // if the selected week/month has no attendance marks yet.
    const roster = await loadClassRoster(db, className);
    if (roster.length > 0) {
      const rosterIds = new Set(roster.map(r => String(r.school_id || r.student_name)));
      // Drop stale attendance-only rows for students no longer in the class.
      for (const key of [...students.keys()]) {
        if (!rosterIds.has(key)) students.delete(key);
      }
      for (const row of roster) {
        const key = String(row.school_id || row.student_name);
        const existing = students.get(key);
        if (existing) {
          existing.name = row.student_name || existing.name;
          existing.classId = row.class_id || existing.classId;
          existing.schoolId = row.school_id || existing.schoolId;
        } else {
          const created = getStudent(row.school_id, row.student_name, row.class_id);
          created.unmarked = true;
        }
      }
    }

    // School-day denominator: a student is measured against the school days
    // in the selected period, not only the days where somebody happened to
    // mark attendance. This makes "1 absent of 5 school days" equal 20%.
    const schoolDayNames = await getSchoolDayNames(db);
    const schoolDays = schoolDaysBetween(from, to, schoolDayNames);
    const schoolDayCount = schoolDays.length;

    const studentList = [...students.values()].map(s => {
      s.records.sort((a, b) => a.date.localeCompare(b.date));
      let curAbsent = 0, curLate = 0, curPerm = 0;
      for (const r of s.records) {
        if (r.status === 'absent') curAbsent++; else curAbsent = 0;
        if (r.status === 'late') curLate++; else curLate = 0;
        if (r.status === 'permission') curPerm++; else curPerm = 0;
        s.longestAbsent = Math.max(s.longestAbsent, curAbsent);
        s.longestLate = Math.max(s.longestLate, curLate);
        s.longestPermission = Math.max(s.longestPermission, curPerm);
      }
      s.flags = [];
      if (s.longestAbsent >= 3) s.flags.push(`${s.longestAbsent} consecutive absences`);
      if (s.longestLate >= 3) s.flags.push(`${s.longestLate} consecutive late days`);
      if (s.longestPermission >= 3) s.flags.push(`${s.longestPermission} consecutive permissions`);
      s.totalMarked = s.present + s.absent + s.late + s.permission;
      s.unmarked = s.totalMarked === 0;
      s.attendanceRate = schoolDayCount
        ? Math.min(100, (s.present / schoolDayCount) * 100)
        : 0;
      return s;
    }).sort((a, b) => a.name.localeCompare(b.name));

    const totals = { present: 0, absent: 0, late: 0, permission: 0 };
    for (const s of studentList) {
      totals.present += s.present;
      totals.absent += s.absent;
      totals.late += s.late;
      totals.permission += s.permission;
    }
    const classPossible = studentList.length * schoolDayCount;
    totals.attendanceRate = classPossible
      ? Number(Math.min(100, (totals.present / classPossible) * 100).toFixed(1))
      : 0;
    const days = [...dayTotals.values()].sort((a, b) => a.date.localeCompare(b.date));
    const weeks = [...weekTotals.values()].sort((a, b) => a.start.localeCompare(b.start));
    const classTeacher = await getClassTeacher(db, className);

    res.json({
      className,
      classTeacher,
      from: ymd(from),
      to: ymd(to),
      totals: {
        ...totals,
        students: studentList.length,
        schoolDays: schoolDayCount,
        markedDays: days.length,
        unmarkedStudents: studentList.filter(s => s.unmarked).length,
      },
      schoolDays,
      days,
      weeks,
      students: studentList,
    });
  } catch (error) {
    console.error('Smart attendance report error:', error);
    res.status(500).json({ error: 'Failed to build attendance report', details: error.message });
  }
});

/* ------------------------------------------------------- attendance ranking */

router.get('/attendance-ranking', authenticateWithBranch, async (req, res) => {
  try {
    const db = req.branchPool || pool;
    const to = parseDate(req.query.to, new Date());
    const defaultFrom = new Date(to);
    defaultFrom.setDate(defaultFrom.getDate() - 6);
    const from = parseDate(req.query.from, defaultFrom);
    if (from > to) return res.status(400).json({ error: 'from must be before to' });

    const spanDays = Math.max(1, Math.round((to - from) / 86400000) + 1);
    const previousTo = new Date(from);
    previousTo.setDate(previousTo.getDate() - 1);
    const previousFrom = new Date(previousTo);
    previousFrom.setDate(previousFrom.getDate() - (spanDays - 1));

    const schoolDayNames = await getSchoolDayNames(db);
    const schemaRows = await db.query(
      `SELECT schema_name FROM information_schema.schemata
        WHERE schema_name LIKE 'class_%_weekly_attendance' ORDER BY schema_name`
    );
    const classes = [];
    for (const row of schemaRows.rows) {
      const match = String(row.schema_name).match(/^class_(.+)_weekly_attendance$/);
      if (!match) continue;
      const className = match[1];
      try {
        const current = await classAttendanceTotals(db, className, from, to, schoolDayNames);
        if (!current.totalMarked) continue;
        const previous = await classAttendanceTotals(db, className, previousFrom, previousTo, schoolDayNames);
        classes.push({ ...current, previousRate: previous.rate });
      } catch (_) {
        // Skip a class whose schema cannot be read.
      }
    }

    classes.sort((a, b) => b.rate - a.rate || b.present - a.present || a.className.localeCompare(b.className));
    const ranked = classes.map((item, index) => ({ ...item, rank: index + 1 }));

    const previousSorted = [...ranked]
      .filter((item) => item.previousRate > 0)
      .sort((a, b) => b.previousRate - a.previousRate || a.className.localeCompare(b.className));
    const previousRank = new Map(previousSorted.map((item, index) => [item.className, index + 1]));
    for (const item of ranked) {
      const before = previousRank.get(item.className);
      item.previousRank = before || null;
      item.movement = before && before !== item.rank ? before - item.rank : 0;
    }

    res.json({
      from: ymd(from),
      to: ymd(to),
      previousFrom: ymd(previousFrom),
      previousTo: ymd(previousTo),
      schoolDays: schoolDaysBetween(from, to, schoolDayNames).length,
      classes: ranked,
    });
  } catch (error) {
    console.error('Attendance ranking error:', error);
    res.status(500).json({ error: 'Failed to build attendance ranking', details: error.message });
  }
});

/* --------------------------------------------------------------- marks report */

const SUBJECT_SCHEMA_ALIASES = {
  tarbiya: ['subject_tarbiya_schema', 'subject_terbiya_schema', 'subject_tarbia_schema'],
  terbiya: ['subject_terbiya_schema', 'subject_tarbiya_schema', 'subject_tarbia_schema'],
  tarbia: ['subject_tarbia_schema', 'subject_tarbiya_schema', 'subject_terbiya_schema'],
  tarbiyah: ['subject_tarbiya_schema', 'subject_terbiya_schema', 'subject_tarbia_schema'],
  somali: ['subject_somali_schema', 'subject_soomali_schema'],
  soomali: ['subject_soomali_schema', 'subject_somali_schema'],
  g_s: ['subject_g_s_schema', 'subject_g_science_schema'],
  g_science: ['subject_g_science_schema', 'subject_g_s_schema'],
  general_science: ['subject_g_science_schema', 'subject_g_s_schema'],
  social: ['subject_social_schema', 'subject_s_science_schema'],
  s_science: ['subject_s_science_schema', 'subject_social_schema'],
  social_science: ['subject_s_science_schema', 'subject_social_schema'],
};

function cleanKey(value) {
  return String(value || '')
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9\u0600-\u06FF\u1200-\u137F]+/g, '_')
    .replace(/^_+|_+$/g, '');
}

function subjectSchemaBase(subjectName) {
  return `subject_${cleanKey(subjectName)}_schema`;
}

async function resolveSubjectSchema(db, subjectName) {
  const base = subjectSchemaBase(subjectName);
  const key = cleanKey(subjectName);
  const candidates = [base, ...(SUBJECT_SCHEMA_ALIASES[key] || [])];
  try {
    const found = await db.query(
      'SELECT schema_name FROM information_schema.schemata WHERE schema_name = ANY($1)',
      [candidates]
    );
    for (const candidate of candidates) {
      if (found.rows.some(r => r.schema_name === candidate)) return candidate;
    }
    const fuzzy = await db.query(
      'SELECT schema_name FROM information_schema.schemata WHERE schema_name LIKE $1 LIMIT 1',
      [`%${key}%`]
    );
    if (fuzzy.rows.length) return fuzzy.rows[0].schema_name;
  } catch (_) {}
  return base;
}

function buildMarkColumnMap(columns) {
  const map = new Map();
  for (const column of columns) {
    const key = cleanKey(column);
    map.set(key, column);
    map.set(key.replace(/_/g, ''), column);
  }
  return map;
}

function pickMarkColumn(map, name) {
  const key = cleanKey(name);
  return map.get(key) || map.get(key.replace(/_/g, '')) || null;
}

function gradeForTotal(total) {
  if (total >= 85) return 'Very Good';
  if (total >= 75) return 'Good';
  if (total >= 60) return 'Not Bad';
  if (total > 0) return 'Poor';
  return 'Call parent';
}

async function markAssignmentReport(db, subjectName, className, termNumber) {
  const schema = await resolveSubjectSchema(db, subjectName);
  const tableName = `${String(className).toLowerCase()}_term_${termNumber}`;
  const exists = await db.query(
    'SELECT 1 FROM information_schema.tables WHERE table_schema = $1 AND table_name = $2 LIMIT 1',
    [schema, tableName]
  );
  if (!exists.rows.length) {
    return { subjectName, className, termNumber, exists: false, components: [], students: [], stats: null };
  }

  let markComponents = [];
  let passThreshold = 50;
  try {
    const config = await db.query(
      `SELECT mark_components, pass_threshold FROM "${schema}".form_config
        WHERE LOWER(class_name) = LOWER($1) AND term_number = $2 LIMIT 1`,
      [className, termNumber]
    );
    if (config.rows.length) {
      const raw = config.rows[0].mark_components;
      markComponents = Array.isArray(raw) ? raw : (typeof raw === 'string' ? JSON.parse(raw) : []);
      passThreshold = Number(config.rows[0].pass_threshold) || 50;
    }
  } catch (_) {}

  const columnRows = await db.query(
    'SELECT column_name FROM information_schema.columns WHERE table_schema = $1 AND table_name = $2',
    [schema, tableName]
  );
  const actualColumns = columnRows.rows.map(r => r.column_name);
  const columnMap = buildMarkColumnMap(actualColumns);

  const ignored = new Set(['id', 'student_name', 'age', 'gender', 'total', 'pass_status',
    'is_locked', 'locked_at', 'locked_by', 'created_at', 'updated_at', 'school_id', 'class_id', 'roll_number']);
  if (!markComponents.length) {
    const detected = actualColumns.filter(c => !ignored.has(c));
    const perPiece = detected.length ? Math.floor(100 / detected.length) : 0;
    const remainder = 100 - perPiece * detected.length;
    markComponents = detected.map((name, index) => ({
      name,
      percentage: index === detected.length - 1 ? perPiece + remainder : perPiece,
    }));
  }

  const components = markComponents.map((component, index) => ({
    name: component.name || component.component_name || `Component ${index + 1}`,
    max: Number(component.percentage ?? component.max ?? 0),
    column: pickMarkColumn(columnMap, component.name || component.component_name || ''),
  }));

  const rows = (await db.query(`SELECT * FROM "${schema}"."${tableName}"`)).rows;
  const students = [];

  for (const row of rows) {
    const name = String(row.student_name || '').trim();
    if (!name) continue;
    const scores = components.map(component => {
      const raw = component.column ? row[component.column] : 0;
      const value = Number(raw) || 0;
      const max = component.max || 0;
      return {
        name: component.name,
        value,
        max,
        percentage: max ? (value / max) * 100 : 0,
        low: max > 0 && value < max * 0.5,
      };
    });
    const rawTotal = Number(row.total);
    const total = Number.isFinite(rawTotal) ? Math.min(rawTotal, 100) : scores.reduce((sum, s) => sum + s.value, 0);
    const marked = total > 0 || scores.some(s => s.value > 0);
    const componentsRequired = scores.filter(s => s.max > 0).length;
    const componentsEntered = scores.filter(s => s.max > 0 && s.value > 0).length;
    const complete = componentsRequired > 0 && componentsEntered >= componentsRequired;
    const lowComponents = marked ? scores.filter(s => s.low).map(s => s.name) : [];
    const weakest = scores.length
      ? scores.reduce((worst, s) => (s.percentage < worst.percentage ? s : worst), scores[0])
      : null;
    students.push({
      studentName: name,
      schoolId: row.school_id !== undefined && row.school_id !== null ? String(row.school_id) : '',
      classId: row.class_id !== undefined && row.class_id !== null ? String(row.class_id) : '',
      total,
      marked,
      complete,
      componentsEntered,
      componentsRequired,
      passStatus: complete
        ? (total >= passThreshold ? 'Pass' : 'Fail')
        : (marked ? 'Incomplete' : (row.pass_status || 'Fail')),
      grade: complete ? gradeForTotal(total) : (marked ? 'Incomplete' : ''),
      lowComponents,
      weakestComponent: weakest && marked ? weakest.name : '',
      scores,
    });
  }

  const markedStudents = students.filter(s => s.marked);
  const completeStudents = students.filter(s => s.complete);
  const componentStats = components.map((component, index) => {
    // Only scores that were actually entered count. Blank component cells
    // are stored as 0 by the mark-list table and must not be averaged as a
    // real zero, otherwise every class looks like 0.13/5.
    const values = markedStudents
      .map(s => s.scores[index])
      .filter(v => v && v.value > 0);
    const count = values.length;
    const average = count ? values.reduce((sum, v) => sum + v.value, 0) / count : 0;
    const highest = count ? Math.max(...values.map(v => v.value)) : 0;
    const lowest = count ? Math.min(...values.map(v => v.value)) : 0;
    const rate = component.max ? (average / component.max) * 100 : 0;
    const lowCount = values.filter(v => component.max > 0 && v.value < component.max * 0.5).length;
    return {
      name: component.name,
      max: component.max,
      markedCount: count,
      average: Number(average.toFixed(2)),
      highest,
      lowest,
      rate: Number(rate.toFixed(1)),
      lowCount,
      low: count > 0 && rate < 50,
    };
  });

  const totals = completeStudents.map(s => s.total);
  const passCount = completeStudents.filter(s => s.passStatus === 'Pass').length;
  const stats = {
    students: students.length,
    marked: markedStudents.length,
    complete: completeStudents.length,
    partial: markedStudents.length - completeStudents.length,
    unmarked: students.length - markedStudents.length,
    average: totals.length ? Number((totals.reduce((sum, v) => sum + v, 0) / totals.length).toFixed(2)) : 0,
    highest: totals.length ? Math.max(...totals) : 0,
    lowest: totals.length ? Math.min(...totals) : 0,
    passCount,
    failCount: completeStudents.length - passCount,
    passRate: completeStudents.length ? Number(((passCount / completeStudents.length) * 100).toFixed(1)) : 0,
    passThreshold,
    lowComponents: componentStats.filter(c => c.low).map(c => c.name),
    lowStudents: completeStudents.filter(s => s.total < passThreshold).length,
  };

  return {
    subjectName,
    className,
    termNumber,
    exists: true,
    passThreshold,
    components: componentStats,
    students,
    stats,
  };
}

function parseSubjectClass(value) {
  const match = String(value || '').match(/^(.+) Class (.+)$/);
  if (!match) return null;
  return { subjectName: match[1].trim(), className: match[2].trim() };
}

router.get('/marks', authenticateWithBranch, async (req, res) => {
  try {
    const db = req.branchPool || pool;
    const className = req.query.className ? safeClass(req.query.className) : '';
    const subjectName = String(req.query.subjectName || '').trim();
    const termNumber = parseInt(req.query.termNumber, 10);
    const teacher = String(req.query.teacher || '').trim();

    const targets = [];
    if (subjectName && className && Number.isFinite(termNumber)) {
      targets.push({ subjectName, className, termNumber });
    } else if (className && Number.isFinite(termNumber)) {
      // No subject selected: return one summary per subject mapped to this
      // class so the admin/staff can compare mark lists side by side.
      const mappings = await db.query(
        `SELECT DISTINCT subject_name
           FROM subjects_of_school_schema.subject_class_mappings
          WHERE LOWER(TRIM(class_name)) = LOWER(TRIM($1))`,
        [className]
      );
      const seen = new Set();
      for (const row of mappings.rows) {
        const name = String(row.subject_name || '').trim();
        const key = name.toLowerCase();
        if (!name || seen.has(key)) continue;
        seen.add(key);
        targets.push({ subjectName: name, className, termNumber });
      }
    } else if (teacher) {
      const assignments = await db.query(
        'SELECT subject_class FROM subjects_of_school_schema.teachers_subjects WHERE LOWER(TRIM(teacher_name)) = LOWER(TRIM($1))',
        [teacher]
      );
      let termCount = 1;
      try {
        const cfg = await db.query('SELECT term_count FROM subjects_of_school_schema.school_config WHERE id = 1');
        termCount = Number(cfg.rows[0]?.term_count) || 1;
      } catch (_) {}
      for (const row of assignments.rows) {
        const parsed = parseSubjectClass(row.subject_class);
        if (!parsed) continue;
        if (Number.isFinite(termNumber)) {
          targets.push({ ...parsed, termNumber });
        } else {
          for (let term = 1; term <= termCount; term++) targets.push({ ...parsed, termNumber: term });
        }
      }
    } else {
      return res.status(400).json({ error: 'className, subjectName and termNumber are required' });
    }

    // Teacher assigned to each subject + class. Keyed by the exact
    // "Subject Class G1A" text stored in teachers_subjects.
    const normalise = (value) =>
      String(value || '')
        .replace(/\s+/g, ' ')
        .trim()
        .toLowerCase();
    const teacherBySubjectClass = new Map();
    try {
      const assignments = await db.query(
        `SELECT teacher_name, subject_class
           FROM subjects_of_school_schema.teachers_subjects`
      );
      for (const row of assignments.rows) {
        const key = normalise(row.subject_class);
        if (key && row.teacher_name) {
          teacherBySubjectClass.set(key, String(row.teacher_name).trim());
        }
      }
    } catch (_) {}

    const reports = [];
    for (const target of targets) {
      const subjectClassKey = normalise(`${target.subjectName} Class ${target.className}`);
      const teacherName = teacherBySubjectClass.get(subjectClassKey) || null;
      try {
        const report = await markAssignmentReport(db, target.subjectName, target.className, target.termNumber);
        reports.push({ ...report, teacherName });
      } catch (error) {
        reports.push({
          ...target,
          teacherName,
          exists: false,
          error: error.message,
          components: [],
          students: [],
          stats: null,
        });
      }
    }
    res.json({ assignments: reports });
  } catch (error) {
    console.error('Marks report error:', error);
    res.status(500).json({ error: 'Failed to build marks report', details: error.message });
  }
});

/* ----------------------------------------------------------------- homework */

async function ensureHomeworkTables() {
  await pool.query(`
    CREATE TABLE IF NOT EXISTS homework (
      id SERIAL PRIMARY KEY,
      teacher_name TEXT,
      class_name TEXT NOT NULL,
      subject_name TEXT NOT NULL,
      title TEXT NOT NULL,
      max_score NUMERIC(6,2) NOT NULL,
      image_data TEXT,
      homework_date DATE NOT NULL DEFAULT CURRENT_DATE,
      start_date DATE,
      due_date DATE,
      start_mode TEXT DEFAULT 'auto',
      save_to_marklist BOOLEAN DEFAULT false,
      marklist_term INTEGER,
      marklist_component TEXT,
      created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
      updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )
  `);
  await pool.query(`ALTER TABLE homework ADD COLUMN IF NOT EXISTS start_date DATE`);
  await pool.query(`ALTER TABLE homework ADD COLUMN IF NOT EXISTS due_date DATE`);
  await pool.query(`ALTER TABLE homework ADD COLUMN IF NOT EXISTS start_mode TEXT DEFAULT 'auto'`);
  await pool.query(`ALTER TABLE homework ADD COLUMN IF NOT EXISTS save_to_marklist BOOLEAN DEFAULT false`);
  await pool.query(`ALTER TABLE homework ADD COLUMN IF NOT EXISTS marklist_term INTEGER`);
  await pool.query(`ALTER TABLE homework ADD COLUMN IF NOT EXISTS marklist_component TEXT`);
  await pool.query(`UPDATE homework SET start_date = homework_date WHERE start_date IS NULL`);
  await pool.query(`
    CREATE TABLE IF NOT EXISTS homework_scores (
      id SERIAL PRIMARY KEY,
      homework_id INTEGER NOT NULL REFERENCES homework(id) ON DELETE CASCADE,
      school_id TEXT NOT NULL,
      student_name TEXT NOT NULL,
      score NUMERIC(6,2) NOT NULL,
      score_date DATE NOT NULL DEFAULT CURRENT_DATE,
      created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
      updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
      UNIQUE (homework_id, school_id)
    )
  `);
  await pool.query(`
    CREATE TABLE IF NOT EXISTS homework_submissions (
      id SERIAL PRIMARY KEY,
      homework_id INTEGER NOT NULL REFERENCES homework(id) ON DELETE CASCADE,
      school_id TEXT NOT NULL,
      student_name TEXT NOT NULL,
      guardian_username TEXT,
      status TEXT NOT NULL DEFAULT 'submitted',
      submitted_at TIMESTAMPTZ,
      approved_at TIMESTAMPTZ,
      rejected_at TIMESTAMPTZ,
      checked_at TIMESTAMPTZ,
      graded_at TIMESTAMPTZ,
      teacher_note TEXT,
      feedback TEXT,
      score NUMERIC(6,2),
      max_score NUMERIC(6,2),
      is_late BOOLEAN DEFAULT FALSE,
      created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
      updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
      UNIQUE (homework_id, school_id)
    )
  `);
}

function subjectSchemaKey(value) {
  return String(value || '')
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9\u0600-\u06FF\u1200-\u137F]+/g, '_')
    .replace(/^_+|_+$/g, '');
}


router.get('/mark-components', authenticateWithBranch, async (req, res) => {
  try {
    const className = String(req.query.className || '').trim();
    const subjectName = String(req.query.subjectName || '').trim();
    const termNumber = parseInt(req.query.termNumber, 10);
    if (!className || !subjectName || !Number.isFinite(termNumber)) {
      return res.status(400).json({ error: 'className, subjectName and termNumber are required' });
    }
    const db = req.branchPool || pool;
    const schema = await resolveSubjectSchema(db, subjectName);
    const result = await db.query(
      `SELECT mark_components FROM "${schema}".form_config
        WHERE LOWER(class_name) = LOWER($1) AND term_number = $2 LIMIT 1`,
      [className, termNumber]
    );
    const components = Array.isArray(result.rows[0]?.mark_components)
      ? result.rows[0].mark_components
      : [];
    res.json({ success: true, data: components });
  } catch (error) {
    console.error('Mark components error:', error);
    res.status(500).json({ error: 'Failed to load mark components', details: error.message });
  }
});

async function syncHomeworkToMarkList(db, homework, submission, score) {
  try {
    if (!homework.save_to_marklist || !homework.marklist_term || !homework.marklist_component) return;
    const className = String(homework.class_name || '');
    const tableName = `${className.toLowerCase()}_term_${homework.marklist_term}`;
    const schema = await resolveSubjectSchema(db, homework.subject_name);
    const tableCheck = await db.query(
      `SELECT 1 FROM information_schema.tables
        WHERE table_schema=$1 AND table_name=$2 LIMIT 1`,
      [schema, tableName]
    );
    if (!tableCheck.rows.length) return;

    const cols = await db.query(
      `SELECT column_name FROM information_schema.columns
        WHERE table_schema=$1 AND table_name=$2`,
      [schema, tableName]
    );
    const actual = cols.rows.map((r) => r.column_name);
    const key = subjectSchemaKey(homework.marklist_component);
    const column = actual.find((c) => subjectSchemaKey(c) === key) ||
      actual.find((c) => subjectSchemaKey(c).replace(/_/g, '') === key.replace(/_/g, ''));
    if (!column) return;

    let componentMax = Number(homework.max_score) || 0;
    let passThreshold = 50;
    try {
      const cfg = await db.query(
        `SELECT mark_components, pass_threshold FROM "${schema}".form_config
          WHERE LOWER(class_name)=LOWER($1) AND term_number=$2 LIMIT 1`,
        [className, homework.marklist_term]
      );
      const comps = Array.isArray(cfg.rows[0]?.mark_components) ? cfg.rows[0].mark_components : [];
      const comp = comps.find((c) => subjectSchemaKey(c.name || c.component_name) === key);
      if (comp) componentMax = Number(comp.percentage || comp.max || componentMax);
      passThreshold = Number(cfg.rows[0]?.pass_threshold) || 50;
    } catch (_) {}

    const maxScore = Number(homework.max_score) || 0;
    const componentScore = maxScore > 0 && componentMax > 0
      ? Math.min(componentMax, Math.round((Number(score) / maxScore) * componentMax * 100) / 100)
      : Number(score) || 0;

    await db.query(
      `UPDATE "${schema}"."${tableName}"
          SET "${column}" = $1,
              total = LEAST(100, GREATEST(0, COALESCE(total, 0) - COALESCE("${column}", 0) + $1)),
              pass_status = CASE
                WHEN LEAST(100, GREATEST(0, COALESCE(total, 0) - COALESCE("${column}", 0) + $1)) >= $2
                THEN 'Pass' ELSE 'Fail' END,
              updated_at = NOW()
        WHERE LOWER(TRIM(student_name)) = LOWER(TRIM($3))`,
      [componentScore, passThreshold, submission.student_name]
    );
  } catch (error) {
    console.warn('Homework mark-list sync warning:', error.message);
  }
}

function gradeFor(score, max) {
  if (!max) return '';
  const p = (Number(score) / Number(max)) * 100;
  if (p >= 85) return 'Very Good';
  if (p >= 75) return 'Good';
  if (p >= 60) return 'Not Bad';
  if (p > 0) return 'Poor';
  return 'Call parent';
}

async function getHomeworkWithScores(id) {
  const hw = await pool.query('SELECT * FROM homework WHERE id = $1', [id]);
  if (!hw.rows.length) return null;
  const scores = await pool.query(
    'SELECT * FROM homework_scores WHERE homework_id = $1 ORDER BY score_date DESC, id DESC',
    [id]
  );
  const submissions = await pool.query(
    `SELECT * FROM homework_submissions
      WHERE homework_id = $1
      ORDER BY updated_at DESC, id DESC`,
    [id]
  ).catch(() => ({ rows: [] }));
  const h = hw.rows[0];
  const mapped = scores.rows.map(s => ({
    ...s,
    percentage: h.max_score ? (Number(s.score) / Number(h.max_score)) * 100 : 0,
    grade: gradeFor(s.score, h.max_score),
  }));
  return { ...h, percentage: 0, scores: mapped, submissions: submissions.rows };
}

async function getGuardianWards(db, guardianUsername) {
  const tables = await db.query(
    `SELECT table_name FROM information_schema.tables
      WHERE table_schema = 'classes_schema' ORDER BY table_name`
  );
  const meta = [];
  for (const row of tables.rows) {
    const className = String(row.table_name);
    try {
      const cols = await db.query(
        `SELECT column_name FROM information_schema.columns
          WHERE table_schema='classes_schema' AND table_name=$1
            AND column_name IN ('guardian_username','guardian_phone','is_active','school_id','class_id','class')`,
        [className]
      );
      const available = new Set(cols.rows.map((r) => r.column_name));
      if (available.has('guardian_username')) meta.push({ className, available });
    } catch (_) {}
  }

  const phones = new Map();
  for (const { className, available } of meta) {
    if (!available.has('guardian_phone')) continue;
    const active = available.has('is_active') ? 'AND (is_active = TRUE OR is_active IS NULL)' : '';
    const rows = await db.query(
      `SELECT TRIM(guardian_phone::text) AS phone FROM classes_schema."${className}"
        WHERE LOWER(guardian_username)=LOWER($1) AND guardian_phone IS NOT NULL
          AND TRIM(guardian_phone::text) <> '' ${active}`,
      [guardianUsername]
    ).catch(() => ({ rows: [] }));
    for (const r of rows.rows) {
      const p = String(r.phone || '').trim();
      if (p) phones.set(p, (phones.get(p) || 0) + 1);
    }
  }
  let primaryPhone = '';
  for (const [phone, count] of phones) {
    if (!primaryPhone || count > phones.get(primaryPhone)) primaryPhone = phone;
  }

  const wards = [];
  const seen = new Set();
  for (const { className, available } of meta) {
    const active = available.has('is_active') ? 'AND (is_active = TRUE OR is_active IS NULL)' : '';
    const classExpr = available.has('class') ? 'class' : `'${className}' AS class`;
    let where;
    let params;
    if (primaryPhone && available.has('guardian_phone')) {
      where = `WHERE (TRIM(guardian_phone::text) = $1
                 OR (LOWER(guardian_username)=LOWER($2)
                     AND (guardian_phone IS NULL OR TRIM(guardian_phone::text) = '')))
               ${active}`;
      params = [primaryPhone, guardianUsername];
    } else {
      where = `WHERE LOWER(guardian_username)=LOWER($1) ${active}`;
      params = [guardianUsername];
    }
    const rows = await db.query(
      `SELECT student_name, school_id, class_id, ${classExpr},
              guardian_username, guardian_phone
         FROM classes_schema."${className}" ${where}`,
      params
    ).catch(() => ({ rows: [] }));
    for (const r of rows.rows) {
      const key = `${String(r.student_name || '').trim().toLowerCase()}|${r.class || className}`;
      if (seen.has(key)) continue;
      seen.add(key);
      wards.push({
        ...r,
        class: r.class || className,
        guardianUsername: r.guardian_username || guardianUsername,
      });
    }
  }
  return wards;
}

async function notifyHomeworkCreated(db, homework) {
  try {
    const className = String(homework.class_name || '');
    if (!/^[A-Za-z0-9_]+$/.test(className)) return;
    const table = await db.query(
      `SELECT table_name FROM information_schema.tables
        WHERE table_schema = 'classes_schema' AND LOWER(table_name) = LOWER($1)
        LIMIT 1`,
      [className]
    );
    if (!table.rows.length) return;
    const actual = String(table.rows[0].table_name);
    const active = await db.query(
      `SELECT 1 FROM information_schema.columns
        WHERE table_schema='classes_schema' AND table_name=$1 AND column_name='is_active'`,
      [actual]
    );
    const activeFilter = active.rows.length
      ? 'AND (is_active = TRUE OR is_active IS NULL)'
      : '';
    const guardians = await db.query(
      `SELECT DISTINCT TRIM(guardian_username) AS guardian_username
         FROM classes_schema."${actual}"
        WHERE guardian_username IS NOT NULL
          AND TRIM(guardian_username) <> ''
          ${activeFilter}`,
    );
    const { notifyGuardianPush } = require('../services/guardianPush');
    const dueText = homework.due_date ? ymd(new Date(homework.due_date)) : '';
    for (const row of guardians.rows) {
      await notifyGuardianPush(
        row.guardian_username,
        'New homework',
        `${homework.subject_name}: ${homework.title}.${dueText ? ' Due: ' + dueText + '.' : ''}`,
        {
          type: 'homework',
          homeworkId: String(homework.id),
          subject: homework.subject_name,
          className: homework.class_name,
          _i18n: {
            titleKey: 'homework_created_title',
            key: 'homework_created_body',
            params: [homework.subject_name, homework.title, dueText.trim()],
          },
        }
      ).catch(() => {});
    }
  } catch (error) {
    console.warn('notifyHomeworkCreated warning:', error.message);
  }
}

router.get('/homework', authenticateWithBranch, async (req, res) => {
  try {
    await ensureHomeworkTables();
    const teacher = String(req.query.teacher || '').trim();
    const className = String(req.query.className || '').trim();
    const subjectName = String(req.query.subjectName || '').trim();
    const from = req.query.from ? String(req.query.from) : '';
    const to = req.query.to ? String(req.query.to) : '';
    const db = req.branchPool || pool;
    const conditions = [];
    const params = [];
    if (teacher) {
      params.push(teacher);
      conditions.push(`LOWER(h.teacher_name) = LOWER($${params.length})`);
    }
    if (className) {
      params.push(className);
      conditions.push(`LOWER(h.class_name) = LOWER($${params.length})`);
    }
    if (subjectName) {
      params.push(subjectName);
      conditions.push(`LOWER(h.subject_name) = LOWER($${params.length})`);
    }
    if (from) {
      params.push(from);
      conditions.push(`h.homework_date >= $${params.length}::date`);
    }
    if (to) {
      params.push(to);
      conditions.push(`h.homework_date <= $${params.length}::date`);
    }
    const where = conditions.length ? `WHERE ${conditions.join(' AND ')}` : '';
    const rows = await db.query(
      `SELECT h.*,
              COUNT(s.id)::int AS score_count,
              COALESCE(ROUND(AVG(s.score), 2), 0) AS average_score,
              COALESCE(SUM(CASE WHEN s.score = 0 THEN 1 ELSE 0 END), 0)::int AS zero_count,
              COALESCE(SUM(CASE WHEN s.score > 0 AND s.score < (h.max_score * 0.5) THEN 1 ELSE 0 END), 0)::int AS low_count,
              (SELECT COUNT(*)::int FROM homework_submissions hs WHERE hs.homework_id = h.id AND hs.status = 'submitted') AS submitted_count,
              (SELECT COUNT(*)::int FROM homework_submissions hs WHERE hs.homework_id = h.id AND hs.status = 'approved') AS approved_count,
              (SELECT COUNT(*)::int FROM homework_submissions hs WHERE hs.homework_id = h.id AND hs.status = 'rejected') AS rejected_count,
              (SELECT COUNT(*)::int FROM homework_submissions hs WHERE hs.homework_id = h.id AND hs.status = 'checked') AS checked_count,
              (SELECT COUNT(*)::int FROM homework_submissions hs WHERE hs.homework_id = h.id AND hs.status = 'graded') AS graded_count
         FROM homework h
         LEFT JOIN homework_scores s ON s.homework_id = h.id
        ${where}
        GROUP BY h.id
        ORDER BY h.homework_date DESC, h.id DESC`,
      params
    );
    res.json({ data: rows.rows });
  } catch (error) {
    console.error('Homework list error:', error);
    res.status(500).json({ error: 'Failed to load homework', details: error.message });
  }
});

router.post('/homework', authenticateWithBranch, async (req, res) => {
  try {
    await ensureHomeworkTables();
    const {
      teacherName, className, subjectName, title, maxScore, image, date,
      startDate, dueDate, startMode,
      saveToMarkList, markListTerm, markListComponent,
    } = req.body;
    const max = parseFloat(maxScore);
    if (!className || !subjectName || !title || !Number.isFinite(max) || max <= 0 || max > 50) {
      return res.status(400).json({ error: 'Class, subject, title and a max score between 1 and 50 are required' });
    }
    if (image && String(image).length > 4 * 1024 * 1024) {
      return res.status(400).json({ error: 'Image is too large (max about 3 MB)' });
    }
    const db = req.branchPool || pool;
    const hwDate = date ? String(date) : ymd(new Date());
    const start = startDate ? String(startDate) : hwDate;
    const due = dueDate ? String(dueDate) : null;
    if (due && due < start) {
      return res.status(400).json({ error: 'The due date cannot be before the start date' });
    }
    const result = await db.query(
      `INSERT INTO homework
         (teacher_name, class_name, subject_name, title, max_score, image_data,
          homework_date, start_date, due_date, start_mode,
          save_to_marklist, marklist_term, marklist_component)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13) RETURNING *`,
      [
        teacherName || null, className, subjectName, title, max, image || null,
        hwDate, start, due, startMode || (startDate ? 'fixed' : 'auto'),
        saveToMarkList === true || saveToMarkList === 'true',
        Number.isFinite(parseInt(markListTerm, 10)) ? parseInt(markListTerm, 10) : null,
        markListComponent ? String(markListComponent) : null,
      ]
    );
    const created = result.rows[0];
    notifyHomeworkCreated(db, created).catch((err) =>
      console.warn('Homework push warning:', err.message)
    );
    res.status(201).json({ data: created });
  } catch (error) {
    console.error('Homework create error:', error);
    res.status(500).json({ error: 'Failed to save homework', details: error.message });
  }
});

router.get('/homework/class/:className', authenticateWithBranch, async (req, res) => {
  try {
    await ensureHomeworkTables();
    const className = safeClass(req.params.className);
    const db = req.branchPool || pool;
    const rows = await db.query(
      `SELECT h.*, COUNT(s.id)::int AS score_count
         FROM homework h LEFT JOIN homework_scores s ON s.homework_id = h.id
        WHERE h.class_name = $1
        GROUP BY h.id ORDER BY h.homework_date DESC, h.id DESC`,
      [className]
    );
    res.json({ data: rows.rows });
  } catch (error) {
    console.error('Homework class list error:', error);
    res.status(500).json({ error: 'Failed to load homework', details: error.message });
  }
});

router.get('/homework/:id', authenticateWithBranch, async (req, res) => {
  try {
    await ensureHomeworkTables();
    const data = await getHomeworkWithScores(req.params.id);
    if (!data) return res.status(404).json({ error: 'Homework not found' });
    res.json({ data });
  } catch (error) {
    console.error('Homework detail error:', error);
    res.status(500).json({ error: 'Failed to load homework', details: error.message });
  }
});

router.post('/homework/:id/score', authenticateWithBranch, async (req, res) => {
  try {
    await ensureHomeworkTables();
    const hw = await pool.query('SELECT * FROM homework WHERE id = $1', [req.params.id]);
    if (!hw.rows.length) return res.status(404).json({ error: 'Homework not found' });
    const { schoolId, studentName, score, date } = req.body;
    const value = parseFloat(score);
    if (!schoolId || !studentName || !Number.isFinite(value) || value < 0 || value > Number(hw.rows[0].max_score)) {
      return res.status(400).json({ error: `Score must be between 0 and ${hw.rows[0].max_score}` });
    }
    const scoreDate = date ? String(date) : ymd(new Date());
    const db = req.branchPool || pool;
    const result = await db.query(
      `INSERT INTO homework_scores (homework_id, school_id, student_name, score, score_date)
       VALUES ($1, $2, $3, $4, $5)
       ON CONFLICT (homework_id, school_id)
       DO UPDATE SET student_name = EXCLUDED.student_name, score = EXCLUDED.score, score_date = EXCLUDED.score_date, updated_at = NOW()
       RETURNING *`,
      [req.params.id, String(schoolId), studentName, value, scoreDate]
    );
    res.json({ data: result.rows[0], grade: gradeFor(value, hw.rows[0].max_score) });
  } catch (error) {
    console.error('Homework score error:', error);
    res.status(500).json({ error: 'Failed to save score', details: error.message });
  }
});

router.delete('/homework/:id', authenticateWithBranch, async (req, res) => {
  try {
    await ensureHomeworkTables();
    await pool.query('DELETE FROM homework WHERE id = $1', [req.params.id]);
    res.json({ success: true });
  } catch (error) {
    console.error('Homework delete error:', error);
    res.status(500).json({ error: 'Failed to delete homework', details: error.message });
  }
});

/* ------------------------------------------------ guardian homework portal */

async function guardianForStudent(db, className, schoolId) {
  try {
    if (!/^[A-Za-z0-9_]+$/.test(String(className))) return null;
    const table = await db.query(
      `SELECT table_name FROM information_schema.tables
        WHERE table_schema='classes_schema' AND LOWER(table_name)=LOWER($1) LIMIT 1`,
      [className]
    );
    if (!table.rows.length) return null;
    const actual = String(table.rows[0].table_name);
    const row = await db.query(
      `SELECT guardian_username, student_name FROM classes_schema."${actual}"
        WHERE TRIM(school_id::text)=TRIM($1) LIMIT 1`,
      [String(schoolId)]
    );
    return row.rows[0] || null;
  } catch (_) {
    return null;
  }
}

const guardianHomeworkRouter = express.Router();

guardianHomeworkRouter.get('/:guardianUsername', authenticateWithBranch, async (req, res) => {
  try {
    await ensureHomeworkTables();
    const db = req.branchPool || pool;
    let guardianUsername = String(req.params.guardianUsername || '').trim();
    try { guardianUsername = decodeURIComponent(guardianUsername); } catch (_) {}
    const wards = await getGuardianWards(db, guardianUsername);
    const items = [];
    const seen = new Set();
    for (const ward of wards) {
      const className = String(ward.class || '');
      if (!className) continue;
      const rows = await db.query(
        `SELECT h.*,
                s.status, s.submitted_at, s.approved_at, s.rejected_at,
                s.checked_at, s.graded_at, s.teacher_note, s.feedback,
                s.score, s.is_late
           FROM homework h
           LEFT JOIN homework_submissions s
             ON s.homework_id = h.id
            AND TRIM(s.school_id::text) = TRIM($2)
          WHERE LOWER(h.class_name) = LOWER($1)
          ORDER BY h.homework_date DESC, h.id DESC`,
        [className, String(ward.school_id)]
      ).catch(() => ({ rows: [] }));
      for (const h of rows.rows) {
        const key = `${h.id}|${ward.school_id}`;
        if (seen.has(key)) continue;
        seen.add(key);
        items.push({
          ...h,
          ward: ward.student_name,
          schoolId: ward.school_id,
          className: ward.class,
          status: h.status || 'assigned',
        });
      }
    }
    items.sort((a, b) => {
      const ad = String(a.homework_date || '');
      const bd = String(b.homework_date || '');
      return bd.localeCompare(ad) || Number(b.id) - Number(a.id);
    });
    res.json({ success: true, data: { wards, homework: items } });
  } catch (error) {
    console.error('Guardian homework list error:', error);
    res.status(500).json({ error: 'Failed to load homework', details: error.message });
  }
});

guardianHomeworkRouter.post('/:guardianUsername/:homeworkId/submit', authenticateWithBranch, async (req, res) => {
  try {
    await ensureHomeworkTables();
    const db = req.branchPool || pool;
    let guardianUsername = String(req.params.guardianUsername || '').trim();
    try { guardianUsername = decodeURIComponent(guardianUsername); } catch (_) {}
    const homeworkId = parseInt(req.params.homeworkId, 10);
    const schoolId = String(req.body?.schoolId || '').trim();
    if (!Number.isFinite(homeworkId) || !schoolId) {
      return res.status(400).json({ error: 'homeworkId and schoolId are required' });
    }
    const hw = await db.query('SELECT * FROM homework WHERE id=$1', [homeworkId]);
    if (!hw.rows.length) return res.status(404).json({ error: 'Homework not found' });
    const homework = hw.rows[0];
    const wards = await getGuardianWards(db, guardianUsername);
    const ward = wards.find((w) => String(w.school_id).trim() === schoolId);
    if (!ward || String(ward.class || '').toLowerCase() !== String(homework.class_name || '').toLowerCase()) {
      return res.status(403).json({ error: 'This homework does not belong to this student' });
    }
    const today = ymd(new Date());
    const due = homework.due_date ? ymd(new Date(homework.due_date)) : null;
    const isLate = !!(due && today > due);
    const result = await db.query(
      `INSERT INTO homework_submissions
         (homework_id, school_id, student_name, guardian_username, status,
          submitted_at, is_late, approved_at, rejected_at, checked_at,
          graded_at, teacher_note, feedback, score)
       VALUES ($1,$2,$3,$4,'submitted',NOW(),$5,NULL,NULL,NULL,NULL,NULL,NULL,NULL)
       ON CONFLICT (homework_id, school_id) DO UPDATE SET
         student_name = EXCLUDED.student_name,
         guardian_username = EXCLUDED.guardian_username,
         status = 'submitted',
         submitted_at = NOW(),
         is_late = EXCLUDED.is_late,
         approved_at = NULL,
         rejected_at = NULL,
         checked_at = NULL,
         graded_at = NULL,
         teacher_note = NULL,
         feedback = NULL,
         score = NULL,
         updated_at = NOW()
       RETURNING *`,
      [homeworkId, schoolId, ward.student_name, guardianUsername, isLate]
    );
    notifyClassTeacher(
      db,
      homework.class_name,
      'Homework submitted',
      `${ward.student_name} submitted ${homework.subject_name}: ${homework.title}`,
      {
        type: 'homework_submitted',
        screen: 'homework',
        homeworkId: String(homeworkId),
        studentName: ward.student_name,
      }
    ).catch(() => {});
    res.json({ success: true, data: result.rows[0], isLate });
  } catch (error) {
    console.error('Homework submit error:', error);
    res.status(500).json({ error: 'Failed to submit homework', details: error.message });
  }
});

async function updateSubmission(req, res, status, extra = {}) {
  try {
    await ensureHomeworkTables();
    const db = req.branchPool || pool;
    const homeworkId = parseInt(req.params.homeworkId || req.params.id, 10);
    const schoolId = String(req.params.schoolId || '').trim();
    if (!Number.isFinite(homeworkId) || !schoolId) {
      return res.status(400).json({ error: 'homeworkId and schoolId are required' });
    }
    const hw = await db.query('SELECT * FROM homework WHERE id=$1', [homeworkId]);
    if (!hw.rows.length) return res.status(404).json({ error: 'Homework not found' });
    const homework = hw.rows[0];
    const note = String(req.body?.note || req.body?.teacherNote || '').trim();
    const feedback = String(req.body?.feedback || '').trim();
    const score = req.body?.score !== undefined && req.body?.score !== null && req.body?.score !== ''
      ? parseFloat(req.body.score) : null;
    if (status === 'rejected' && !note) {
      return res.status(400).json({ error: 'A note is required when rejecting homework' });
    }
    if (status === 'graded') {
      if (!Number.isFinite(score) || score < 0 || score > Number(homework.max_score)) {
        return res.status(400).json({ error: `Score must be between 0 and ${homework.max_score}` });
      }
    }
    const guardian = await guardianForStudent(db, homework.class_name, schoolId);
    const guardianUsername = guardian?.guardian_username || null;
    const sets = [`status=$1`, `updated_at=NOW()`];
    const values = [status];
    const add = (sql, value) => { values.push(value); sets.push(`${sql}=$${values.length}`); };
    if (status === 'approved') sets.push('approved_at=NOW()');
    if (status === 'rejected') sets.push('rejected_at=NOW()');
    if (status === 'checked') sets.push('checked_at=NOW()');
    if (status === 'graded') {
      sets.push('graded_at=NOW()');
      add('score', score);
      add('max_score', Number(homework.max_score));
      add('feedback', feedback || null);
    }
    if (note) add('teacher_note', note);
    values.push(homeworkId, schoolId);
    const result = await db.query(
      `UPDATE homework_submissions
          SET ${sets.join(', ')}
        WHERE homework_id=$${values.length - 1} AND TRIM(school_id::text)=TRIM($${values.length})
        RETURNING *`,
      values
    );
    if (!result.rows.length) return res.status(404).json({ error: 'Submission not found' });
    if (status === 'graded') {
      await db.query(
        `INSERT INTO homework_scores (homework_id, school_id, student_name, score, score_date)
         VALUES ($1,$2,$3,$4,CURRENT_DATE)
         ON CONFLICT (homework_id, school_id) DO UPDATE SET
           student_name=EXCLUDED.student_name,
           score=EXCLUDED.score,
           score_date=CURRENT_DATE,
           updated_at=NOW()`,
        [homeworkId, schoolId, result.rows[0].student_name, score]
      ).catch(() => {});
      await syncHomeworkToMarkList(db, homework, result.rows[0], score);
    }
    const parentTitle = status === 'rejected'
      ? 'Homework needs attention'
      : status === 'graded'
        ? 'Homework graded'
        : status === 'checked'
          ? 'Homework checked'
          : 'Homework approved';
    const parentBody = status === 'rejected'
      ? `${result.rows[0].student_name}: ${homework.subject_name} homework was rejected. ${note}`
      : status === 'graded'
        ? `${result.rows[0].student_name} got ${score}/${Number(homework.max_score)} in ${homework.subject_name}: ${homework.title}. ${feedback}`
        : `${result.rows[0].student_name}: ${homework.subject_name} homework is ${status}.`;
    if (guardianUsername) {
      const { notifyGuardianPush } = require('../services/guardianPush');
      const studentName = result.rows[0].student_name || '';
      const maxScore = Number(homework.max_score);
      const i18n = status === 'rejected'
        ? {
            titleKey: 'homework_rejected_title',
            key: 'homework_rejected_body',
            params: [studentName, homework.subject_name, note],
          }
        : status === 'graded'
          ? {
              titleKey: 'homework_graded_title',
              key: 'homework_graded_body',
              params: [studentName, homework.subject_name, score, maxScore, feedback],
            }
          : status === 'checked'
            ? {
                titleKey: 'homework_checked_title',
                key: 'homework_checked_body',
                params: [studentName, homework.subject_name],
              }
            : {
                titleKey: 'homework_approved_title',
                key: 'homework_approved_body',
                params: [studentName, homework.subject_name],
              };
      notifyGuardianPush(guardianUsername, parentTitle, parentBody, {
        type: 'homework',
        homeworkId: String(homeworkId),
        subject: homework.subject_name,
        className: homework.class_name,
        status,
        _i18n: i18n,
      }).catch(() => {});
    }
    res.json({ success: true, data: result.rows[0] });
  } catch (error) {
    console.error(`Homework ${status} error:`, error);
    res.status(500).json({ error: `Failed to ${status} homework`, details: error.message });
  }
}

router.post('/homework/:homeworkId/submissions/:schoolId/complete', authenticateWithBranch, async (req, res) => {
  try {
    await ensureHomeworkTables();
    const db = req.branchPool || pool;
    const homeworkId = parseInt(req.params.homeworkId, 10);
    const schoolId = String(req.params.schoolId || '').trim();
    if (!Number.isFinite(homeworkId) || !schoolId) {
      return res.status(400).json({ error: 'homeworkId and schoolId are required' });
    }
    const hw = await db.query('SELECT * FROM homework WHERE id=$1', [homeworkId]);
    if (!hw.rows.length) return res.status(404).json({ error: 'Homework not found' });
    const homework = hw.rows[0];
    const student = await guardianForStudent(db, homework.class_name, schoolId);
    if (!student) return res.status(404).json({ error: 'Student not found in this class' });
    const result = await db.query(
      `INSERT INTO homework_submissions
         (homework_id, school_id, student_name, guardian_username, status,
          submitted_at, approved_at, is_late)
       VALUES ($1,$2,$3,$4,'approved',NOW(),NOW(),FALSE)
       ON CONFLICT (homework_id, school_id) DO UPDATE SET
         status = 'approved',
         submitted_at = COALESCE(homework_submissions.submitted_at, NOW()),
         approved_at = NOW(),
         rejected_at = NULL,
         updated_at = NOW()
       RETURNING *`,
      [homeworkId, schoolId, student.student_name, student.guardian_username || null]
    );
    notifyClassTeacher(
      db,
      homework.class_name,
      'Homework marked complete',
      `${student.student_name} was marked complete for ${homework.subject_name}: ${homework.title}`,
      {
        type: 'homework_completed',
        screen: 'homework',
        homeworkId: String(homeworkId),
        studentName: student.student_name,
      }
    ).catch(() => {});
    res.json({ success: true, data: result.rows[0] });
  } catch (error) {
    console.error('Homework complete-by-teacher error:', error);
    res.status(500).json({ error: 'Failed to mark homework complete', details: error.message });
  }
});

router.post('/homework/:homeworkId/submissions/:schoolId/approve', authenticateWithBranch, (req, res) => updateSubmission(req, res, 'approved'));
router.post('/homework/:homeworkId/submissions/:schoolId/reject', authenticateWithBranch, (req, res) => updateSubmission(req, res, 'rejected'));
router.post('/homework/:homeworkId/submissions/:schoolId/check', authenticateWithBranch, (req, res) => updateSubmission(req, res, 'checked'));
router.post('/homework/:homeworkId/submissions/:schoolId/grade', authenticateWithBranch, (req, res) => updateSubmission(req, res, 'graded'));

module.exports = router;
module.exports.guardianHomeworkRouter = guardianHomeworkRouter;
