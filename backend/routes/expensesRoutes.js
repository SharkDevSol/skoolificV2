/**
 * Super Admin Expenses module.
 *
 * Stores income / expense entries, custom categories and credits in the
 * master database (the same database that holds super_admins), separated by
 * branch_code. Mounted at /api/expenses and restricted to super admins.
 */

const express = require('express');
const path = require('path');
const { Pool } = require('pg');
const router = express.Router();
require('dotenv').config({ path: path.join(__dirname, '../.env') });

const { authenticateToken, authorizeRoles } = require('../middleware/auth');

const DB_NAME = process.env.DB_NAME || 'iqrab1';
const DB_USER = process.env.DB_USER || 'iqra';
const DB_PASSWORD = String(process.env.DB_PASSWORD || '');
const DB_HOST = process.env.DB_HOST || 'localhost';
const DB_PORT = parseInt(process.env.DB_PORT || '5432');

let masterPool = null;
function getPool() {
  if (!masterPool) {
    masterPool = new Pool({
      host: DB_HOST,
      port: DB_PORT,
      database: DB_NAME,
      user: DB_USER,
      password: DB_PASSWORD,
      max: 5,
    });
  }
  return masterPool;
}

const DEFAULT_CATEGORIES = {
  income: [
    'School Fees',
    'Registration',
    'Donation',
    'Uniform Sales',
    'Book Sales',
    'Transport',
    'Rent Income',
    'Other Income',
  ],
  expense: [
    'Salary',
    'Rent',
    'Utilities',
    'Maintenance',
    'Supplies',
    'Transport',
    'Food',
    'Marketing',
    'Other Expense',
  ],
};

let tablesReady = false;
async function ensureTables() {
  if (tablesReady) return;
  const pool = getPool();
  await pool.query(`
    CREATE TABLE IF NOT EXISTS sa_expense_entries (
      id SERIAL PRIMARY KEY,
      branch_code VARCHAR(40) NOT NULL,
      entry_type VARCHAR(20) NOT NULL,
      category VARCHAR(120) NOT NULL,
      amount NUMERIC(14,2) NOT NULL,
      note TEXT,
      entry_date DATE NOT NULL DEFAULT CURRENT_DATE,
      created_by VARCHAR(120),
      created_at TIMESTAMPTZ DEFAULT NOW(),
      updated_at TIMESTAMPTZ DEFAULT NOW()
    )
  `);
  await pool.query(`
    CREATE INDEX IF NOT EXISTS sa_expense_entries_branch_date_idx
      ON sa_expense_entries (branch_code, entry_date)
  `);
  await pool.query(`
    ALTER TABLE sa_expense_entries
      ADD COLUMN IF NOT EXISTS paid_amount NUMERIC(14,2) NOT NULL DEFAULT 0
  `);
  await pool.query(`
    CREATE TABLE IF NOT EXISTS sa_expense_entry_payments (
      id SERIAL PRIMARY KEY,
      entry_id INTEGER NOT NULL REFERENCES sa_expense_entries(id) ON DELETE CASCADE,
      amount NUMERIC(14,2) NOT NULL,
      entry_date DATE NOT NULL DEFAULT CURRENT_DATE,
      note TEXT,
      created_by VARCHAR(120),
      created_at TIMESTAMPTZ DEFAULT NOW()
    )
  `);
  await pool.query(`
    CREATE INDEX IF NOT EXISTS sa_expense_entry_payments_entry_idx
      ON sa_expense_entry_payments (entry_id)
  `);
  await pool.query(`
    CREATE TABLE IF NOT EXISTS sa_expense_meta (
      key TEXT PRIMARY KEY,
      done_at TIMESTAMPTZ DEFAULT NOW()
    )
  `);
  // One-time migration: entries created before paid/unpaid support were
  // always fully counted in the balance, so mark them fully paid.
  const marker = await pool.query(
    `INSERT INTO sa_expense_meta (key) VALUES ('legacy_paid_v1')
     ON CONFLICT (key) DO NOTHING RETURNING key`
  );
  if (marker.rowCount > 0) {
    await pool.query(
      `UPDATE sa_expense_entries
          SET paid_amount = amount
        WHERE paid_amount = 0`
    );
  }
  await pool.query(`
    CREATE TABLE IF NOT EXISTS sa_expense_categories (
      id SERIAL PRIMARY KEY,
      branch_code VARCHAR(40) NOT NULL DEFAULT 'ALL',
      kind VARCHAR(20) NOT NULL,
      name VARCHAR(120) NOT NULL,
      created_at TIMESTAMPTZ DEFAULT NOW()
    )
  `);
  await pool.query(`
    CREATE UNIQUE INDEX IF NOT EXISTS sa_expense_categories_unique_idx
      ON sa_expense_categories (branch_code, kind, LOWER(name))
  `);
  await pool.query(`
    CREATE TABLE IF NOT EXISTS sa_credits (
      id SERIAL PRIMARY KEY,
      branch_code VARCHAR(40) NOT NULL,
      direction VARCHAR(10) NOT NULL,
      counterparty VARCHAR(180) NOT NULL,
      reason TEXT,
      amount NUMERIC(14,2) NOT NULL,
      entry_date DATE NOT NULL DEFAULT CURRENT_DATE,
      created_by VARCHAR(120),
      created_at TIMESTAMPTZ DEFAULT NOW(),
      updated_at TIMESTAMPTZ DEFAULT NOW()
    )
  `);
  await pool.query(`
    CREATE INDEX IF NOT EXISTS sa_credits_branch_date_idx
      ON sa_credits (branch_code, entry_date)
  `);
  await pool.query(`
    CREATE TABLE IF NOT EXISTS sa_credit_payments (
      id SERIAL PRIMARY KEY,
      credit_id INTEGER NOT NULL REFERENCES sa_credits(id) ON DELETE CASCADE,
      amount NUMERIC(14,2) NOT NULL,
      entry_date DATE NOT NULL DEFAULT CURRENT_DATE,
      note TEXT,
      created_by VARCHAR(120),
      created_at TIMESTAMPTZ DEFAULT NOW()
    )
  `);
  await pool.query(`
    CREATE INDEX IF NOT EXISTS sa_credit_payments_credit_idx
      ON sa_credit_payments (credit_id)
  `);
  tablesReady = true;
}

