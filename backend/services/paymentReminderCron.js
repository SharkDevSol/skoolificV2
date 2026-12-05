// T5: 3-day unpaid invoice reminder cron.
// Finds guardians with unpaid (ISSUED/OVERDUE) invoices, pushes a reminder at
// most once every 3 days per guardian+student. Language-aware, stops after payment.
const { t } = require('./notificationTranslations');
const { Pool } = require('pg');

const pool = new Pool({
  host: process.env.DB_HOST || 'localhost',
  port: process.env.DB_PORT || 5432,
  database: process.env.DB_NAME || 'iqrab1',
  user: process.env.DB_USER || 'postgres',
  password: process.env.DB_PASSWORD
});

const BRANCH_DBS = ['iqrab1', 'iqrab2', 'iqrab3', 'iqrab4', 'iqrab5'];
const THREE_DAYS_MS = 3 * 24 * 60 * 60 * 1000;

async function runReminders() {
  const { notifyGuardianPush } = require('./guardianPush');
  let reminded = 0;

  for (const dbName of BRANCH_DBS) {
    const branchPool = new Pool({
      host: process.env.DB_HOST || 'localhost',
      port: process.env.DB_PORT || 5432,
      database: dbName,
      user: process.env.DB_USER || 'postgres',
      password: process.env.DB_PASSWORD
    });
    try {
      await branchPool.query(`
        CREATE TABLE IF NOT EXISTS public.payment_push_reminder_log (
          id SERIAL PRIMARY KEY,
          guardian_username VARCHAR(100) NOT NULL,
          student_uuid VARCHAR(80) NOT NULL,
          last_reminded_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
          UNIQUE (guardian_username, student_uuid)
        )
      `).catch(() => {});

      // unpaid invoices grouped by student UUID
      const unpaid = await branchPool.query(`
        SELECT "studentId", COUNT(*) AS months, SUM("netAmount") AS amount
        FROM "Invoice"
        WHERE status IN ('ISSUED', 'OVERDUE')
        GROUP BY "studentId"
      `);
      if (unpaid.rows.length === 0) { await branchPool.end(); continue; }

      // roster: uuid -> guardian (built with the SAME formula as guardianPayments)
      const tables = await branchPool.query(
        `SELECT table_name FROM information_schema.tables WHERE table_schema = 'classes_schema'`
      );
      const roster = [];
      for (const tRow of tables.rows) {
        try {
          const r = await branchPool.query(
            `SELECT student_name, guardian_username, school_id, class_id
             FROM classes_schema."${tRow.table_name}"
             WHERE guardian_username IS NOT NULL AND guardian_username != ''`
          );
          for (const row of r.rows) {
            const uuid = `00000000-0000-0000-${String(parseInt(row.school_id)).padStart(4, '0')}-${String(parseInt(row.class_id)).padStart(12, '0')}`;
            roster.push({ ...row, uuid });
          }
        } catch (_) {}
      }

      for (const inv of unpaid.rows) {
        const match = roster.find(r => r.uuid === inv.studentId);
        if (!match) continue;

        // 3-day dedupe
        const log = await branchPool.query(
          `SELECT last_reminded_at FROM payment_push_reminder_log
           WHERE guardian_username = $1 AND student_uuid = $2`,
          [match.guardian_username, inv.studentId]
        );
        if (log.rows.length > 0) {
          const last = new Date(log.rows[0].last_reminded_at).getTime();
          if (Date.now() - last < THREE_DAYS_MS) continue; // within window
        }

        // guardian language
        let lang = 'en';
        try {
          const dev = await branchPool.query(
            `SELECT language FROM guardian_devices
             WHERE guardian_username = $1 AND active = true LIMIT 1`,
            [match.guardian_username]
          );
          lang = (dev.rows[0] && dev.rows[0].language) || 'en';
        } catch (_) {}

        const title = t(lang, 'reminder_title');
        const bodyFn = t(lang, 'reminder_body');
        const body = typeof bodyFn === 'function'
          ? bodyFn(match.student_name, inv.months, 3)
          : `You have unpaid months. Please pay.`;

        const result = await notifyGuardianPush(match.guardian_username, title, body, {
          type: 'payment', student_name: match.student_name
        });
        if (result && result.sent > 0) {
          reminded++;
          await branchPool.query(
            `INSERT INTO payment_push_reminder_log (guardian_username, student_uuid, last_reminded_at)
             VALUES ($1, $2, NOW())
             ON CONFLICT (guardian_username, student_uuid)
             DO UPDATE SET last_reminded_at = NOW()`,
            [match.guardian_username, inv.studentId]
          );
          console.log(`🔔 Payment reminder sent (${lang}) -> ${match.guardian_username} (${inv.months} months unpaid)`);
        }
      }
    } catch (e) {
      console.warn(`Reminder pass failed for ${dbName}:`, e.message);
    } finally {
      await branchPool.end();
    }
  }
  console.log(`✅ Payment reminder run complete: ${reminded} reminders sent`);
  return reminded;
}

module.exports = { runReminders };
