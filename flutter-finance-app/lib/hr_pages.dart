import 'package:flutter/material.dart';
import 'api.dart';
import 'ethiopian.dart';
import 'finance_payments_pages.dart' show monthName;
import 'native_common.dart';
import 'theme.dart';
import 'l10n.dart';

const _green = Color(0xFF107C41);
const _red = Color(0xFFD64545);
const _blue = Color(0xFF2563EB);
const _orange = Color(0xFFD97706);

// ===========================================================================
// HR Dashboard
// ===========================================================================
class HrDashboardNative extends StatefulWidget {
  const HrDashboardNative({super.key, required this.branch});
  final String branch;
  @override
  State<HrDashboardNative> createState() => _HrDashboardNativeState();
}

class _HrDashboardNativeState extends State<HrDashboardNative> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final res = await Api.getBranchJson('/hr/stats', widget.branch);
    if (!mounted) return;
    if (res.status == 200 && res.data != null) {
      setState(() { _data = res.data!; _loading = false; });
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not load HR dashboard'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? const LoadingState(message: 'Loading HR dashboard...')
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
              children: [
                NativePageHeader(title: 'HR Dashboard', subtitle: 'Branch: ${widget.branch} · Ethiopian date ${_data['ethiopianDate'] ?? '-'}', icon: Icons.badge_rounded),
                if (_error != null)
                  PageCard(child: ErrorState(message: _error!, onRetry: _load))
                else ...[
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    childAspectRatio: 1.55,
                    children: [
                      StatPill(label: 'Total Staff', value: fmtNum(_data['totalStaff']), color: AppColors.primary, sub: 'Registered staff'),
                      StatPill(label: 'Active Salaries', value: fmtNum(_data['activeStaff']), color: _green, sub: 'Active salary records'),
                      StatPill(label: 'Present Today', value: fmtNum(_data['present']), color: _green),
                      StatPill(label: 'Absent Today', value: fmtNum(_data['absent']), color: _red),
                      StatPill(label: 'Late Today', value: fmtNum(_data['late']), color: _orange),
                      StatPill(label: 'On Leave', value: fmtNum(_data['onLeave']), color: _blue),
                      StatPill(label: 'Half Day', value: fmtNum(_data['halfDay']), color: _orange),
                      StatPill(label: 'Pending Leaves', value: fmtNum(_data['pendingLeaves']), color: _red, sub: 'Awaiting approval'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const InfoBanner(text: 'Use the HR pages in the menu: Salary, Attendance, Device Status, Deduction Settings, Time Settings, Leave, Payroll System and HR Reports.'),
                  PageCard(child: KeyValueCard(data: _data, title: 'Raw HR stats', maxRows: 12, labels: const {'totalStaff': 'Total staff', 'activeStaff': 'Active staff', 'openPositions': 'Open positions', 'pendingLeaves': 'Pending leaves', 'present': 'Present', 'absent': 'Absent', 'late': 'Late', 'halfDay': 'Half day', 'onLeave': 'On leave', 'ethiopianDate': 'Ethiopian date'})),
                ],
              ],
            ),
    );
  }
}

// ===========================================================================
// Salary (staff salaries, deductions, allowances)
// ===========================================================================
class SalaryNative extends StatefulWidget {
  const SalaryNative({super.key, required this.branch});
  final String branch;
  @override
  State<SalaryNative> createState() => _SalaryNativeState();
}

class _SalaryNativeState extends State<SalaryNative> {
  bool _loading = true;
  String? _error;
  String _tab = 'salaries';
  List<Map<String, dynamic>> _salaries = [];
  List<Map<String, dynamic>> _deductions = [];
  List<Map<String, dynamic>> _allowances = [];
  List<Map<String, dynamic>> _staff = [];
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final results = await Future.wait([
      Api.getBranchJson('/hr/salary/all-salaries', widget.branch),
      Api.getBranchJson('/hr/salary/deductions', widget.branch),
      Api.getBranchJson('/hr/salary/allowances', widget.branch),
      Api.getBranchJson('/staff', widget.branch),
    ]);
    if (!mounted) return;
    final err = results[0].status != 200 && results[1].status != 200 && results[2].status != 200;
    setState(() {
      _salaries = results[0].status == 200 ? extractList(results[0].body, preferKeys: const ['data']) : [];
      _deductions = results[1].status == 200 ? extractList(results[1].body, preferKeys: const ['data']) : [];
      _allowances = results[2].status == 200 ? extractList(results[2].body, preferKeys: const ['data']) : [];
      _staff = results[3].status == 200 ? extractList(results[3].body, preferKeys: const ['data']) : [];
      _loading = false;
      _error = err ? errorText(results[0], 'Could not load salary data') : null;
    });
  }

  Future<void> _openSalaryForm([Map<String, dynamic>? existing]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SalaryFormSheet(branch: widget.branch, staff: _staff, existing: existing),
    );
    if (saved == true && mounted) {
      await _load();
    }
  }

  Future<void> _deleteSalary(dynamic id) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const T('Delete salary?'),
        content: const T('Do you want to delete this salary record?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const T('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const T('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final res = await Api.deleteJson('/hr/salary/delete-complete/$id', branch: widget.branch);
    if (!mounted) return;
    if (res.ok) {
      showSnack(context, res.offlineQueued ? 'Saved offline — it will sync automatically when the connection returns.' : 'Salary deleted');
      await _load();
    } else {
      showSnack(context, errorText(res, 'Could not delete salary'), error: true);
    }
  }

  Future<void> _openAdd(String kind) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AddSalaryItemSheet(branch: widget.branch, kind: kind, staff: _staff),
    );
    if (saved == true && mounted) {
      showSnack(context, '${kind == 'deduction' ? 'Deduction' : 'Allowance'} added');
      await _load();
    }
  }

  Future<void> _deleteItem(String kind, dynamic id) async {
    final path = kind == 'deduction' ? '/hr/salary/deductions/$id' : '/hr/salary/allowances/$id';
    final res = await Api.deleteJson(path, branch: widget.branch);
    if (!mounted) return;
    if (res.ok) {
      showSnack(context, 'Deleted');
      await _load();
    } else {
      showSnack(context, errorText(res, 'Could not delete'), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final q = _search.trim().toLowerCase();
    final salaries = q.isEmpty ? _salaries : _salaries.where((s) => s.values.any((v) => v != null && v is! Map && v is! List && v.toString().toLowerCase().contains(q))).toList();
    final totalBase = _salaries.fold<double>(0, (sum, s) => sum + toNum(s['baseSalary'] ?? s['base_salary'] ?? s['salary'] ?? s['amount']));
    final totalNet = _salaries.fold<double>(0, (sum, s) => sum + toNum(s['netSalary'] ?? s['net_salary'] ?? s['grossSalary'] ?? s['gross_salary'] ?? s['salary'] ?? s['amount']));
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Salary', subtitle: 'Branch: ${widget.branch} · ${_salaries.length} salaries · ${_deductions.length} deductions · ${_allowances.length} allowances', icon: Icons.monetization_on_rounded),
          if (_loading)
            const PageCard(child: LoadingState(message: 'Loading salary data...'))
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else ...[
            Row(
              children: [
                Expanded(child: StatPill(label: 'Salaries', value: fmtNum(_salaries.length), color: AppColors.primary, sub: '${fmtNum(totalBase)} base')),
                const SizedBox(width: 10),
                Expanded(child: StatPill(label: 'Total Net / Gross', value: fmtNum(totalNet), color: _green, sub: 'Birr')),
              ],
            ),
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _tabChip('salaries', 'Salaries (${_salaries.length})', dark, text),
                  _tabChip('deductions', 'Deductions (${_deductions.length})', dark, text),
                  _tabChip('allowances', 'Allowances (${_allowances.length})', dark, text),
                ],
              ),
            ),
            const SizedBox(height: 10),
            if (_tab == 'salaries') ...[
              Row(
                children: [
                  Expanded(child: T('Staff Salaries', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text))),
                  FilledButton.icon(
                    onPressed: () => _openSalaryForm(),
                    style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8), minimumSize: const Size(0, 36)),
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const T('Add Salary', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                onChanged: (v) => setState(() => _search = v),
                decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: tr('Search staff, account, type...')),
              ),
              const SizedBox(height: 10),
              if (salaries.isEmpty)
                const PageCard(child: EmptyState(title: 'No salaries configured', subtitle: 'Add salary records from the web HR module', icon: Icons.monetization_on_rounded))
              else
                ...salaries.map((s) {
                  final base = s['baseSalary'] ?? s['base_salary'] ?? s['salary'] ?? s['amount'];
                  final net = s['netSalary'] ?? s['net_salary'] ?? s['grossSalary'] ?? s['gross_salary'];
                  final allowances = s['totalAllowances'] ?? s['total_allowances'] ?? s['allowances'];
                  final deductions = s['totalDeductions'] ?? s['total_deductions'] ?? s['deductions'];
                  return PageCard(
                    padding: const EdgeInsets.all(13),
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(child: T((s['staffName'] ?? s['staff_name'] ?? s['name'] ?? 'Staff').toString(), style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w800, color: text))),
                            if ((s['staffType'] ?? s['staff_type'] ?? '').toString().isNotEmpty) BranchChip(label: (s['staffType'] ?? s['staff_type']).toString()),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: tr('Edit salary'),
                              onPressed: () => _openSalaryForm(s),
                              icon: Icon(Icons.edit_rounded, size: 19, color: AppColors.primary),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: tr('Delete salary'),
                              onPressed: s['id'] == null ? null : () => _deleteSalary(s['id']),
                              icon: const Icon(Icons.delete_outline_rounded, size: 19, color: _red),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        T('Account ${s['accountNumber'] ?? s['account_number'] ?? '-'} · ${(s['accountName'] ?? s['account_name'] ?? '').toString()}', style: TextStyle(fontSize: 10.8, color: muted)),
                        const SizedBox(height: 7),
                        Row(
                          children: [
                            Expanded(child: miniStat('Base', fmtNum(base), text, muted)),
                            Expanded(child: miniStat('Allowances', fmtNum(allowances), _green, muted)),
                            Expanded(child: miniStat('Deductions', fmtNum(deductions), _red, muted)),
                            Expanded(child: miniStat('Net / Gross', fmtNum(net ?? base), AppColors.primary, muted)),
                          ],
                        ),
                      ],
                    ),
                  );
                }),
            ],
            if (_tab == 'deductions' || _tab == 'allowances') ...[
              Row(
                children: [
                  Expanded(child: T(_tab == 'deductions' ? 'Staff Deductions' : 'Staff Allowances', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text))),
                  FilledButton.icon(
                    onPressed: () => _openAdd(_tab == 'deductions' ? 'deduction' : 'allowance'),
                    style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8), minimumSize: const Size(0, 36)),
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: T(_tab == 'deductions' ? 'Add deduction' : 'Add allowance', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if ((_tab == 'deductions' ? _deductions : _allowances).isEmpty)
                PageCard(child: EmptyState(title: _tab == 'deductions' ? 'No deductions' : 'No allowances', icon: Icons.monetization_on_rounded))
              else
                ...(_tab == 'deductions' ? _deductions : _allowances).map((r) {
                  final kind = _tab == 'deductions' ? 'deduction' : 'allowance';
                  final type = r['deductionType'] ?? r['deduction_type'] ?? r['allowanceType'] ?? r['allowance_type'] ?? r['type'] ?? kind;
                  final name = r['staffName'] ?? r['staff_name'] ?? r['staffId'] ?? r['staff_id'] ?? 'Staff';
                  final amount = r['amount'] ?? r['totalAmount'] ?? r['total_amount'];
                  final month = r['ethiopianMonth'] ?? r['ethiopian_month'] ?? r['month'];
                  final year = r['ethiopianYear'] ?? r['ethiopian_year'] ?? r['year'];
                  return PageCard(
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              T(name.toString(), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: text)),
                              T('${prettyKey(type.toString())}${month != null ? ' · ${monthName(month)} ${year ?? ''}' : ''}${r['isRecurring'] == true || r['is_recurring'] == true ? ' · Recurring' : ''}', style: TextStyle(fontSize: 10.8, color: muted)),
                            ],
                          ),
                        ),
                        T('${fmtNum(amount)} Birr', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w900, color: _tab == 'deductions' ? _red : _green)),
                        IconButton(onPressed: () => _deleteItem(kind, r['id']), icon: const Icon(Icons.delete_outline_rounded, color: _red, size: 20)),
                      ],
                    ),
                  );
                }),
            ],
          ],
        ],
      ),
    );
  }

  Widget _tabChip(String key, String label, bool dark, Color text) {
    final selected = _tab == key;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: T(label, style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w700, color: selected ? Colors.white : text)),
        selected: selected,
        onSelected: (_) => setState(() => _tab = key),
        selectedColor: AppColors.primary,
        backgroundColor: AppColors.card(dark),
        side: BorderSide(color: selected ? AppColors.primary : AppColors.line(dark)),
        showCheckmark: false,
      ),
    );
  }
}