function cleanBranch(v) {
  const raw = String(v || '').trim().toUpperCase();
  if (!raw) return 'ALL';
  return raw;
}

function cleanKind(v) {
  const raw = String(v || '').trim().toLowerCase();
  return raw === 'expense' || raw === 'expenses' ? 'expense' : 'income';
}

function cleanDate(v) {
  const raw = String(v || '').trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(raw)) return null;
  const d = new Date(`${raw}T00:00:00Z`);
  if (Number.isNaN(d.getTime())) return null;
  return raw;
}

function posAmount(v) {
  const n = Number(v);
  if (!Number.isFinite(n) || n <= 0) return null;
  return Math.round(n * 100) / 100;
}

function nonNegAmount(v) {
  if (v === null || v === undefined || v === '') return null;
  const n = Number(v);
  if (!Number.isFinite(n) || n < 0) return null;
  return Math.round(n * 100) / 100;
}

/**
 * Work out total / paid / unpaid from the three optional amount fields.
 * Supported inputs:
 *   total only              -> fully paid
 *   paid only               -> total = paid, unpaid = 0
 *   unpaid only             -> total = unpaid, paid = 0
 *   total + paid            -> unpaid = total - paid
 *   total + unpaid          -> paid = total - unpaid
 *   paid + unpaid           -> total = paid + unpaid
 */
function deriveAmounts(body) {
  let total = nonNegAmount(body.totalAmount ?? body.amount ?? body.total);
  let paid = nonNegAmount(body.paidAmount ?? body.paidNow ?? body.paid);
  let unpaid = nonNegAmount(body.unpaidAmount ?? body.unpaid);
  if (total === 0) total = null;

  if (paid != null && unpaid != null) {
    total = Math.round((paid + unpaid) * 100) / 100;
  } else if (total != null && paid != null) {
    unpaid = Math.max(0, Math.round((total - paid) * 100) / 100);
  } else if (total != null && unpaid != null) {
    paid = Math.max(0, Math.round((total - unpaid) * 100) / 100);
  } else if (total != null) {
    paid = total;
    unpaid = 0;
  } else if (paid != null) {
    total = paid;
    unpaid = 0;
  } else if (unpaid != null) {
    total = unpaid;
    paid = 0;
  }

  if (total == null || total <= 0) {
    return { error: 'Enter a total, a paid amount or an unpaid amount' };
  }
  paid = Math.min(total, Math.max(0, paid || 0));
  unpaid = Math.max(0, Math.round((total - paid) * 100) / 100);
  return { total, paid, unpaid };
}

function cleanText(v, max = 500) {
  return String(v == null ? '' : v).trim().slice(0, max);
}

function branchSql(alias) {
  return `($1 = 'ALL' OR ${alias}.branch_code = $1)`;
}

