const express = require('express');
const router = express.Router();
const db = require('../config/db');
const { convertToEthiopian } = require('../utils/ethiopianCalendar');

/**
 * GET /api/guardian-payments/:guardianUsername
 * Get payment information for all wards of a guardian
 */
const guardianPaymentsHandler = async (req, res) => {
  try {
    // Usernames can contain '/' (e.g. a/raxmanxussen_7106). Old app builds
    // send the raw username, which Express splits into several path segments.
    const rawGuardian = req.params.guardianUsername ??
      (Array.isArray(req.params.splat) ? req.params.splat.join('/') : req.params.splat);
    let guardianUsername = String(rawGuardian || '').trim();
    try { guardianUsername = decodeURIComponent(guardianUsername); } catch (_) {}
    
    // Get all class tables
    const tablesResult = await db.query(
      'SELECT table_name FROM information_schema.tables WHERE table_schema = $1', 
      ['classes_schema']
    );
    
    const classes = tablesResult.rows.map(row => row.table_name);
    const wards = [];
    
    // Find all wards for this guardian
    for (const className of classes) {
      try {
        // Check which optional columns exist on this class table.
        const columnsCheck = await db.query(`
          SELECT column_name
          FROM information_schema.columns
          WHERE table_schema = 'classes_schema'
            AND table_name = $1
            AND column_name IN ('is_active', 'is_free')
        `, [className]);
        const available = new Set(columnsCheck.rows.map((r) => r.column_name));
        const hasIsActive = available.has('is_active');
        const isFreeExpr = available.has('is_free') ? 'is_free' : 'FALSE AS is_free';

        // Build query with conditional is_active filter
        const whereClause = hasIsActive
          ? `WHERE guardian_username = $1 AND (is_active = TRUE OR is_active IS NULL)`
          : `WHERE guardian_username = $1`;

        const result = await db.query(`
          SELECT
            id,
            student_name,
            school_id,
            class_id,
            class,
            ${isFreeExpr}
          FROM classes_schema."${className}"
          ${whereClause}
        `, [guardianUsername]);

        wards.push(...result.rows.map(row => ({
          ...row,
          class: row.class || className,
          is_free: row.is_free === true,
        })));
      } catch (err) {
        console.warn(`Error fetching from ${className}:`, err.message);
      }
    }
    
    if (wards.length === 0) {
      return res.json({
        success: true,
        data: {
          wards: [],
          payments: [],
          unpaidCount: 0
        }
      });
    }
    
    // Get payment data for each ward
    const paymentData = [];
    let totalUnpaidCount = 0;
    
    for (const ward of wards) {
      // Convert school_id and class_id to the UUID format used by invoices.
      //
      // Invoice rows are generated from the student's *class_id* (the roll
      // number inside the class), not the classes_schema row id. When a row
      // was re-imported the two numbers can differ, so using `ward.id` made
      // paid invoices invisible for those students ("No payment records")
      // while students whose id happened to equal class_id still worked.
      const schoolIdNum = parseInt(ward.school_id, 10);
      const classIdNum = parseInt(ward.class_id, 10);
      const idNum = Number.isFinite(classIdNum) ? classIdNum : parseInt(ward.id, 10);
      const studentId = `00000000-0000-0000-${String(schoolIdNum).padStart(4, '0')}-${String(idNum).padStart(12, '0')}`;

      console.log(`Processing ward: ${ward.student_name}, studentId: ${studentId}`);
      
      // Branch-aware SQL. Prisma used the process-wide DATABASE_URL, so IQRA
      // branches 2-5 always read branch 1 (or another database) and showed
      // "No payment records" even when paid invoices existed.
      const invoices = (await db.query(
        `SELECT * FROM school_comms."Invoice"
          WHERE "studentId" = $1
          ORDER BY "issueDate" DESC`,
        [studentId]
      )).rows;

      const invoiceIds = invoices.map((i) => i.id);
      let items = [];
      let allocations = [];
      if (invoiceIds.length > 0) {
        items = (await db.query(
          `SELECT * FROM school_comms."InvoiceItem" WHERE "invoiceId" = ANY($1::uuid[])`,
          [invoiceIds]
        )).rows;
        allocations = (await db.query(
          `SELECT pa.*, p."paymentDate", p."paymentMethod", p."receiptNumber" AS "paymentReceiptNumber"
             FROM school_comms."PaymentAllocation" pa
             JOIN school_comms."Payment" p ON p.id = pa."paymentId"
            WHERE pa."invoiceId" = ANY($1::uuid[])`,
          [invoiceIds]
        )).rows;
      }
      const itemsByInvoice = new Map();
      for (const item of items) {
        if (!itemsByInvoice.has(item.invoiceId)) itemsByInvoice.set(item.invoiceId, []);
        itemsByInvoice.get(item.invoiceId).push(item);
      }
      const allocationsByInvoice = new Map();
      for (const alloc of allocations) {
        if (!allocationsByInvoice.has(alloc.invoiceId)) allocationsByInvoice.set(alloc.invoiceId, []);
        allocationsByInvoice.get(alloc.invoiceId).push(alloc);
      }
      for (const invoice of invoices) {
        invoice.items = itemsByInvoice.get(invoice.id) || [];
        invoice.paymentAllocations = (allocationsByInvoice.get(invoice.id) || []).map((a) => ({
          ...a,
          payment: {
            paymentDate: a.paymentDate,
            paymentMethod: a.paymentMethod,
            receiptNumber: a.paymentReceiptNumber,
          },
        }));
      }

      console.log(`Found ${invoices.length} invoices for ${ward.student_name}`);
      
      // Only invoices for months that have already started should be visible.
      // Use the real Ethiopian calendar (the old Gregorian approximation was
      // off around Pagume / September and hid valid invoices).
      let currentEthiopianMonth = 12;
      try {
        currentEthiopianMonth = convertToEthiopian(new Date()).month;
      } catch (_) {
        const gregorianMonth = new Date().getMonth() + 1;
        currentEthiopianMonth = gregorianMonth >= 9 ? gregorianMonth - 8 : gregorianMonth + 4;
      }

      const parseMetadata = (raw) => {
        if (!raw) return {};
        if (typeof raw === 'string') {
          try { return JSON.parse(raw); } catch (_) { return {}; }
        }
        return raw;
      };

      // Process invoices to get monthly payment details
      const monthlyPayments = invoices
        .filter(invoice => {
          const meta = parseMetadata(invoice.metadata);
          const monthNumber = Number(meta.monthNumber);
          // Show every paid invoice, including months that are still locked.
          // Unpaid invoices are only shown once their month is unlocked.
          const isPaidInvoice = String(invoice.status || '').toUpperCase() === 'PAID';
          return isPaidInvoice ||
            (Number.isFinite(monthNumber) && monthNumber <= currentEthiopianMonth);
        })
        .map(invoice => {
        const meta = parseMetadata(invoice.metadata);
        const totalAmount = parseFloat(invoice.netAmount);
        const paidAmount = parseFloat(invoice.paidAmount);
        const balance = totalAmount - paidAmount;
        const isPaid = invoice.status === 'PAID';
        const isOverdue = invoice.status === 'OVERDUE' || 
                         (new Date() > new Date(invoice.dueDate) && balance > 0);
        
        return {
          invoiceId: invoice.id,
          invoiceNumber: invoice.invoiceNumber,
          receiptNumber: invoice.receiptNumber,
          month: meta.month || 'Unknown',
          monthNumber: meta.monthNumber,
          issueDate: invoice.issueDate,
          dueDate: invoice.dueDate,
          totalAmount,
          paidAmount,
          balance,
          status: invoice.status,
          isPaid,
          isOverdue,
          items: invoice.items.map(item => ({
            description: item.description,
            amount: parseFloat(item.amount),
            feeCategory: item.feeCategory
          })),
          payments: invoice.paymentAllocations.map(alloc => ({
            amount: parseFloat(alloc.amount),
            paymentDate: alloc.payment.paymentDate,
            paymentMethod: alloc.payment.paymentMethod,
            receiptNumber: alloc.payment.receiptNumber
          }))
        };
      });
      
      const unpaidInvoices = monthlyPayments.filter(p => !p.isPaid);
      totalUnpaidCount += unpaidInvoices.length;
      
      // ALWAYS add ward to paymentData, even if they have no invoices
      paymentData.push({
        ward: {
          studentName: ward.student_name,
          schoolId: ward.school_id,
          classId: ward.class_id,
          class: ward.class,
          isFree: ward.is_free === true,
          is_free: ward.is_free === true
        },
        monthlyPayments,
        hasInvoices: invoices.length > 0,
        summary: {
          totalInvoices: monthlyPayments.length,
          paidInvoices: monthlyPayments.filter(p => p.isPaid).length,
          unpaidInvoices: unpaidInvoices.length,
          totalPaid: monthlyPayments.reduce((sum, p) => sum + p.paidAmount, 0),
          totalBalance: monthlyPayments.reduce((sum, p) => sum + p.balance, 0),
          overdueInvoices: monthlyPayments.filter(p => p.isOverdue).length
        }
      });
      
      console.log(`Added payment data for ${ward.student_name}: ${monthlyPayments.length} payments`);
    }
    
    console.log(`Total wards processed: ${wards.length}, Total payment data items: ${paymentData.length}`);
    
    res.json({
      success: true,
      data: {
        wards: wards.map(w => ({
          studentName: w.student_name,
          schoolId: w.school_id,
          classId: w.class_id,
          class: w.class,
          isFree: w.is_free === true,
          is_free: w.is_free === true
        })),
        payments: paymentData,
        unpaidCount: totalUnpaidCount,
        hasUnpaidInvoices: totalUnpaidCount > 0
      }
    });
    
  } catch (error) {
    console.error('Error fetching guardian payments:', error);
    res.status(500).json({
      success: false,
      error: 'Failed to fetch payment information',
      details: error.message
    });
  }
};

router.get('/:guardianUsername', guardianPaymentsHandler);
router.get('/*splat', guardianPaymentsHandler);

module.exports = router;