class _SalaryFormSheet extends StatefulWidget {
  const _SalaryFormSheet({required this.branch, required this.staff, this.existing});
  final String branch;
  final List<Map<String, dynamic>> staff;
  final Map<String, dynamic>? existing;

  @override
  State<_SalaryFormSheet> createState() => _SalaryFormSheetState();
}

class _SalaryFormSheetState extends State<_SalaryFormSheet> {
  Map<String, dynamic>? _staff;
  late final TextEditingController _base;
  late final TextEditingController _bank;
  late final TextEditingController _account;
  late final TextEditingController _from;
  late final TextEditingController _taxValue;
  bool _taxEnabled = false;
  String _taxType = 'FIXED';
  bool _saving = false;
  String? _error;

  bool get _isEdit => widget.existing != null;

  String _v(Map<String, dynamic> m, List<String> keys, [String fallback = '']) {
    for (final k in keys) {
      if (m[k] != null && m[k].toString().isNotEmpty) return m[k].toString();
    }
    return fallback;
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing ?? <String, dynamic>{};
    final today = DateTime.now().toIso8601String().split('T').first;
    _base = TextEditingController(text: _v(e, ['baseSalary', 'base_salary', 'salary', 'amount']));
    _bank = TextEditingController(text: _v(e, ['bankName', 'bank_name']));
    _account = TextEditingController(text: _v(e, ['bankAccountNumber', 'bank_account_number', 'accountNumber', 'account_number', 'accountName', 'account_name']));
    _from = TextEditingController(text: _v(e, ['effectiveFrom', 'effective_from'], today).split('T').first);
    _taxEnabled = e['taxEnabled'] == true || e['tax_enabled'] == true;
    final tt = _v(e, ['taxType', 'tax_type'], 'FIXED').toUpperCase();
    _taxType = tt == 'PERCENT' ? 'PERCENT' : 'FIXED';
    _taxValue = TextEditingController(text: _v(e, ['taxValue', 'tax_value']));
  }