// ============================================
// CATEGORIES
// ============================================
router.get('/categories', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const branchCode = cleanBranch(req.query.branchCode);
    const kind = req.query.kind ? cleanKind(req.query.kind) : null;
    const params = [branchCode];
    let where = `(branch_code = $1 OR branch_code = 'ALL')`;
    if (kind) {
      params.push(kind);
      where += ` AND kind = $2`;
    }
    const result = await pool.query(
      `SELECT id, branch_code, kind, name FROM sa_expense_categories
        WHERE ${where} ORDER BY kind, name`,
      params
    );
    const custom = result.rows;
    const byKind = {};
    for (const k of ['income', 'expense']) {
      if (kind && kind !== k) continue;
      const names = new Set(DEFAULT_CATEGORIES[k]);
      custom.filter((c) => c.kind === k).forEach((c) => names.add(c.name));
      byKind[k] = Array.from(names).sort((a, b) => a.localeCompare(b));
    }
    res.json({ success: true, data: { categories: byKind, custom } });
  } catch (error) {
    console.error('Expense categories error:', error);
    res.status(500).json({ error: 'Failed to load categories', message: error.message });
  }
});

router.post('/categories', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const branchCode = cleanBranch(req.body.branchCode);
    const kind = cleanKind(req.body.kind);
    const name = cleanText(req.body.name, 120);
    if (!name) return res.status(400).json({ error: 'Category name is required' });
    const existing = await pool.query(
      `SELECT id, branch_code, kind, name FROM sa_expense_categories
        WHERE kind = $1 AND LOWER(name) = LOWER($2)
          AND (branch_code = $3 OR branch_code = 'ALL') LIMIT 1`,
      [kind, name, branchCode]
    );
    if (existing.rows.length) {
      return res.json({ success: true, data: existing.rows[0], existed: true });
    }
    const result = await pool.query(
      `INSERT INTO sa_expense_categories (branch_code, kind, name)
       VALUES ($1,$2,$3) RETURNING id, branch_code, kind, name`,
      [branchCode, kind, name]
    );
    res.json({ success: true, data: result.rows[0] });
  } catch (error) {
    if (error.code === '23505') {
      return res.status(409).json({ error: 'Category already exists' });
    }
    console.error('Save expense category error:', error);
    res.status(500).json({ error: 'Failed to save category', message: error.message });
  }
});

// ============================================
// INCOME / EXPENSE ENTRIES
// ============================================
router.get('/entries', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const branchCode = cleanBranch(req.query.branchCode);
    const kind = req.query.kind ? cleanKind(req.query.kind) : 'ALL';
    const from = cleanDate(req.query.from);
    const to = cleanDate(req.query.to);
    const category = cleanText(req.query.category, 120);
    const search = cleanText(req.query.q, 120);
    const limit = Math.min(500, Math.max(1, parseInt(req.query.limit, 10) || 100));
    const offset = Math.max(0, parseInt(req.query.offset, 10) || 0);

    const params = [branchCode, kind, from, to, category, search];
    const where = [
      branchSql('e'),
      `($2 = 'ALL' OR e.entry_type = $2)`,
      `($3::date IS NULL OR e.entry_date >= $3::date)`,
      `($4::date IS NULL OR e.entry_date <= $4::date)`,
      `($5 = '' OR LOWER(e.category) = LOWER($5))`,
      `($6 = '' OR LOWER(COALESCE(e.note,'')) LIKE '%' || LOWER($6) || '%' OR LOWER(e.category) LIKE '%' || LOWER($6) || '%')`,
    ].join(' AND ');

    const count = await pool.query(
      `SELECT COUNT(*)::int AS total FROM sa_expense_entries e WHERE ${where}`,
      params
    );
    const result = await pool.query(
      `SELECT e.id, e.branch_code, e.entry_type, e.category,
              e.amount::float8 AS amount, e.note,
              e.paid_amount::float8 AS paid,
              (e.amount - e.paid_amount)::float8 AS unpaid,
              CASE WHEN e.paid_amount <= 0 THEN 'unpaid'
                   WHEN e.paid_amount >= e.amount THEN 'paid'
                   ELSE 'partial' END AS status,
              to_char(e.entry_date, 'YYYY-MM-DD') AS entry_date,
              (SELECT COUNT(*)::int FROM sa_expense_entry_payments p WHERE p.entry_id = e.id) AS payment_count,
              e.created_by, e.created_at
         FROM sa_expense_entries e
        WHERE ${where}
        ORDER BY e.entry_date DESC, e.id DESC
        LIMIT $7 OFFSET $8`,
      [...params, limit, offset]
    );
    res.json({
      success: true,
      data: {
        entries: result.rows,
        total: count.rows[0]?.total || 0,
        limit,
        offset,
      },
    });
  } catch (error) {
    console.error('List expense entries error:', error);
    res.status(500).json({ error: 'Failed to load entries', message: error.message });
  }
});

