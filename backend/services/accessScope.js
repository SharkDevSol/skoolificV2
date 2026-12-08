// Per-staff app access scope.
// Empty classes array = all classes. Empty staff array = all staff.
const defaultPool = require('../config/db');

async function getAccessScope(req) {
  const sid = req?.user?.global_staff_id || req?.user?.globalStaffId || req?.user?.id;
  if (!sid) return null;
  const db = req?.branchPool || defaultPool;
  try {
    const r = await db.query(
      'SELECT * FROM staff_app_access WHERE global_staff_id = $1 AND COALESCE(is_active, TRUE) = TRUE',
      [sid]
    );
    if (!r.rows.length) return null; // normal admin / full access
    const row = r.rows[0];
    const list = (value) => {
      if (Array.isArray(value)) return value.map((v) => String(v));
      if (typeof value === 'string') {
        try {
          const parsed = JSON.parse(value);
          return Array.isArray(parsed) ? parsed.map((v) => String(v)) : [];
        } catch (_) {}
      }
      return [];
    };
    return {
      permissions: list(row.permissions),
      classes: list(row.class_scope),
      staff: list(row.staff_scope),
    };
  } catch (_) {
    return null;
  }
}

function filterClasses(scope, classes) {
  if (!scope || !Array.isArray(scope.classes) || scope.classes.length === 0) {
    return classes;
  }
  const allowed = new Set(scope.classes.map((c) => String(c).trim().toLowerCase()));
  return classes.filter((c) => allowed.has(String(c).trim().toLowerCase()));
}

function filterStaff(scope, rows, idKey = 'global_staff_id') {
  if (!scope || !Array.isArray(scope.staff) || scope.staff.length === 0) {
    return rows;
  }
  const allowed = new Set(scope.staff.map((s) => String(s).trim()));
  return rows.filter((row) => allowed.has(String(row?.[idKey] ?? '').trim()));
}

module.exports = { getAccessScope, filterClasses, filterStaff };