  @override
  void dispose() {
    _base.dispose(); _bank.dispose(); _account.dispose(); _from.dispose(); _taxValue.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (!_isEdit && _staff == null) { setState(() => _error = tr('Select a staff member')); return; }
    final account = _account.text.trim();
    if (account.isEmpty) { setState(() => _error = tr('Please enter an account number')); return; }
    final base = double.tryParse(_base.text.trim());
    if (base == null || base <= 0) { setState(() => _error = tr('Enter a valid base salary')); return; }
    final from = _from.text.trim();
    if (from.isEmpty) { setState(() => _error = tr('Enter effective from date (YYYY-MM-DD)')); return; }
    final taxVal = double.tryParse(_taxValue.text.trim()) ?? 0;
    setState(() { _saving = true; _error = null; });
    final ApiResult res;
    if (_isEdit) {
      final e = widget.existing!;
      final sName = _v(e, ['staffName', 'staff_name', 'name'], 'Staff');
      final sType = _v(e, ['staffType', 'staff_type']);
      final sId = _v(e, ['staffId', 'staff_id']);
      res = await Api.putJson('/hr/salary/update-complete/${e['id']}', {
        'staffId': sId,
        'staffName': sName,
        'staffType': sType,
        'accountName': account,
        'baseSalary': base,
        'effectiveFrom': from,
        'bankName': _bank.text.trim(),
        'bankAccountNumber': account,
        'taxEnabled': _taxEnabled,
        'taxType': _taxType,
        'taxValue': _taxEnabled ? taxVal : 0,
        'paidMonths': e['paidMonths'] ?? e['paid_months'],
      }, branch: widget.branch);
    } else {
      final st = _staff!;
      final staffId = _v(st, ['global_staff_id', 'id', 'username']);
      final staffName = _v(st, ['name', 'full_name', 'fullName', 'username', 'id'], 'Staff');
      final staffType = _v(st, ['staff_type', 'staffType', 'role']);
      res = await Api.postJson('/hr/salary/add-complete', {
        'staffId': staffId,
        'staffName': staffName,
        'staffType': staffType,
        'accountName': account,
        'baseSalary': base,
        'effectiveFrom': from,
        'bankName': _bank.text.trim(),
        'bankAccountNumber': account,
        'taxEnabled': _taxEnabled,
        'taxType': _taxType,
        'taxValue': _taxEnabled ? taxVal : 0,
        'paidMonths': null,
      }, widget.branch);
    }
    if (!mounted) return;
    if (res.ok) {
      if (res.offlineQueued) {
        showSnack(context, 'Saved offline - it will sync automatically when the connection returns.');
      }
      Navigator.of(context).pop(true);
    } else {
      setState(() { _saving = false; _error = errorText(res, _isEdit ? 'Could not update salary' : 'Could not add salary'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final existing = widget.existing;
    final staffName = _isEdit
        ? _v(existing!, ['staffName', 'staff_name', 'name', 'staffId', 'staff_id'], 'Staff')
        : (_staff == null ? '' : _v(_staff!, ['name', 'full_name', 'fullName', 'username', 'id'], 'Staff'));
    final staffType = _isEdit
        ? _v(existing!, ['staffType', 'staff_type'])
        : (_staff == null ? '' : _v(_staff!, ['staff_type', 'staffType', 'role']));
    return Container(
      margin: const EdgeInsets.only(top: 32),
      padding: EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(color: AppColors.card(dark), borderRadius: const BorderRadius.vertical(top: Radius.circular(22))),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: Container(width: 38, height: 4, margin: const EdgeInsets.only(bottom: 10), decoration: BoxDecoration(color: AppColors.line(dark), borderRadius: BorderRadius.circular(99)))),
              T(_isEdit ? 'Edit Salary' : 'Add Salary', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text)),
              const SizedBox(height: 12),
              if (_isEdit)
                Container(
                  padding: const EdgeInsets.all(10),
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(color: AppColors.scaffold(dark), borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.line(dark))),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    T('Staff member', style: TextStyle(fontSize: 10.5, color: muted)),
                    const SizedBox(height: 2),
                    Text(staffType.isEmpty ? staffName : '$staffName - $staffType', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: text)),
                  ]),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: DropdownButtonFormField<String>(
                    initialValue: _staff == null ? null : (widget.staff.indexOf(_staff!)).toString(),
                    isExpanded: true,
                    decoration: InputDecoration(labelText: tr('Staff member'), prefixIcon: const Icon(Icons.person_rounded)),
                    items: List.generate(widget.staff.length, (i) {
                      final s = widget.staff[i];
                      final nm = _v(s, ['name', 'full_name', 'fullName', 'username', 'id'], 'Staff');
                      final tp = _v(s, ['staff_type', 'staffType', 'role']);
                      return DropdownMenuItem<String>(value: i.toString(), child: Text(tp.isEmpty ? nm : '$nm - $tp', overflow: TextOverflow.ellipsis));
                    }),
                    onChanged: (v) => setState(() => _staff = v == null ? null : widget.staff[int.tryParse(v) ?? 0]),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(9),
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(9)),
                  child: T('You can add a new salary for a staff member even if they already have an old salary. The new salary is added on top; delete the old one separately if needed.', style: TextStyle(fontSize: 10.8, color: muted, height: 1.35)),
                ),
              ],
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(controller: _base, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: tr('Base Salary (Birr) *'), prefixIcon: const Icon(Icons.payments_rounded))),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(controller: _account, decoration: InputDecoration(labelText: tr('Account Number *'), hintText: 'e.g. 10000002', prefixIcon: const Icon(Icons.numbers_rounded))),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(controller: _bank, decoration: InputDecoration(labelText: tr('Bank Name (optional)'), prefixIcon: const Icon(Icons.account_balance_rounded))),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: TextField(controller: _from, decoration: InputDecoration(labelText: tr('Effective From'), hintText: 'YYYY-MM-DD', prefixIcon: const Icon(Icons.event_rounded))),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: T('Apply tax (optional)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                value: _taxEnabled,
                onChanged: (v) => setState(() => _taxEnabled = v),
              ),
              if (_taxEnabled)
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _taxType,
                        decoration: InputDecoration(labelText: tr('Tax Type'), isDense: true),
                        items: [
                          DropdownMenuItem(value: 'FIXED', child: T('Fixed Amount')),
                          DropdownMenuItem(value: 'PERCENT', child: T('Percent (%)')),
                        ],
                        onChanged: (v) => setState(() => _taxType = v ?? 'FIXED'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _taxValue,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(labelText: _taxType == 'PERCENT' ? tr('Tax Percent (%)') : tr('Tax Amount (Birr)'), isDense: true),
                      ),
                    ),
                  ],
                ),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 8, bottom: 4), child: T(_error!, style: const TextStyle(color: _red, fontSize: 12, fontWeight: FontWeight.w700))),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: OutlinedButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: const T('Cancel'))),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 46,
                      child: FilledButton.icon(
                        onPressed: _saving ? null : _submit,
                        style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                        icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.save_rounded, size: 19),
                        label: T(_saving ? 'Saving...' : (_isEdit ? 'Update Salary' : 'Add Salary'), style: const TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddSalaryItemSheet extends StatefulWidget {
  const _AddSalaryItemSheet({required this.branch, required this.kind, required this.staff});
  final String branch;
  final String kind;
  final List<Map<String, dynamic>> staff;
  @override
  State<_AddSalaryItemSheet> createState() => _AddSalaryItemSheetState();
}

class _AddSalaryItemSheetState extends State<_AddSalaryItemSheet> {
  Map<String, dynamic>? _staff;
  final _type = TextEditingController();
  final _amount = TextEditingController();
  late int _month;
  late int _year;
  bool _recurring = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final now = currentEthiopianDate();
    _month = now.month;
    _year = now.year;
    _type.text = widget.kind == 'deduction' ? 'Tax' : 'Housing';
  }

  @override
  void dispose() { _type.dispose(); _amount.dispose(); super.dispose(); }

  Future<void> _submit() async {
    if (_staff == null) { setState(() => _error = 'Select a staff member'); return; }
    if (_type.text.trim().isEmpty) { setState(() => _error = 'Enter type'); return; }
    final amt = double.tryParse(_amount.text.trim());
    if (amt == null || amt <= 0) { setState(() => _error = 'Enter a valid amount'); return; }
    setState(() { _saving = true; _error = null; });
    final staffId = _staff!['global_staff_id'] ?? _staff!['id'];
    final staffName = _staff!['name'] ?? _staff!['full_name'] ?? _staff!['fullName'] ?? '';
    final Map<String, dynamic> body = widget.kind == 'deduction'
        ? {
            'staffId': staffId,
            'staffName': staffName,
            'deductionType': _type.text.trim(),
            'amount': amt,
            'ethiopianMonth': _month,
            'ethiopianYear': _year,
            'isRecurring': _recurring,
          }
        : {
            'staffId': staffId,
            'staffName': staffName,
            'allowanceType': _type.text.trim(),
            'amount': amt,
            'ethiopianMonth': _month,
            'ethiopianYear': _year,
            'isRecurring': _recurring,
          };
    final path = widget.kind == 'deduction' ? '/hr/salary/deductions' : '/hr/salary/allowances';
    final res = await Api.postJson(path, body, widget.branch);
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() { _saving = false; _error = errorText(res, 'Could not save'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final isDed = widget.kind == 'deduction';
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        margin: const EdgeInsets.all(10),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
        decoration: BoxDecoration(color: AppColors.card(dark), borderRadius: BorderRadius.circular(22), border: Border.all(color: AppColors.line(dark))),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(child: Container(width: 38, height: 4, margin: const EdgeInsets.only(bottom: 12), decoration: BoxDecoration(color: AppColors.line(dark), borderRadius: BorderRadius.circular(99)))),
                T(isDed ? 'Add Staff Deduction' : 'Add Staff Allowance', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text)),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: _staff == null ? null : toInt(_staff!['global_staff_id'] ?? _staff!['id']),
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('Staff member'), prefixIcon: Icon(Icons.person_rounded)),
                  items: widget.staff.map((s) => DropdownMenuItem<int>(
                        value: toInt(s['global_staff_id'] ?? s['id']),
                        child: T('${s['name'] ?? s['full_name'] ?? 'Staff'} · ${s['role'] ?? s['staff_type'] ?? ''}', overflow: TextOverflow.ellipsis),
                      )).toList(),
                  onChanged: (v) => setState(() { _staff = widget.staff.where((s) => toInt(s['global_staff_id'] ?? s['id']) == v).cast<Map<String, dynamic>?>().firstOrNull; }),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _type, decoration: InputDecoration(labelText: isDed ? 'Deduction type' : 'Allowance type'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: tr('Amount (Birr)')))),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: DropdownButtonFormField<int>(initialValue: _month, decoration: InputDecoration(labelText: tr('Ethiopian month')), items: List.generate(13, (i) => DropdownMenuItem(value: i + 1, child: T(ethiopianMonths[i]))), onChanged: (v) => setState(() => _month = v ?? _month))),
                    const SizedBox(width: 8),
                    Expanded(child: TextFormField(initialValue: _year.toString(), keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Ethiopian year')), onChanged: (v) => _year = int.tryParse(v) ?? _year)),
                  ],
                ),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: const T('Recurring every month', style: TextStyle(fontSize: 12.5)), value: _recurring, onChanged: (v) => setState(() => _recurring = v)),
                if (_error != null) T(_error!, style: const TextStyle(color: _red, fontSize: 12)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: OutlinedButton(onPressed: _saving ? null : () => Navigator.of(context).pop(false), child: const T('Cancel'))),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: SizedBox(
                        height: 46,
                        child: FilledButton.icon(
                          onPressed: _saving ? null : _submit,
                          style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                          icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.save_rounded, size: 19),
                          label: T(_saving ? 'Saving...' : 'Save', style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ===========================================================================
// HR Attendance
// ===========================================================================
class HrAttendanceNative extends StatefulWidget {
  const HrAttendanceNative({super.key, required this.branch});
  final String branch;
  @override
  State<HrAttendanceNative> createState() => _HrAttendanceNativeState();
}

class _HrAttendanceNativeState extends State<HrAttendanceNative> {
  bool _loading = true;
  String? _error;
  String _tab = 'summary';
  List<Map<String, dynamic>> _summary = [];
  List<Map<String, dynamic>> _records = [];
  late int _ethMonth;
  late int _ethYear;

  @override
  void initState() {
    super.initState();
    final now = currentEthiopianDate();
    _ethMonth = now.month;
    _ethYear = now.year;
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final results = await Future.wait([
      Api.getBranchJson('/hr/attendance/summary', widget.branch),
      Api.getBranchJson('/hr/attendance/ethiopian-month', widget.branch, params: {'ethMonth': '$_ethMonth', 'ethYear': '$_ethYear'}),
    ]);
    if (!mounted) return;
    if (results[0].status == 200 || results[1].status == 200) {
      setState(() {
        _summary = results[0].status == 200 ? extractList(results[0].body, preferKeys: const ['data']) : [];
        _records = results[1].status == 200 ? extractList(results[1].body, preferKeys: const ['data']) : [];
        _loading = false;
      });
    } else {
      setState(() { _loading = false; _error = errorText(results[0], 'Could not load attendance'); });
    }
  }

  double _sumField(String key) => _summary.fold<double>(0, (s, r) => s + toNum(r[key]));

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Attendance', subtitle: 'Branch: ${widget.branch} · Staff attendance summary and monthly records', icon: Icons.access_time_filled_rounded),
          Row(
            children: [
              Expanded(child: StatPill(label: 'Staff', value: fmtNum(_summary.length), color: AppColors.primary)),
              const SizedBox(width: 10),
              Expanded(child: StatPill(label: 'Present Days', value: fmtNum(_sumField('present_days')), color: _green)),
              const SizedBox(width: 10),
              Expanded(child: StatPill(label: 'Absent Days', value: fmtNum(_sumField('absent_days')), color: _red)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              ChoiceChip(label: T('Summary (${_summary.length})', style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w700, color: _tab == 'summary' ? Colors.white : text)), selected: _tab == 'summary', onSelected: (_) => setState(() => _tab = 'summary'), selectedColor: AppColors.primary, showCheckmark: false),
              const SizedBox(width: 7),
              ChoiceChip(label: T('Month records (${_records.length})', style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w700, color: _tab == 'month' ? Colors.white : text)), selected: _tab == 'month', onSelected: (_) => setState(() => _tab = 'month'), selectedColor: AppColors.primary, showCheckmark: false),
              const Spacer(),
              if (_tab == 'month') ...[
                IconButton(onPressed: () { setState(() { if (_ethMonth > 1) _ethMonth--; else { _ethMonth = 13; _ethYear--; } }); _load(); }, icon: const Icon(Icons.chevron_left_rounded)),
                T('${ethiopianMonths[_ethMonth - 1]} $_ethYear', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: text)),
                IconButton(onPressed: () { setState(() { if (_ethMonth < 13) _ethMonth++; else { _ethMonth = 1; _ethYear++; } }); _load(); }, icon: const Icon(Icons.chevron_right_rounded)),
              ],
            ],
          ),
          const SizedBox(height: 8),
          if (_loading)
            const PageCard(child: LoadingState())
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else if (_tab == 'summary') ...[
            if (_summary.isEmpty)
              const PageCard(child: EmptyState(title: 'No attendance summary', icon: Icons.access_time_filled_rounded))
            else
              ..._summary.map((r) {
                final present = toNum(r['present_days']);
                final absent = toNum(r['absent_days']);
                final late = toNum(r['late_days']);
                final total = toNum(r['total_days']);
                final rate = total > 0 ? (present / total) : 0.0;
                return PageCard(
                  padding: const EdgeInsets.all(13),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: T((r['staff_name'] ?? 'Staff').toString(), style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w800, color: text))),
                          BranchChip(label: '${r['staff_id'] ?? ''}'),
                        ],
                      ),
                      const SizedBox(height: 7),
                      Row(
                        children: [
                          Expanded(child: miniStat('Total Days', fmtNum(total), text, muted)),
                          Expanded(child: miniStat('Present', fmtNum(present), _green, muted)),
                          Expanded(child: miniStat('Absent', fmtNum(absent), _red, muted)),
                          Expanded(child: miniStat('Late', fmtNum(late), _orange, muted)),
                          Expanded(child: miniStat('Leave', fmtNum(r['leave_days']), _blue, muted)),
                        ],
                      ),
                      const SizedBox(height: 7),
                      ClipRRect(borderRadius: BorderRadius.circular(7), child: LinearProgressIndicator(value: rate.clamp(0.0, 1.0), minHeight: 6, backgroundColor: AppColors.line(dark), color: _green)),
                    ],
                  ),
                );
              }),
          ] else ...[
            if (_records.isEmpty)
              PageCard(child: EmptyState(title: 'No attendance records for ${ethiopianMonths[_ethMonth - 1]} $_ethYear', subtitle: 'Use arrows above to change month', icon: Icons.access_time_filled_rounded))
            else
              ..._records.map((r) {
                final status = (r['status'] ?? '').toString();
                final color = status.toUpperCase().contains('ABSENT') ? _red : (status.toUpperCase().contains('LATE') ? _orange : _green);
                return PageCard(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)),
                        child: Center(child: T('${r['ethiopian_day'] ?? '-'}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: AppColors.primary))),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            T((r['staff_name'] ?? 'Staff').toString(), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: text)),
                            T('${ethiopianMonths[(toInt(r['ethiopian_month'], _ethMonth) - 1).clamp(0, 12)]} ${r['ethiopian_day'] ?? ''} · In ${r['check_in'] ?? '-'} · Out ${r['check_out'] ?? '-'}${(r['working_hours'] ?? '').toString().isNotEmpty ? ' · ${r['working_hours']}h' : ''}', style: TextStyle(fontSize: 10.8, color: muted)),
                          ],
                        ),
                      ),
                      BranchChip(label: status.isEmpty ? '-' : status, color: color),
                    ],
                  ),
                );
              }),
          ],
        ],
      ),
    );
  }
}