router.post('/entries', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const branchCode = cleanBranch(req.body.branchCode);
    const kind = cleanKind(req.body.kind);
    const category = cleanText(req.body.category, 120);
    const note = cleanText(req.body.note, 2000);
    const entryDate = cleanDate(req.body.date) || new Date().toISOString().slice(0, 10);
    if (!category) return res.status(400).json({ error: 'Category is required' });
    const amounts = deriveAmounts(req.body);
    if (amounts.error) return res.status(400).json({ error: amounts.error });

    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      const result = await client.query(
        `INSERT INTO sa_expense_entries
           (branch_code, entry_type, category, amount, paid_amount, note, entry_date, created_by)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8)
         RETURNING id, branch_code, entry_type, category, amount::float8 AS amount,
                   paid_amount::float8 AS paid,
                   (amount - paid_amount)::float8 AS unpaid,
                   note, to_char(entry_date, 'YYYY-MM-DD') AS entry_date, created_at`,
        [
          branchCode, kind, category, amounts.total, amounts.paid, note || null,
          entryDate, req.user?.username || null,
        ]
      );
      const entry = result.rows[0];
      if (amounts.paid > 0) {
        await client.query(
          `INSERT INTO sa_expense_entry_payments
             (entry_id, amount, entry_date, note, created_by)
           VALUES ($1,$2,$3,$4,$5)`,
          [entry.id, amounts.paid, entryDate, 'Initial payment', req.user?.username || null]
        );
      }
      await client.query('COMMIT');
      res.json({ success: true, data: entry });
    } catch (e) {
      await client.query('ROLLBACK');
      throw e;
    } finally {
      client.release();
    }
  } catch (error) {
    console.error('Create expense entry error:', error);
    res.status(500).json({ error: 'Failed to save entry', message: error.message });
  }
});

// Add a payment / receipt for an existing income or expense entry.
router.post('/entries/:id/payments', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const id = parseInt(req.params.id, 10);
    if (!Number.isFinite(id)) return res.status(400).json({ error: 'Invalid entry id' });
    const amount = posAmount(req.body.amount);
    const entryDate = cleanDate(req.body.date) || new Date().toISOString().slice(0, 10);
    const note = cleanText(req.body.note, 1000);
    if (amount == null) return res.status(400).json({ error: 'Amount must be greater than zero' });

    const entry = await pool.query(
      'SELECT * FROM sa_expense_entries WHERE id = $1',
      [id]
    );
    if (!entry.rows.length) return res.status(404).json({ error: 'Entry not found' });
    const row = entry.rows[0];
    const remaining = Math.round(
      ((Number(row.amount) || 0) - (Number(row.paid_amount) || 0)) * 100
    ) / 100;
    if (remaining <= 0) return res.status(400).json({ error: 'This entry is already fully paid' });
    if (amount > remaining + 0.001) {
      return res.status(400).json({
        error: `Payment exceeds the remaining amount (${remaining.toFixed(2)})`,
      });
    }

    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      const payment = await client.query(
        `INSERT INTO sa_expense_entry_payments
           (entry_id, amount, entry_date, note, created_by)
         VALUES ($1,$2,$3,$4,$5)
         RETURNING id, entry_id, amount::float8 AS amount, note,
                   to_char(entry_date, 'YYYY-MM-DD') AS entry_date`,
        [id, amount, entryDate, note || null, req.user?.username || null]
      );
      const updated = await client.query(
        `UPDATE sa_expense_entries
            SET paid_amount = paid_amount + $1, updated_at = NOW()
          WHERE id = $2
          RETURNING id, entry_type, category, amount::float8 AS amount,
                    paid_amount::float8 AS paid,
                    (amount - paid_amount)::float8 AS unpaid`,
        [amount, id]
      );
      await client.query('COMMIT');
      res.json({ success: true, data: payment.rows[0], entry: updated.rows[0] });
    } catch (e) {
      await client.query('ROLLBACK');
      throw e;
    } finally {
      client.release();
    }
  } catch (error) {
    console.error('Entry payment error:', error);
    res.status(500).json({ error: 'Failed to save payment', message: error.message });
  }
});

// One entry with its payment / receipt history.
router.get('/entries/:id', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const id = parseInt(req.params.id, 10);
    if (!Number.isFinite(id)) return res.status(400).json({ error: 'Invalid entry id' });
    const entry = await pool.query(
      `SELECT id, branch_code, entry_type, category, amount::float8 AS amount,
              paid_amount::float8 AS paid,
              (amount - paid_amount)::float8 AS unpaid,
              CASE WHEN paid_amount <= 0 THEN 'unpaid'
                   WHEN paid_amount >= amount THEN 'paid'
                   ELSE 'partial' END AS status,
              note, to_char(entry_date, 'YYYY-MM-DD') AS entry_date
         FROM sa_expense_entries WHERE id = $1`,
      [id]
    );
    if (!entry.rows.length) return res.status(404).json({ error: 'Entry not found' });
    const payments = await pool.query(
      `SELECT id, amount::float8 AS amount, note,
              to_char(entry_date, 'YYYY-MM-DD') AS entry_date
         FROM sa_expense_entry_payments
        WHERE entry_id = $1
        ORDER BY entry_date, id`,
      [id]
    );
    res.json({ success: true, data: { entry: entry.rows[0], payments: payments.rows } });
  } catch (error) {
    console.error('Entry detail error:', error);
    res.status(500).json({ error: 'Failed to load entry', message: error.message });
  }
});

