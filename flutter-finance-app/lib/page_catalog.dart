import 'package:flutter/material.dart';

/// One page inside the web Super Finance app (/app/super-finance/...).
class FinancePage {
  final String key;
  final String label;
  final String path;
  final String section;
  final IconData icon;

  const FinancePage({
    required this.key,
    required this.label,
    required this.path,
    required this.section,
    required this.icon,
  });
}

const String superFinancePrefix = '/app/super-finance';

const List<FinancePage> financePages = [
  // ---------------- Finance ----------------
  FinancePage(key: 'monthly_payments', label: 'Monthly Payments', path: '$superFinancePrefix/monthly-payments', section: 'Finance', icon: Icons.payments_rounded),
  FinancePage(key: 'free_students', label: 'Free Students', path: '$superFinancePrefix/student-exemption', section: 'Finance', icon: Icons.school_rounded),
  FinancePage(key: 'payment_settings', label: 'Payment Settings', path: '$superFinancePrefix/monthly-payment-settings', section: 'Finance', icon: Icons.settings_suggest_rounded),
  FinancePage(key: 'payments', label: 'Payments', path: '$superFinancePrefix/payments', section: 'Finance', icon: Icons.receipt_long_rounded),
  FinancePage(key: 'scan_attendance', label: 'Scan Attendance', path: '$superFinancePrefix/scan-attendance', section: 'Finance', icon: Icons.qr_code_scanner_rounded),
  FinancePage(key: 'expenses', label: 'Expenses', path: '$superFinancePrefix/expenses', section: 'Finance', icon: Icons.request_quote_rounded),
  FinancePage(key: 'reports', label: 'Reports', path: '$superFinancePrefix/reports', section: 'Finance', icon: Icons.bar_chart_rounded),

  // ---------------- HR & Staff ----------------
  FinancePage(key: 'salary', label: 'Salary', path: '$superFinancePrefix/hr/salary', section: 'HR & Staff', icon: Icons.monetization_on_rounded),
  FinancePage(key: 'hr_payroll', label: 'Payroll System', path: '$superFinancePrefix/hr/payroll', section: 'HR & Staff', icon: Icons.payments_rounded),
  FinancePage(key: 'hr_reports', label: 'HR Reports', path: '$superFinancePrefix/hr/reports', section: 'HR & Staff', icon: Icons.assessment_rounded),

  // ---------------- Students ----------------
  FinancePage(key: 'register_student', label: 'Register Student', path: '$superFinancePrefix/register-student', section: 'Students', icon: Icons.person_add_alt_1_rounded),
  FinancePage(key: 'register_staff', label: 'Register Staff', path: '$superFinancePrefix/register-staff', section: 'Students', icon: Icons.group_add_rounded),
  FinancePage(key: 'list_students', label: 'List Students', path: '$superFinancePrefix/list-student', section: 'Students', icon: Icons.people_alt_rounded),
  FinancePage(key: 'list_staff', label: 'Staff List', path: '$superFinancePrefix/list-staff', section: 'Students', icon: Icons.groups_rounded),
  FinancePage(key: 'guardian_list', label: 'Guardian List', path: '$superFinancePrefix/list-guardian', section: 'Students', icon: Icons.family_restroom_rounded),

  // ---------------- Account ----------------
  FinancePage(key: 'settings', label: 'Settings', path: '$superFinancePrefix/settings', section: 'Account', icon: Icons.settings_rounded),
];

FinancePage? pageByKey(String key) {
  for (final p in financePages) {
    if (p.key == key) return p;
  }
  return null;
}

FinancePage? pageByPath(String path) {
  FinancePage? best;
  for (final p in financePages) {
    if (path == p.path || path.startsWith('${p.path}/')) {
      if (best == null || p.path.length > best.path.length) best = p;
    }
  }
  return best;
}

List<String> get allPageKeys => financePages.map((p) => p.key).toList();