// ===========================================================================
// Device Status
// ===========================================================================
class DeviceStatusNative extends StatefulWidget {
  const DeviceStatusNative({super.key, required this.branch});
  final String branch;
  @override
  State<DeviceStatusNative> createState() => _DeviceStatusNativeState();
}

class _DeviceStatusNativeState extends State<DeviceStatusNative> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _data = {};
  List<Map<String, dynamic>> _devices = [];
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final res = await Api.getBranchJson('/hr/devices/status', widget.branch);
    if (!mounted) return;
    if (res.status == 200 && res.map != null) {
      final m = res.map!;
      setState(() {
        _data = m;
        _devices = asListOfMaps(m['devices']);
        _loading = false;
      });
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not load device status'); });
    }
  }

  Future<void> _testLog() async {
    setState(() => _testing = true);
    final res = await Api.postJson('/hr/devices/test-log', {'branch': widget.branch}, widget.branch);
    if (!mounted) return;
    setState(() => _testing = false);
    if (res.ok) {
      showSnack(context, res.map?['message']?.toString() ?? 'Test log sent');
      await _load();
    } else {
      showSnack(context, errorText(res, 'Could not send test log'), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Device Status', subtitle: 'Branch: ${widget.branch} · Attendance device connection status', icon: Icons.devices_rounded),
          if (_loading)
            const PageCard(child: LoadingState())
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else ...[
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 1.6,
              children: [
                StatPill(label: 'Devices', value: fmtNum(_data['count'] ?? _devices.length), color: AppColors.primary),
                StatPill(label: 'Server Port', value: (_data['serverPort'] ?? '-').toString(), color: _blue),
                StatPill(label: 'Branch', value: (_data['branch'] ?? widget.branch).toString(), color: _green),
                StatPill(label: 'Service', value: _devices.isEmpty ? 'Standby' : 'Online', color: _devices.isEmpty ? _orange : _green),
              ],
            ),
            const SizedBox(height: 12),
            if ((_data['message'] ?? '').toString().isNotEmpty) InfoBanner(text: _data['message'].toString(), color: _orange),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _testing ? null : _testLog,
                icon: _testing ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded, size: 18),
                label: const T('Send test log', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
            const SizedBox(height: 12),
            if (_devices.isEmpty)
              const PageCard(child: EmptyState(title: 'No devices connected', subtitle: 'Attendance devices will appear here when connected', icon: Icons.devices_rounded))
            else
              ..._devices.map((d) => NativeRecordCard(item: d)),
          ],
        ],
      ),
    );
  }
}