router.put('/entries/:id', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const id = parseInt(req.params.id, 10);
    if (!Number.isFinite(id)) return res.status(400).json({ error: 'Invalid entry id' });
    const updates = [];
    const params = [];
    if (req.body.category != null) {
      const category = cleanText(req.body.category, 120);
      if (!category) return res.status(400).json({ error: 'Category is required' });
      params.push(category);
      updates.push(`category = $${params.length}`);
    }
    if (req.body.amount != null) {
      const amount = posAmount(req.body.amount);
      if (amount == null) return res.status(400).json({ error: 'Amount must be greater than zero' });
      params.push(amount);
      updates.push(`amount = $${params.length}`);
    }
    if (req.body.note != null) {
      params.push(cleanText(req.body.note, 2000) || null);
      updates.push(`note = $${params.length}`);
    }
    if (req.body.date != null) {
      const d = cleanDate(req.body.date);
      if (!d) return res.status(400).json({ error: 'Invalid date' });
      params.push(d);
      updates.push(`entry_date = $${params.length}`);
    }
    if (!updates.length) return res.status(400).json({ error: 'Nothing to update' });
    params.push(id);
    const result = await pool.query(
      `UPDATE sa_expense_entries SET ${updates.join(', ')}, updated_at = NOW()
        WHERE id = $${params.length}
        RETURNING id, branch_code, entry_type, category, amount::float8 AS amount,
                  note, to_char(entry_date, 'YYYY-MM-DD') AS entry_date`,
      params
    );
    if (!result.rows.length) return res.status(404).json({ error: 'Entry not found' });
    if (req.body.amount != null) {
      await pool.query(
        'UPDATE sa_expense_entries SET paid_amount = LEAST(paid_amount, amount) WHERE id = $1',
        [id]
      );
    }
    res.json({ success: true, data: result.rows[0] });
  } catch (error) {
    console.error('Update expense entry error:', error);
    res.status(500).json({ error: 'Failed to update entry', message: error.message });
  }
});

router.delete('/entries/:id', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const id = parseInt(req.params.id, 10);
    if (!Number.isFinite(id)) return res.status(400).json({ error: 'Invalid entry id' });
    const result = await pool.query('DELETE FROM sa_expense_entries WHERE id = $1 RETURNING id', [id]);
    if (!result.rows.length) return res.status(404).json({ error: 'Entry not found' });
    res.json({ success: true });
  } catch (error) {
    console.error('Delete expense entry error:', error);
    res.status(500).json({ error: 'Failed to delete entry', message: error.message });
  }
});

// ============================================
// CREDITS
// ============================================
async function creditRows(pool, branchCode, direction, status) {
  const params = [branchCode, direction || 'ALL'];
  let where = `${branchSql('c')} AND ($2 = 'ALL' OR c.direction = $2)`;
  const result = await pool.query(
    `SELECT c.id, c.branch_code, c.direction, c.counterparty, c.reason,
            c.amount::float8 AS amount,
            to_char(c.entry_date, 'YYYY-MM-DD') AS entry_date,
            c.created_at,
            COALESCE(SUM(p.amount), 0)::float8 AS paid
       FROM sa_credits c
       LEFT JOIN sa_credit_payments p ON p.credit_id = c.id
      WHERE ${where}
      GROUP BY c.id
      ORDER BY c.entry_date DESC, c.id DESC`,
    params
  );
  return result.rows.map((r) => {
    const amount = Number(r.amount) || 0;
    const paid = Number(r.paid) || 0;
    const remaining = Math.round((amount - paid) * 100) / 100;
    return {
      ...r,
      paid,
      remaining: remaining < 0 ? 0 : remaining,
      status: paid <= 0 ? 'unpaid' : remaining <= 0 ? 'paid' : 'partial',
    };
  }).filter((r) => !status || status === 'all' || r.status === status);
}

