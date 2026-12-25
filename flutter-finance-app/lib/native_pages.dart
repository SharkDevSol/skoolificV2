import 'package:flutter/material.dart';
import 'account_settings_page.dart';
import 'finance_payments_pages.dart';
import 'finance_settings_pages.dart';
import 'hr_pages.dart';
import 'native_common.dart';
import 'operations_pages.dart';
import 'page_catalog.dart';
import 'scan_attendance_page.dart';
import 'student_pages.dart';
import 'theme.dart';
import 'l10n.dart';

// Pages that can show aggregated data when Super Finance selects "All Branches".
const Set<String> allBranchSupportedPages = {
  'reports',
  'finance_dashboard',
  'payroll',
  'expenses',
  'settings',
};

/// Native page router for every Super Finance page key.
Widget buildNativeFinancePage(
  String pageKey,
  String branch,
  bool dark,
  int refreshTick, {
  VoidCallback? onPickBranch,
}) {
  if (branch == 'ALL' && !allBranchSupportedPages.contains(pageKey)) {
    final page = pageByKey(pageKey);
    return BranchRequiredNative(
      pageKey: pageKey,
      title: page?.label ?? prettyKey(pageKey),
      icon: page?.icon ?? Icons.touch_app_rounded,
      onPickBranch: onPickBranch,
    );
  }
  switch (pageKey) {
    case 'monthly_payments':
      return MonthlyPaymentsNative(key: ValueKey('mp-$branch-$refreshTick'), branch: branch);
    case 'free_students':
      return FreeStudentsNative(key: ValueKey('fs-$branch-$refreshTick'), branch: branch);
    case 'payment_settings':
      return PaymentSettingsNative(key: ValueKey('ps-$branch-$refreshTick'), branch: branch);
    case 'finance_dashboard':
      return FinanceDashboardNative(key: ValueKey('fd-$branch-$refreshTick'), branch: branch);
    case 'reports':
      return ReportsNative(key: ValueKey('rp-$branch-$refreshTick'), branch: branch);
    case 'chart_of_accounts':
      return AccountsTreeNative(key: ValueKey('ca-$branch-$refreshTick'), branch: branch);
    case 'payments':
      return PaymentsNative(key: ValueKey('pay-$branch-$refreshTick'), branch: branch);
    case 'scan_attendance':
      return ScanAttendanceNative(key: ValueKey('scan-$branch-$refreshTick'), branch: branch);
    case 'payroll':
      return FinancePayrollNative(key: ValueKey('pr-$branch-$refreshTick'), branch: branch);
    case 'expenses':
      return ExpensesNative(key: ValueKey('ex-$branch-$refreshTick'), branch: branch);
    case 'expense_approval':
      return ExpenseApprovalNative(key: ValueKey('ea-$branch-$refreshTick'), branch: branch);
    case 'budgets':
      return BudgetsNative(key: ValueKey('bg-$branch-$refreshTick'), branch: branch);

    // Inventory
    case 'inventory_dashboard':
      return InventoryDashboardNative(key: ValueKey('invd-$branch-$refreshTick'), branch: branch);
    case 'inventory_items':
      return InventoryListNative(key: ValueKey('invi-$branch-$refreshTick'), branch: branch, endpoint: '/inventory/items', title: 'Items', subtitle: 'Inventory item master list', icon: Icons.category_rounded);
    case 'purchase_orders':
      return InventoryListNative(key: ValueKey('invo-$branch-$refreshTick'), branch: branch, endpoint: '/inventory/purchase-orders', title: 'Purchase Orders', subtitle: 'Supplier purchase orders', icon: Icons.shopping_cart_rounded);
    case 'stock_movements':
      return InventoryListNative(key: ValueKey('invm-$branch-$refreshTick'), branch: branch, endpoint: '/inventory/movements', title: 'Stock Movements', subtitle: 'Stock in / out and transfers', icon: Icons.swap_horiz_rounded);
    case 'suppliers':
      return InventoryListNative(key: ValueKey('invs-$branch-$refreshTick'), branch: branch, endpoint: '/inventory/suppliers', title: 'Suppliers', subtitle: 'Approved inventory suppliers', icon: Icons.local_shipping_rounded);
    case 'inventory_reports':
      return InventoryReportsNative(key: ValueKey('invr-$branch-$refreshTick'), branch: branch);

    // HR
    case 'hr_dashboard':
      return HrDashboardNative(key: ValueKey('hrd-$branch-$refreshTick'), branch: branch);
    case 'salary':
      return SalaryNative(key: ValueKey('hrs-$branch-$refreshTick'), branch: branch);
    case 'hr_attendance':
      return HrAttendanceNative(key: ValueKey('hra-$branch-$refreshTick'), branch: branch);
    case 'device_status':
      return DeviceStatusNative(key: ValueKey('hrdev-$branch-$refreshTick'), branch: branch);
    case 'deduction_settings':
      return DeductionSettingsNative(key: ValueKey('hrded-$branch-$refreshTick'), branch: branch);
    case 'time_settings':
      return TimeSettingsNative(key: ValueKey('hrtime-$branch-$refreshTick'), branch: branch);
    case 'leave':
      return LeaveNative(key: ValueKey('hrlv-$branch-$refreshTick'), branch: branch);
    case 'hr_payroll':
      return HrPayrollNative(key: ValueKey('hrpr-$branch-$refreshTick'), branch: branch);
    case 'hr_reports':
      return HrReportsNative(key: ValueKey('hrrp-$branch-$refreshTick'), branch: branch);

    // Assets
    case 'assets_dashboard':
      return AssetsDashboardNative(key: ValueKey('asd-$branch-$refreshTick'), branch: branch);
    case 'asset_registry':
      return AssetsListNative(key: ValueKey('asr-$branch-$refreshTick'), branch: branch, endpoint: '/assets', title: 'Asset Registry', subtitle: 'All registered fixed assets', icon: Icons.list_alt_rounded, emptyTitle: 'No assets registered', emptySubtitle: 'Add assets from the web Asset Registry page');
    case 'asset_assignments':
      return AssetsListNative(key: ValueKey('asa-$branch-$refreshTick'), branch: branch, endpoint: '/assets/assignments', title: 'Asset Assignments', subtitle: 'Assets assigned to staff', icon: Icons.person_pin_rounded, emptyTitle: 'No asset assignments', emptySubtitle: 'Assignments will appear here');
    case 'asset_maintenance':
      return AssetsListNative(key: ValueKey('asm-$branch-$refreshTick'), branch: branch, endpoint: '/assets/maintenance', title: 'Asset Maintenance', subtitle: 'Maintenance schedule and history', icon: Icons.build_rounded, emptyTitle: 'No maintenance records', emptySubtitle: 'Maintenance schedule and history will appear here');
    case 'asset_depreciation':
      return AssetsListNative(key: ValueKey('asdep-$branch-$refreshTick'), branch: branch, endpoint: '/assets/depreciation', title: 'Asset Depreciation', subtitle: 'Depreciation calculation and posting', icon: Icons.trending_down_rounded, emptyTitle: 'No depreciation records', emptySubtitle: 'Depreciation entries will appear here');
    case 'asset_disposal':
      return AssetsListNative(key: ValueKey('asdi-$branch-$refreshTick'), branch: branch, endpoint: '/assets/disposals', title: 'Asset Disposal', subtitle: 'Disposed and written-off assets', icon: Icons.delete_forever_rounded, emptyTitle: 'No disposed assets', emptySubtitle: 'Disposed assets will appear here');
    case 'asset_reports':
      return AssetsReportsNative(key: ValueKey('asrep-$branch-$refreshTick'), branch: branch);

    // Students & staff
    case 'register_student':
      return RegisterStudentNative(key: ValueKey('regs-$branch-$refreshTick'), branch: branch);
    case 'register_staff':
      return RegisterStaffNative(key: ValueKey('regt-$branch-$refreshTick'), branch: branch);
    case 'list_students':
      return ListStudentsNative(key: ValueKey('lst-$branch-$refreshTick'), branch: branch);
    case 'list_staff':
      return ListStaffNative(key: ValueKey('lstf-$branch-$refreshTick'), branch: branch);
    case 'guardian_list':
      return GuardianListNative(key: ValueKey('grd-$branch-$refreshTick'), branch: branch);

    // SMS & account
    case 'sms_counter':
      return SmsCounterNative(key: ValueKey('sms-$branch-$refreshTick'), branch: branch);
    case 'settings':
      return const AccountSettingsNative(key: ValueKey('settings-page'));

    default:
      final page = pageByKey(pageKey);
      return BranchRequiredNative(
        pageKey: pageKey,
        title: page?.label ?? prettyKey(pageKey),
        icon: page?.icon ?? Icons.construction_rounded,
        onPickBranch: onPickBranch,
        message: 'This page is not available in the native app yet.',
      );
  }
}

class BranchRequiredNative extends StatelessWidget {
  const BranchRequiredNative({super.key, required this.pageKey, required this.title, required this.icon, this.onPickBranch, this.message});
  final String pageKey;
  final String title;
  final IconData icon;
  final VoidCallback? onPickBranch;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
      children: [
        NativePageHeader(title: title, subtitle: 'All Branches selected', icon: icon),
        PageCard(
          child: Column(
            children: [
              const SizedBox(height: 6),
              Icon(Icons.account_tree_rounded, size: 48, color: muted),
              const SizedBox(height: 10),
              T(message ?? '$title needs one specific branch', textAlign: TextAlign.center, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
              const SizedBox(height: 6),
              T(
                message ?? 'You are viewing All Branches. Choose a branch to load this page, record payments and manage its data. Consolidated views such as Reports and Finance Dashboard work with All Branches.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.2, color: muted, height: 1.45),
              ),
              const SizedBox(height: 14),
              if (onPickBranch != null)
                FilledButton.icon(
                  onPressed: onPickBranch,
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                  icon: const Icon(Icons.school_rounded, size: 18),
                  label: const T('Choose a branch', style: TextStyle(fontWeight: FontWeight.w800)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