// ===========================================================================
// Deduction Settings
// ===========================================================================
class DeductionSettingsNative extends StatefulWidget {
  const DeductionSettingsNative({super.key, required this.branch});
  final String branch;
  @override
  State<DeductionSettingsNative> createState() => _DeductionSettingsNativeState();
}

class _DeductionSettingsNativeState extends State<DeductionSettingsNative> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final res = await Api.getBranchJson('/hr/attendance/deduction-settings', widget.branch);
    if (!mounted) return;
    if (res.status == 200) {
      setState(() {
        _items = extractList(res.body, preferKeys: const ['data']);
        _loading = false;
      });
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not load deduction settings'); });
    }
  }

  Future<void> _delete(Map<String, dynamic> r) async {
    final res = await Api.deleteJson('/hr/attendance/deduction-settings/${r['id']}', branch: widget.branch);
    if (!mounted) return;
    if (res.ok) {
      showSnack(context, 'Rule deleted');
      await _load();
    } else {
      showSnack(context, errorText(res, 'Could not delete rule'), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Deduction Settings', subtitle: 'Branch: ${widget.branch} · Late / absence / half-day deduction rules', icon: Icons.tune_rounded),
          if (_loading)
            const PageCard(child: LoadingState())
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else if (_items.isEmpty)
            const PageCard(child: EmptyState(title: 'No deduction rules yet', subtitle: 'Rules configured in HR attendance settings will appear here', icon: Icons.tune_rounded))
          else
            ..._items.map((r) {
              final entries = r.entries.where((e) => e.value != null && e.value is! Map && e.value is! List).take(8).toList();
              return PageCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: T((r['name'] ?? r['deduction_type'] ?? r['type'] ?? 'Deduction Rule').toString(), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: text))),
                        IconButton(onPressed: () => _delete(r), icon: const Icon(Icons.delete_outline_rounded, color: _red, size: 20)),
                      ],
                    ),
                    ...entries.map((e) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              Expanded(child: T(prettyKey(e.key), style: TextStyle(fontSize: 11, color: muted))),
                              T(e.value is num ? fmtNum(e.value) : e.value.toString(), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: text)),
                            ],
                          ),
                        )),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}

// ===========================================================================
// Time Settings
// ===========================================================================
class TimeSettingsNative extends StatefulWidget {
  const TimeSettingsNative({super.key, required this.branch});
  final String branch;
  @override
  State<TimeSettingsNative> createState() => _TimeSettingsNativeState();
}

class _TimeSettingsNativeState extends State<TimeSettingsNative> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _data = {};
  List<Map<String, dynamic>> _shifts = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final results = await Future.wait([
      Api.getBranchJson('/hr/attendance/time-settings', widget.branch),
      Api.getBranchJson('/hr/shift-settings', widget.branch),
    ]);
    if (!mounted) return;
    if (results[0].status == 200) {
      final d = extractData(results[0].body);
      setState(() {
        _data = d is Map ? Map<String, dynamic>.from(d) : {};
        if (_data['data'] is Map) _data = Map<String, dynamic>.from(_data['data'] as Map);
        _shifts = results[1].status == 200 ? extractList(results[1].body, preferKeys: const ['data']) : [];
        _loading = false;
      });
    } else {
      setState(() { _loading = false; _error = errorText(results[0], 'Could not load time settings'); });
    }
  }

  Future<void> _editStandard() async {
    final body = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _TimeSettingsForm(initial: _data),
    );
    if (body == null || !mounted) return;
    final res = await Api.postJson('/hr/attendance/time-settings', body, widget.branch);
    if (!mounted) return;
    if (res.ok) {
      showSnack(context, res.offlineQueued ? 'Saved offline — it will sync automatically when the connection returns.' : 'Time settings saved successfully.');
      await _load();
    } else {
      showSnack(context, errorText(res, 'Could not save time settings'), error: true);
    }
  }

  Future<void> _editShift(Map<String, dynamic> s) async {
    final shiftName = (s['shift_name'] ?? '').toString();
    if (shiftName.isEmpty) return;
    final body = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ShiftSettingsForm(shift: s),
    );
    if (body == null || !mounted) return;
    final res = await Api.putJson('/hr/shift-settings/${Uri.encodeComponent(shiftName)}', body, branch: widget.branch);
    if (!mounted) return;
    if (res.ok) {
      showSnack(context, res.offlineQueued ? 'Saved offline — it will sync automatically when the connection returns.' : 'Shift settings updated.');
      await _load();
    } else {
      showSnack(context, errorText(res, 'Could not update shift settings'), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Time Settings', subtitle: 'Branch: ${widget.branch} · Work time, grace period and shifts', icon: Icons.timer_rounded),
          if (_loading)
            const PageCard(child: LoadingState())
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else ...[
            PageCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: T('Standard Attendance Settings', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text))),
                      TextButton.icon(
                        onPressed: _editStandard,
                        icon: const Icon(Icons.edit_rounded, size: 16),
                        label: T('Edit', style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(child: miniStat('Check In', (_data['standard_check_in'] ?? '-').toString(), _green, muted)),
                      Expanded(child: miniStat('Late After', (_data['late_threshold'] ?? '-').toString(), _orange, muted)),
                      Expanded(child: miniStat('Check Out', (_data['standard_check_out'] ?? '-').toString(), _red, muted)),
                    ],
                  ),
                  const SizedBox(height: 9),
                  Row(
                    children: [
                      Expanded(child: miniStat('Min Work Hours', (_data['minimum_work_hours'] ?? '-').toString(), text, muted)),
                      Expanded(child: miniStat('Half Day', (_data['half_day_threshold'] ?? '-').toString(), text, muted)),
                      Expanded(child: miniStat('Grace (min)', (_data['grace_period_minutes'] ?? '-').toString(), text, muted)),
                    ],
                  ),
                  const SizedBox(height: 9),
                  Row(
                    children: [
                      Expanded(child: miniStat('Max Checkout (h)', (_data['max_checkout_hours'] ?? '-').toString(), text, muted)),
                      Expanded(child: miniStat('Absent After', (_data['absent_threshold_time'] ?? '-').toString(), _red, muted)),
                      Expanded(child: miniStat('Weekend', _data['weekend_days'] is List && (_data['weekend_days'] as List).isNotEmpty ? (_data['weekend_days'] as List).join(', ') : 'None', text, muted)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            T('Shifts (${_shifts.length})', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: text)),
            const SizedBox(height: 8),
            if (_shifts.isEmpty)
              const PageCard(child: EmptyState(title: 'No shift settings', icon: Icons.timer_rounded))
            else
              ..._shifts.map((s) => PageCard(
                    padding: const EdgeInsets.all(13),
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(child: T(prettyKey((s['shift_name'] ?? 'Shift').toString()), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: text))),
                            BranchChip(label: s['is_active'] == false ? 'INACTIVE' : 'ACTIVE', color: s['is_active'] == false ? _red : _green),
                            IconButton(
                              onPressed: () => _editShift(s),
                              tooltip: tr('Edit shift'),
                              icon: Icon(Icons.edit_rounded, size: 19, color: AppColors.primary),
                            ),
                          ],
                        ),
                        const SizedBox(height: 7),
                        Row(
                          children: [
                            Expanded(child: miniStat('Check In', (s['check_in_time'] ?? '-').toString(), _green, muted)),
                            Expanded(child: miniStat('Late After', (s['late_threshold'] ?? '-').toString(), _orange, muted)),
                            Expanded(child: miniStat('Check Out', (s['check_out_time'] ?? '-').toString(), _red, muted)),
                            Expanded(child: miniStat('Min Hours', (s['minimum_work_hours'] ?? '-').toString(), text, muted)),
                          ],
                        ),
                      ],
                    ),
                  )),
          ],
        ],
      ),
    );
  }
}

class _TimeSettingsForm extends StatefulWidget {
  const _TimeSettingsForm({required this.initial});
  final Map<String, dynamic> initial;
  @override
  State<_TimeSettingsForm> createState() => _TimeSettingsFormState();
}

class _TimeSettingsFormState extends State<_TimeSettingsForm> {
  late final Map<String, TextEditingController> _c;
  bool _connectSalary = false;

  String _str(String key, [String fallback = '']) => (widget.initial[key] ?? fallback).toString();