router.get('/credits', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const branchCode = cleanBranch(req.query.branchCode);
    const direction = String(req.query.direction || '').toLowerCase();
    const status = String(req.query.status || '').toLowerCase();
    const rows = await creditRows(pool, branchCode, direction, status);
    const totals = rows.reduce((acc, r) => {
      if (r.direction === 'taken') {
        acc.taken += Number(r.amount) || 0;
        acc.takenPaid += Number(r.paid) || 0;
        acc.takenOutstanding += Number(r.remaining) || 0;
      } else {
        acc.given += Number(r.amount) || 0;
        acc.givenPaid += Number(r.paid) || 0;
        acc.givenOutstanding += Number(r.remaining) || 0;
      }
      return acc;
    }, {
      taken: 0, takenPaid: 0, takenOutstanding: 0,
      given: 0, givenPaid: 0, givenOutstanding: 0,
    });
    res.json({ success: true, data: { credits: rows, totals } });
  } catch (error) {
    console.error('List credits error:', error);
    res.status(500).json({ error: 'Failed to load credits', message: error.message });
  }
});

router.get('/credits/:id', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const id = parseInt(req.params.id, 10);
    if (!Number.isFinite(id)) return res.status(400).json({ error: 'Invalid credit id' });
    const credit = await pool.query(
      `SELECT c.id, c.branch_code, c.direction, c.counterparty, c.reason,
              c.amount::float8 AS amount,
              to_char(c.entry_date, 'YYYY-MM-DD') AS entry_date
         FROM sa_credits c WHERE c.id = $1`,
      [id]
    );
    if (!credit.rows.length) return res.status(404).json({ error: 'Credit not found' });
    const payments = await pool.query(
      `SELECT id, amount::float8 AS amount, note,
              to_char(entry_date, 'YYYY-MM-DD') AS entry_date
         FROM sa_credit_payments WHERE credit_id = $1 ORDER BY entry_date, id`,
      [id]
    );
    const paid = payments.rows.reduce((s, p) => s + (Number(p.amount) || 0), 0);
    const amount = Number(credit.rows[0].amount) || 0;
    res.json({
      success: true,
      data: {
        credit: credit.rows[0],
        payments: payments.rows,
        paid,
        remaining: Math.max(0, Math.round((amount - paid) * 100) / 100),
      },
    });
  } catch (error) {
    console.error('Credit detail error:', error);
    res.status(500).json({ error: 'Failed to load credit', message: error.message });
  }
});

router.post('/credits', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const branchCode = cleanBranch(req.body.branchCode);
    const direction = String(req.body.direction || '').toLowerCase() === 'given' ? 'given' : 'taken';
    const counterparty = cleanText(req.body.counterparty, 180);
    const reason = cleanText(req.body.reason, 2000);
    const amount = posAmount(req.body.amount);
    const entryDate = cleanDate(req.body.date) || new Date().toISOString().slice(0, 10);
    if (!counterparty) return res.status(400).json({ error: 'Who is this credit with?' });
    if (amount == null) return res.status(400).json({ error: 'Amount must be greater than zero' });
    const result = await pool.query(
      `INSERT INTO sa_credits
         (branch_code, direction, counterparty, reason, amount, entry_date, created_by)
       VALUES ($1,$2,$3,$4,$5,$6,$7)
       RETURNING id, branch_code, direction, counterparty, reason,
                 amount::float8 AS amount,
                 to_char(entry_date, 'YYYY-MM-DD') AS entry_date`,
      [branchCode, direction, counterparty, reason || null, amount, entryDate, req.user?.username || null]
    );
    res.json({ success: true, data: result.rows[0] });
  } catch (error) {
    console.error('Create credit error:', error);
    res.status(500).json({ error: 'Failed to save credit', message: error.message });
  }
});

router.delete('/credits/:id', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const id = parseInt(req.params.id, 10);
    if (!Number.isFinite(id)) return res.status(400).json({ error: 'Invalid credit id' });
    const result = await pool.query('DELETE FROM sa_credits WHERE id = $1 RETURNING id', [id]);
    if (!result.rows.length) return res.status(404).json({ error: 'Credit not found' });
    res.json({ success: true });
  } catch (error) {
    console.error('Delete credit error:', error);
    res.status(500).json({ error: 'Failed to delete credit', message: error.message });
  }
});