  @override
  void initState() {
    super.initState();
    _c = {
      'standardCheckIn': TextEditingController(text: _str('standard_check_in', '08:00')),
      'lateThreshold': TextEditingController(text: _str('late_threshold', '08:15')),
      'standardCheckOut': TextEditingController(text: _str('standard_check_out', '17:00')),
      'minimumWorkHours': TextEditingController(text: _str('minimum_work_hours', '8')),
      'halfDayThreshold': TextEditingController(text: _str('half_day_threshold', '4')),
      'gracePeriodMinutes': TextEditingController(text: _str('grace_period_minutes', '15')),
      'maxCheckoutHours': TextEditingController(text: _str('max_checkout_hours', '3')),
      'absentThresholdTime': TextEditingController(text: _str('absent_threshold_time', '15:00')),
      'weekendDays': TextEditingController(text: widget.initial['weekend_days'] is List ? (widget.initial['weekend_days'] as List).join(', ') : '0, 6'),
    };
    _connectSalary = widget.initial['connect_to_salary'] == true;
  }

  @override
  void dispose() {
    for (final c in _c.values) { c.dispose(); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget field(String key, String label, {bool number = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: TextField(
        controller: _c[key],
        keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
        decoration: InputDecoration(labelText: tr(label), isDense: true),
      ),
    );
    return Container(
      margin: const EdgeInsets.only(top: 36),
      padding: EdgeInsets.fromLTRB(16, 12, 16, 18 + MediaQuery.of(context).viewInsets.bottom),
      decoration: BoxDecoration(color: AppColors.card(dark), borderRadius: const BorderRadius.vertical(top: Radius.circular(22))),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: Container(width: 38, height: 4, margin: const EdgeInsets.only(bottom: 10), decoration: BoxDecoration(color: AppColors.line(dark), borderRadius: BorderRadius.circular(99)))),
              T('Edit Time Settings', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AppColors.text(dark))),
              const SizedBox(height: 12),
              field('standardCheckIn', 'Check In (HH:MM)'),
              field('lateThreshold', 'Late After (HH:MM)'),
              field('standardCheckOut', 'Check Out (HH:MM)'),
              field('minimumWorkHours', 'Min Work Hours', number: true),
              field('halfDayThreshold', 'Half Day Hours', number: true),
              field('gracePeriodMinutes', 'Grace Period (minutes)', number: true),
              field('maxCheckoutHours', 'Max Checkout (hours)', number: true),
              field('absentThresholdTime', 'Absent After (HH:MM)'),
              field('weekendDays', 'Weekend days (0=Sun ... 6=Sat, comma separated)'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: T('Connect attendance to salary deductions', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                value: _connectSalary,
                onChanged: (v) => setState(() => _connectSalary = v),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 46,
                child: FilledButton.icon(
                  onPressed: () {
                    final body = <String, dynamic>{
                      for (final e in _c.entries) e.key: e.value.text.trim(),
                      'weekendDays': _c['weekendDays']!.text.split(',').map((e) => int.tryParse(e.trim())).whereType<int>().toList(),
                      'connectToSalary': _connectSalary,
                    };
                    for (final k in ['minimumWorkHours', 'halfDayThreshold', 'maxCheckoutHours']) {
                      body[k] = double.tryParse((body[k] ?? '').toString()) ?? 0;
                    }
                    body['gracePeriodMinutes'] = int.tryParse((body['gracePeriodMinutes'] ?? '').toString()) ?? 15;
                    Navigator.of(context).pop(body);
                  },
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                  icon: const Icon(Icons.save_rounded, size: 18),
                  label: T('Save Time Settings', style: TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShiftSettingsForm extends StatefulWidget {
  const _ShiftSettingsForm({required this.shift});
  final Map<String, dynamic> shift;
  @override
  State<_ShiftSettingsForm> createState() => _ShiftSettingsFormState();
}

class _ShiftSettingsFormState extends State<_ShiftSettingsForm> {
  late final TextEditingController _in, _late, _out, _min, _half, _grace;

  String _v(String key, [String fallback = '']) => (widget.shift[key] ?? fallback).toString();

  @override
  void initState() {
    super.initState();
    _in = TextEditingController(text: _v('check_in_time', '07:00'));
    _late = TextEditingController(text: _v('late_threshold', '07:50'));
    _out = TextEditingController(text: _v('check_out_time', '17:00'));
    _min = TextEditingController(text: _v('minimum_work_hours', '8'));
    _half = TextEditingController(text: _v('half_day_threshold', '4'));
    _grace = TextEditingController(text: _v('grace_period_minutes', '15'));
  }

  @override
  void dispose() {
    _in.dispose(); _late.dispose(); _out.dispose(); _min.dispose(); _half.dispose(); _grace.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget f(TextEditingController c, String label, {bool number = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: TextField(controller: c, keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text, decoration: InputDecoration(labelText: tr(label), isDense: true)),
    );
    return Container(
      margin: const EdgeInsets.only(top: 60),
      padding: EdgeInsets.fromLTRB(16, 12, 16, 18 + MediaQuery.of(context).viewInsets.bottom),
      decoration: BoxDecoration(color: AppColors.card(dark), borderRadius: const BorderRadius.vertical(top: Radius.circular(22))),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: Container(width: 38, height: 4, margin: const EdgeInsets.only(bottom: 10), decoration: BoxDecoration(color: AppColors.line(dark), borderRadius: BorderRadius.circular(99)))),
              T('Edit ${prettyKey((widget.shift['shift_name'] ?? 'Shift').toString())}', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AppColors.text(dark))),
              const SizedBox(height: 12),
              f(_in, 'Check In (HH:MM)'),
              f(_late, 'Late After (HH:MM)'),
              f(_out, 'Check Out (HH:MM)'),
              f(_min, 'Min Work Hours', number: true),
              f(_half, 'Half Day Hours', number: true),
              f(_grace, 'Grace Period (minutes)', number: true),
              const SizedBox(height: 6),
              SizedBox(
                height: 46,
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(context).pop(<String, dynamic>{
                    'check_in_time': _in.text.trim(),
                    'late_threshold': _late.text.trim(),
                    'check_out_time': _out.text.trim(),
                    'minimum_work_hours': double.tryParse(_min.text.trim()) ?? 0,
                    'half_day_threshold': double.tryParse(_half.text.trim()) ?? 0,
                    'grace_period_minutes': int.tryParse(_grace.text.trim()) ?? 15,
                  }),
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                  icon: const Icon(Icons.save_rounded, size: 18),
                  label: T('Save Shift Settings', style: TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ===========================================================================
// Leave (attendance issues + leave records)
// ===========================================================================
class LeaveNative extends StatefulWidget {
  const LeaveNative({super.key, required this.branch});
  final String branch;
  @override
  State<LeaveNative> createState() => _LeaveNativeState();
}

class _LeaveNativeState extends State<LeaveNative> {
  bool _loading = true;
  String? _error;
  String _tab = 'issues';
  late int _ethMonth;
  late int _ethYear;
  List<Map<String, dynamic>> _issues = [];
  List<Map<String, dynamic>> _records = [];
  Map<String, dynamic> _stats = {};

  @override
  void initState() {
    super.initState();
    final now = currentEthiopianDate();
    _ethMonth = now.month;
    _ethYear = now.year;
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final results = await Future.wait([
      Api.getBranchJson('/hr/leave/approval-stats', widget.branch),
      Api.getBranchJson('/hr/leave/attendance-issues', widget.branch, params: {'ethMonth': '$_ethMonth', 'ethYear': '$_ethYear', 'status': 'ALL'}),
      Api.getBranchJson('/hr/leave/leave-records', widget.branch, params: {'ethMonth': '$_ethMonth', 'ethYear': '$_ethYear'}),
    ]);
    if (!mounted) return;
    if (results[0].status == 200 || results[1].status == 200 || results[2].status == 200) {
      final sd = extractData(results[0].body);
      setState(() {
        _stats = sd is Map ? Map<String, dynamic>.from(sd) : {};
        _issues = results[1].status == 200 ? extractList(results[1].body, preferKeys: const ['data']) : [];
        _records = results[2].status == 200 ? extractList(results[2].body, preferKeys: const ['data']) : [];
        _loading = false;
      });
    } else {
      setState(() { _loading = false; _error = errorText(results[1], 'Could not load leave data'); });
    }
  }

  void _changeMonth(int delta) {
    setState(() {
      var m = _ethMonth + delta;
      var y = _ethYear;
      if (m < 1) { m = 13; y--; }
      if (m > 13) { m = 1; y++; }
      _ethMonth = m;
      _ethYear = y;
    });
    _load();
  }

  Future<void> _reviewIssue(Map<String, dynamic> r, bool approve) async {
    final id = (r['id'] ?? '').toString();
    if (id.isEmpty) return;
    final ctrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: T(approve ? 'Approve permission' : 'Reject permission'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(labelText: tr(approve ? 'Reason (optional)' : 'Rejection reason (optional)')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const T('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: T(approve ? 'Approve' : 'Reject'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (reason == null || !mounted) return;
    final res = await Api.postJson(
      approve ? '/hr/leave/approve-permission' : '/hr/leave/reject-permission',
      {'attendanceId': id, 'reason': reason.isEmpty ? null : reason},
      widget.branch,
    );
    if (!mounted) return;
    if (res.ok) {
      showSnack(context, res.offlineQueued ? 'Saved offline — it will sync automatically when the connection returns.' : (res.map?['message']?.toString() ?? (approve ? 'Permission approved' : 'Permission rejected')));
      await _load();
    } else {
      showSnack(context, errorText(res, 'Action failed'), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Leave', subtitle: 'Branch: ${widget.branch} · Attendance issues, permissions and leave records', icon: Icons.beach_access_rounded),
          Row(
            children: [
              Expanded(child: StatPill(label: 'Approved', value: fmtNum(_stats['approved']), color: _green)),
              const SizedBox(width: 10),
              Expanded(child: StatPill(label: 'Rejected', value: fmtNum(_stats['rejected']), color: _red)),
              const SizedBox(width: 10),
              Expanded(child: StatPill(label: 'Total', value: fmtNum(_stats['total']), color: AppColors.primary)),
            ],
          ),
          const SizedBox(height: 10),
          Card(
            margin: EdgeInsets.zero,
            color: AppColors.card(dark),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: AppColors.line(dark))),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                children: [
                  IconButton(onPressed: () => _changeMonth(-1), icon: const Icon(Icons.chevron_left_rounded)),
                  Expanded(child: Center(child: T('${ethiopianMonths[_ethMonth - 1]} $_ethYear', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: text)))),
                  IconButton(onPressed: () => _changeMonth(1), icon: const Icon(Icons.chevron_right_rounded)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              ChoiceChip(label: T('Attendance issues (${_issues.length})', style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w700, color: _tab == 'issues' ? Colors.white : text)), selected: _tab == 'issues', onSelected: (_) => setState(() => _tab = 'issues'), selectedColor: AppColors.primary, showCheckmark: false),
              const SizedBox(width: 7),
              ChoiceChip(label: T('Leave records (${_records.length})', style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w700, color: _tab == 'records' ? Colors.white : text)), selected: _tab == 'records', onSelected: (_) => setState(() => _tab = 'records'), selectedColor: AppColors.primary, showCheckmark: false),
            ],
          ),
          const SizedBox(height: 8),
          if (_loading)
            const PageCard(child: LoadingState())
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else if (_tab == 'issues')
            _issues.isEmpty
                ? PageCard(child: EmptyState(title: 'No attendance issues for ${ethiopianMonths[_ethMonth - 1]} $_ethYear', icon: Icons.beach_access_rounded))
                : Column(children: _issues.map((r) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        NativeRecordCard(item: r, titleKeys: const ['staff_name', 'staffName', 'name', 'reason', 'issue_type'], maxFields: 10),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () => _reviewIssue(r, false),
                                  style: OutlinedButton.styleFrom(foregroundColor: _red, side: BorderSide(color: _red.withValues(alpha: 0.5))),
                                  icon: const Icon(Icons.close_rounded, size: 17),
                                  label: T('Reject', style: TextStyle(fontWeight: FontWeight.w800)),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: () => _reviewIssue(r, true),
                                  style: FilledButton.styleFrom(backgroundColor: _green, foregroundColor: Colors.white),
                                  icon: const Icon(Icons.check_rounded, size: 17),
                                  label: T('Approve', style: TextStyle(fontWeight: FontWeight.w800)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    )).toList())
          else
            _records.isEmpty
                ? PageCard(child: EmptyState(title: 'No leave records for ${ethiopianMonths[_ethMonth - 1]} $_ethYear', icon: Icons.beach_access_rounded))
                : Column(children: _records.map((r) => NativeRecordCard(item: r, titleKeys: const ['staff_name', 'staffName', 'name', 'leave_type', 'leaveType'], maxFields: 10)).toList()),
        ],
      ),
    );
  }
}

// ===========================================================================
// HR Payroll System
// ===========================================================================
class HrPayrollNative extends StatefulWidget {
  const HrPayrollNative({super.key, required this.branch});
  final String branch;
  @override
  State<HrPayrollNative> createState() => _HrPayrollNativeState();
}

class _HrPayrollNativeState extends State<HrPayrollNative> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  List<Map<String, dynamic>> _history = [];
  Map<String, dynamic>? _payrollData;
  late int _ethMonth;
  late int _ethYear;
  bool _locked = false;
  String _runStatus = 'DRAFT';

  @override
  void initState() {
    super.initState();
    final now = currentEthiopianDate();
    _ethMonth = now.month;
    _ethYear = now.year;
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final res = await Api.getBranchJson('/hr/payroll/history', widget.branch);
    if (!mounted) return;
    if (res.status == 200) {
      setState(() {
        _history = extractList(res.body, preferKeys: const ['data']);
        _loading = false;
      });
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not load payroll history'); });
    }
  }

  Future<void> _generate() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    final res = await Api.postJson('/hr/payroll/generate', {'ethMonth': _ethMonth, 'ethYear': _ethYear}, widget.branch);
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.ok && res.map != null && res.map!['data'] is Map) {
      final d = Map<String, dynamic>.from(res.map!['data'] as Map);
      setState(() {
        _payrollData = d;
        _locked = d['locked'] == true;
        _runStatus = (d['status'] ?? 'DRAFT').toString();
      });
      showSnack(context, 'Payroll generated for ${ethiopianMonths[_ethMonth - 1]} $_ethYear');
    } else {
      final msg = res.status == 404 ? 'No salaries are scheduled for this month. Add salaries in Salary Management first.' : errorText(res, 'Could not generate payroll');
      showSnack(context, msg, error: true);
    }
  }

  Future<void> _done() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const T('Lock payroll month?'),
        content: const T('Lock this payroll month (Done)? After this, anything created later goes to the next month.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const T('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const T('Done (Lock)')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    final res = await Api.postJson('/hr/payroll/done', {'ethMonth': _ethMonth, 'ethYear': _ethYear}, widget.branch);
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.ok) {
      showSnack(context, res.map?['message']?.toString() ?? 'Payroll locked');
      await _generate();
      await _load();
    } else {
      showSnack(context, errorText(res, 'Could not lock payroll'), error: true);
    }
  }

  Future<void> _unlock() async {
    final ctrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const T('Unlock payroll month'),
        content: TextField(controller: ctrl, autofocus: true, decoration: InputDecoration(labelText: tr('Reason for unlocking'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const T('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const T('Unlock')),
        ],
      ),
    );
    ctrl.dispose();
    if (reason == null) return;
    setState(() => _busy = true);
    final res = await Api.postJson('/hr/payroll/unlock', {'ethMonth': _ethMonth, 'ethYear': _ethYear, 'reason': reason}, widget.branch);
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.ok) {
      showSnack(context, res.map?['message']?.toString() ?? 'Payroll unlocked');
      await _generate();
      await _load();
    } else {
      showSnack(context, errorText(res, 'Could not unlock payroll'), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final p = _payrollData;
    final rows = p == null ? <Map<String, dynamic>>[] : asListOfMaps(p['payroll']);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Payroll System', subtitle: 'Branch: ${widget.branch} · Generate monthly payroll from salary data', icon: Icons.account_balance_wallet_rounded),
          PageCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                T('Payroll Period', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: text)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: DropdownButtonFormField<int>(
                        initialValue: _ethMonth,
                        isDense: true,
                        decoration: InputDecoration(labelText: tr('Ethiopian month'), contentPadding: EdgeInsets.symmetric(horizontal: 9, vertical: 8)),
                        items: List.generate(13, (i) => DropdownMenuItem(value: i + 1, child: T(ethiopianMonths[i], style: const TextStyle(fontSize: 12)))),
                        onChanged: (v) => setState(() => _ethMonth = v ?? _ethMonth),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        key: ValueKey('pyear-$_ethYear'),
                        initialValue: _ethYear.toString(),
                        keyboardType: TextInputType.number,
                        style: const TextStyle(fontSize: 12.5),
                        decoration: InputDecoration(labelText: tr('Year'), contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                        onChanged: (v) => _ethYear = int.tryParse(v) ?? _ethYear,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _generate,
                    style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                    icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.play_arrow_rounded, size: 20),
                    label: T(_busy ? 'Working...' : 'Generate Payroll', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
          ),
          if (_busy) const Padding(padding: EdgeInsets.only(bottom: 8), child: LinearProgressIndicator(minHeight: 3)),
          if (p != null) ...[
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 1.55,
              children: [
                StatPill(label: 'Period', value: '${ethiopianMonths[(toInt(p['month'], _ethMonth) - 1).clamp(0, 12)]} ${p['year'] ?? _ethYear}', color: AppColors.primary, sub: _locked ? 'LOCKED ($_runStatus)' : 'DRAFT'),
                StatPill(label: 'Staff Count', value: fmtNum(p['staff_count']), color: _blue),
                StatPill(label: 'Total Gross', value: fmtNum(p['total_gross']), color: _green, sub: 'Birr'),
                StatPill(label: 'Total Net Salary', value: fmtNum(p['total_net']), color: _green, sub: 'Deductions ${fmtNum(p['total_deductions'])}'),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                if (_locked)
                  Expanded(child: OutlinedButton.icon(onPressed: _busy ? null : _unlock, icon: const Icon(Icons.lock_open_rounded, size: 18), label: const T('Unlock Month', style: TextStyle(fontWeight: FontWeight.w700))))
                else
                  Expanded(child: FilledButton.icon(onPressed: _busy ? null : _done, style: FilledButton.styleFrom(backgroundColor: _green, foregroundColor: Colors.white), icon: const Icon(Icons.lock_rounded, size: 18), label: const T('Done (Lock Month)', style: TextStyle(fontWeight: FontWeight.w800)))),
              ],
            ),
            const SizedBox(height: 12),
            T('Payroll Details (${rows.length})', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: text)),
            const SizedBox(height: 8),
            if (rows.isEmpty)
              const PageCard(child: EmptyState(title: 'No payroll rows', icon: Icons.account_balance_wallet_rounded))
            else
              ...rows.map((r) {
                final breakdown = r['deductions_breakdown'];
                final breakdownText = breakdown is List
                    ? breakdown.whereType<Map>().map((b) => '${b['deduction_type'] ?? b['type'] ?? ''}: ${fmtNum(b['total_amount'] ?? b['amount'])}').join(' · ')
                    : '';
                return PageCard(
                  padding: const EdgeInsets.all(13),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: T((r['staff_name'] ?? 'Staff').toString(), style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w900, color: text))),
                          BranchChip(label: (r['staff_type'] ?? 'Staff').toString()),
                        ],
                      ),
                      const SizedBox(height: 3),
                      T('Account ${r['account_number'] ?? '-'}', style: TextStyle(fontSize: 10.5, color: muted)),
                      const SizedBox(height: 7),
                      Row(
                        children: [
                          Expanded(child: miniStat('Base', fmtNum(r['base_salary']), text, muted)),
                          Expanded(child: miniStat('Allowances', fmtNum(r['total_allowances']), _green, muted)),
                          Expanded(child: miniStat('Gross', fmtNum(r['gross_salary']), text, muted)),
                          Expanded(child: miniStat('Deductions', fmtNum(r['total_deductions']), _red, muted)),
                          Expanded(child: miniStat('Net', fmtNum(r['net_salary']), AppColors.primary, muted)),
                        ],
                      ),
                      if (breakdownText.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        T(breakdownText, style: TextStyle(fontSize: 10.3, color: muted)),
                      ],
                    ],
                  ),
                );
              }),
            const SizedBox(height: 8),
          ],
          T('Payroll History', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: text)),
          const SizedBox(height: 8),
          if (_loading)
            const PageCard(child: LoadingState())
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else if (_history.isEmpty)
            const PageCard(child: EmptyState(title: 'No locked payroll history', subtitle: 'Locked months will appear here', icon: Icons.history_rounded))
          else
            ..._history.map((h) => PageCard(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      CircleAvatar(radius: 18, backgroundColor: (h['locked'] == true ? _green : _orange).withValues(alpha: 0.12), child: Icon(h['locked'] == true ? Icons.lock_rounded : Icons.lock_open_rounded, size: 18, color: h['locked'] == true ? _green : _orange)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            T('${monthName(h['ethiopian_month'])} ${h['ethiopian_year']}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: text)),
                            T('${h['status'] ?? 'DRAFT'} · Net ${fmtNum(h['total_net'])} Birr · Gross ${fmtNum(h['total_gross'])} · By ${h['done_by'] ?? '-'}', style: TextStyle(fontSize: 10.8, color: muted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                )),
        ],
      ),
    );
  }
}

// ===========================================================================
// HR Reports
// ===========================================================================
class HrReportsNative extends StatefulWidget {
  const HrReportsNative({super.key, required this.branch});
  final String branch;
  @override
  State<HrReportsNative> createState() => _HrReportsNativeState();
}

class _HrReportsNativeState extends State<HrReportsNative> {
  static const reports = [
    ['staff-summary', 'Staff Summary', 'Complete staff list with departments and roles'],
    ['attendance-report', 'Attendance Report', 'Staff attendance analysis and trends'],
    ['leave-report', 'Leave Report', 'Leave balance and utilization analysis'],
    ['payroll-report', 'Payroll Report', 'Payroll summary and cost analysis'],
    ['performance-report', 'Performance Report', 'Performance ratings and trends'],
    ['training-report', 'Training Report', 'Training participation and completion'],
    ['recruitment-report', 'Recruitment Report', 'Hiring pipeline and time-to-hire'],
    ['turnover-report', 'Turnover Report', 'Staff turnover and retention analysis'],
    ['payroll-detail', 'Payroll Detail (month)', 'Per staff base, allowances, deductions, net, credit, tips'],
    ['tips-credits', 'Tips & Credit', 'Tips by month, credits and repayments'],
    ['stopped-staff', 'Stopped Staff', 'Staff excluded from future payroll'],
  ];
  String _selected = 'staff-summary';
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _summary = {};
  List<String> _columns = [];
  List<Map<String, dynamic>> _rows = [];
  late int _ethMonth;
  late int _ethYear;