router.post('/credits/:id/payments', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const id = parseInt(req.params.id, 10);
    if (!Number.isFinite(id)) return res.status(400).json({ error: 'Invalid credit id' });
    const amount = posAmount(req.body.amount);
    const entryDate = cleanDate(req.body.date) || new Date().toISOString().slice(0, 10);
    const note = cleanText(req.body.note, 1000);
    if (amount == null) return res.status(400).json({ error: 'Amount must be greater than zero' });

    const credit = await pool.query('SELECT * FROM sa_credits WHERE id = $1', [id]);
    if (!credit.rows.length) return res.status(404).json({ error: 'Credit not found' });
    const paid = await pool.query(
      'SELECT COALESCE(SUM(amount), 0)::float8 AS paid FROM sa_credit_payments WHERE credit_id = $1',
      [id]
    );
    const remaining = (Number(credit.rows[0].amount) || 0) - (Number(paid.rows[0]?.paid) || 0);
    if (amount > remaining + 0.001) {
      return res.status(400).json({
        error: `Payment exceeds the remaining balance (${Math.max(0, remaining).toFixed(2)})`,
      });
    }
    const result = await pool.query(
      `INSERT INTO sa_credit_payments (credit_id, amount, entry_date, note, created_by)
       VALUES ($1,$2,$3,$4,$5)
       RETURNING id, credit_id, amount::float8 AS amount, note,
                 to_char(entry_date, 'YYYY-MM-DD') AS entry_date`,
      [id, amount, entryDate, note || null, req.user?.username || null]
    );
    res.json({
      success: true,
      data: result.rows[0],
      remaining: Math.max(0, Math.round((remaining - amount) * 100) / 100),
    });
  } catch (error) {
    console.error('Credit payment error:', error);
    res.status(500).json({ error: 'Failed to save payment', message: error.message });
  }
});