  @override
  void initState() {
    super.initState();
    final now = currentEthiopianDate();
    _ethMonth = now.month;
    _ethYear = now.year;
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final y = DateTime.now().year;
    final res = await Api.getBranchJson('/hr/reports/$_selected', widget.branch, params: {
      'startDate': '$y-01-01',
      'endDate': '${y + 1}-12-31',
      'ethMonth': '$_ethMonth',
      'ethYear': '$_ethYear',
    });
    if (!mounted) return;
    if (res.status == 200 && res.data != null) {
      final d = res.data!;
      setState(() {
        _summary = asMap(d['summary']);
        _columns = (d['columns'] is List) ? (d['columns'] as List).map((e) => e.toString()).toList() : [];
        _rows = asListOfMaps(d['rows']);
        _loading = false;
      });
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not generate report'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final selectedMeta = reports.firstWhere((r) => r[0] == _selected);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'HR Reports', subtitle: 'Branch: ${widget.branch} · ${selectedMeta[1]}', icon: Icons.assessment_rounded),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: reports.map((r) {
                final sel = _selected == r[0];
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: T(r[1], style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: sel ? Colors.white : text)),
                    selected: sel,
                    onSelected: (_) { setState(() => _selected = r[0]); _load(); },
                    selectedColor: AppColors.primary,
                    backgroundColor: AppColors.card(dark),
                    side: BorderSide(color: sel ? AppColors.primary : AppColors.line(dark)),
                    showCheckmark: false,
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 8),
          T(selectedMeta[2], style: TextStyle(fontSize: 11.5, color: muted)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  initialValue: _ethMonth,
                  isDense: true,
                  decoration: InputDecoration(labelText: tr('Ethiopian month'), contentPadding: EdgeInsets.symmetric(horizontal: 9, vertical: 8)),
                  items: List.generate(13, (i) => DropdownMenuItem(value: i + 1, child: T(ethiopianMonths[i], style: const TextStyle(fontSize: 11.5)))),
                  onChanged: (v) { if (v != null) { setState(() => _ethMonth = v); _load(); } },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  key: ValueKey('hryear-$_ethYear'),
                  initialValue: _ethYear.toString(),
                  keyboardType: TextInputType.number,
                  style: const TextStyle(fontSize: 12.5),
                  decoration: InputDecoration(labelText: tr('Year'), contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                  onFieldSubmitted: (v) { final y = int.tryParse(v.trim()); if (y != null) { setState(() => _ethYear = y); _load(); } },
                ),
              ),
              IconButton(onPressed: _load, icon: Icon(Icons.refresh_rounded, color: AppColors.primary)),
            ],
          ),
          const SizedBox(height: 10),
          if (_loading)
            const PageCard(child: LoadingState(message: 'Generating report...'))
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else ...[
            if (_summary.isNotEmpty) KeyValueCard(data: _summary, title: 'Summary'),
            const SizedBox(height: 8),
            T('Rows (${_rows.length})', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: text)),
            const SizedBox(height: 8),
            if (_rows.isEmpty)
              const PageCard(child: EmptyState(title: 'No report rows', subtitle: 'No data for the selected period', icon: Icons.assessment_rounded))
            else
              ..._rows.map((row) {
                final cols = _columns.isNotEmpty ? _columns : row.keys.where((k) => row[k] != null && row[k] != '').toList();
                return PageCard(
                  padding: const EdgeInsets.all(13),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: cols.map((c) {
                      final v = row[c];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2.5),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: T(c, style: TextStyle(fontSize: 11, color: muted))),
                            const SizedBox(width: 8),
                            Flexible(child: T(v is num ? fmtNum(v) : (v ?? '-').toString(), textAlign: TextAlign.right, style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: text))),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                );
              }),
          ],
        ],
      ),
    );
  }
}