// ============================================
// SUMMARY / ANALYSIS
// ============================================
router.get('/summary', authenticateToken, authorizeRoles('super_admin'), async (req, res) => {
  try {
    await ensureTables();
    const pool = getPool();
    const branchCode = cleanBranch(req.query.branchCode);
    const from = cleanDate(req.query.from);
    const to = cleanDate(req.query.to);
    const rawKind = String(req.query.kind || '').toLowerCase();
    const kind = rawKind === 'income' || rawKind === 'expense' ? rawKind : 'ALL';
    const search = cleanText(req.query.q, 120);
    const entryParams = [branchCode, from, to, kind, search];
    const creditParams = [branchCode, from, to];

    const entryFilter = `${branchSql('e')}
          AND ($2::date IS NULL OR e.entry_date >= $2::date)
          AND ($3::date IS NULL OR e.entry_date <= $3::date)
          AND ($4 = 'ALL' OR e.entry_type = $4)
          AND ($5 = '' OR LOWER(e.category) LIKE '%' || LOWER($5) || '%'
                        OR LOWER(COALESCE(e.note,'')) LIKE '%' || LOWER($5) || '%')`;

    const entries = await pool.query(
      `SELECT
          COALESCE(SUM(CASE WHEN entry_type = 'income' THEN amount END), 0)::float8 AS income,
          COALESCE(SUM(CASE WHEN entry_type = 'income' THEN paid_amount END), 0)::float8 AS income_paid,
          COALESCE(SUM(CASE WHEN entry_type = 'expense' THEN amount END), 0)::float8 AS expenses,
          COALESCE(SUM(CASE WHEN entry_type = 'expense' THEN paid_amount END), 0)::float8 AS expenses_paid
         FROM sa_expense_entries e
        WHERE ${entryFilter}`,
      entryParams
    );

    const credits = await pool.query(
      `SELECT
          COALESCE(SUM(CASE WHEN direction = 'taken' THEN amount END), 0)::float8 AS taken,
          COALESCE(SUM(CASE WHEN direction = 'given' THEN amount END), 0)::float8 AS given
         FROM sa_credits c
        WHERE ${branchSql('c')}
          AND ($2::date IS NULL OR c.entry_date >= $2::date)
          AND ($3::date IS NULL OR c.entry_date <= $3::date)`,
      creditParams
    );

    const payments = await pool.query(
      `SELECT
          COALESCE(SUM(CASE WHEN c.direction = 'taken' THEN p.amount END), 0)::float8 AS taken,
          COALESCE(SUM(CASE WHEN c.direction = 'given' THEN p.amount END), 0)::float8 AS given
         FROM sa_credit_payments p
         JOIN sa_credits c ON c.id = p.credit_id
        WHERE ($1 = 'ALL' OR c.branch_code = $1)
          AND ($2::date IS NULL OR p.entry_date >= $2::date)
          AND ($3::date IS NULL OR p.entry_date <= $3::date)`,
      creditParams
    );

    const outstanding = await pool.query(
      `SELECT
          COALESCE(SUM(CASE WHEN c.direction = 'taken' THEN c.amount END), 0)::float8 AS taken_total,
          COALESCE(SUM(CASE WHEN c.direction = 'given' THEN c.amount END), 0)::float8 AS given_total,
          COALESCE((
            SELECT SUM(p.amount) FROM sa_credit_payments p
              JOIN sa_credits c2 ON c2.id = p.credit_id
             WHERE c2.direction = 'taken'
               AND ($1 = 'ALL' OR c2.branch_code = $1)
          ), 0)::float8 AS taken_paid,
          COALESCE((
            SELECT SUM(p.amount) FROM sa_credit_payments p
              JOIN sa_credits c2 ON c2.id = p.credit_id
             WHERE c2.direction = 'given'
               AND ($1 = 'ALL' OR c2.branch_code = $1)
          ), 0)::float8 AS given_paid
         FROM sa_credits c
        WHERE ${branchSql('c')}`,
      [branchCode]
    );

    const incomeTotal = Number(entries.rows[0]?.income) || 0;
    const incomePaid = Number(entries.rows[0]?.income_paid) || 0;
    const expenseTotal = Number(entries.rows[0]?.expenses) || 0;
    const expensePaid = Number(entries.rows[0]?.expenses_paid) || 0;
    const periodTaken = Number(credits.rows[0]?.taken) || 0;
    const periodGiven = Number(credits.rows[0]?.given) || 0;
    const repaidTaken = Number(payments.rows[0]?.taken) || 0;
    const repaidGiven = Number(payments.rows[0]?.given) || 0;

    const takenOutstanding = Math.max(
      0,
      (Number(outstanding.rows[0]?.taken_total) || 0) - (Number(outstanding.rows[0]?.taken_paid) || 0)
    );
    const givenOutstanding = Math.max(
      0,
      (Number(outstanding.rows[0]?.given_total) || 0) - (Number(outstanding.rows[0]?.given_paid) || 0)
    );

    const byCategory = await pool.query(
      `SELECT entry_type, category,
              SUM(amount)::float8 AS total,
              SUM(paid_amount)::float8 AS paid,
              SUM(amount - paid_amount)::float8 AS unpaid
         FROM sa_expense_entries e
        WHERE ${entryFilter}
        GROUP BY entry_type, category
        ORDER BY total DESC`,
      entryParams
    );

    const byMonth = await pool.query(
      `SELECT to_char(entry_date, 'YYYY-MM') AS month, entry_type,
              SUM(amount)::float8 AS total,
              SUM(paid_amount)::float8 AS paid,
              SUM(amount - paid_amount)::float8 AS unpaid
         FROM sa_expense_entries e
        WHERE ${entryFilter}
        GROUP BY 1, 2
        ORDER BY 1`,
      entryParams
    );

    const recent = await pool.query(
      `SELECT e.id, e.entry_type, e.category, e.amount::float8 AS amount,
              e.paid_amount::float8 AS paid,
              (e.amount - e.paid_amount)::float8 AS unpaid,
              CASE WHEN e.paid_amount <= 0 THEN 'unpaid'
                   WHEN e.paid_amount >= e.amount THEN 'paid'
                   ELSE 'partial' END AS status,
              e.note,
              to_char(e.entry_date, 'YYYY-MM-DD') AS entry_date, e.branch_code
         FROM sa_expense_entries e
        WHERE ${branchSql('e')}
        ORDER BY e.entry_date DESC, e.id DESC LIMIT 10`,
      [branchCode]
    );

    const unpaidEntries = await pool.query(
      `SELECT e.id, e.entry_type, e.category, e.amount::float8 AS amount,
              e.paid_amount::float8 AS paid,
              (e.amount - e.paid_amount)::float8 AS unpaid,
              e.note,
              to_char(e.entry_date, 'YYYY-MM-DD') AS entry_date, e.branch_code
         FROM sa_expense_entries e
        WHERE ${branchSql('e')} AND e.amount > e.paid_amount
        ORDER BY e.entry_date ASC, e.id ASC LIMIT 30`,
      [branchCode]
    );

    res.json({
      success: true,
      data: {
        period: { from, to },
        income: incomeTotal,
        incomePaid,
        incomeUnpaid: Math.max(0, incomeTotal - incomePaid),
        expenses: expenseTotal,
        expensesPaid: expensePaid,
        expensesUnpaid: Math.max(0, expenseTotal - expensePaid),
        creditTaken: periodTaken,
        creditGiven: periodGiven,
        creditRepaidTaken: repaidTaken,
        creditRepaidGiven: repaidGiven,
        balance: incomePaid - expensePaid + periodTaken - periodGiven - repaidTaken + repaidGiven,
        creditTakenOutstanding: takenOutstanding,
        creditGivenOutstanding: givenOutstanding,
        byCategory: byCategory.rows,
        byMonth: byMonth.rows,
        recent: recent.rows,
        unpaidEntries: unpaidEntries.rows,
      },
    });
  } catch (error) {
    console.error('Expense summary error:', error);
    res.status(500).json({ error: 'Failed to build summary', message: error.message });
  }
});

module.exports = router;
