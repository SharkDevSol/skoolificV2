import 'dart:convert';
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
// Payment Settings (all web tabs with live actions)
// ===========================================================================
class PaymentSettingsNative extends StatefulWidget {
  const PaymentSettingsNative({super.key, required this.branch});
  final String branch;
  @override
  State<PaymentSettingsNative> createState() => _PaymentSettingsNativeState();
}

class _PaymentSettingsNativeState extends State<PaymentSettingsNative> {
  static const tabs = [
    ['classes', 'Class Fees', Icons.class_rounded],
    ['late', 'Late Fees', Icons.timer_rounded],
    ['specific', 'Specific Payment', Icons.tune_rounded],
    ['months', 'Months', Icons.calendar_month_rounded],
    ['without', 'Without Registration', Icons.badge_rounded],
    ['invoices', 'Invoices', Icons.receipt_long_rounded],
    ['sms', 'Re-SMS', Icons.sms_rounded],
    ['general', 'General', Icons.settings_rounded],
  ];

  String _tab = 'classes';
  bool _loading = false;
  String? _error;

  List<String> _classes = [];
  List<Map<String, dynamic>> _feeStructures = [];
  List<Map<String, dynamic>> _lateRules = [];
  List<Map<String, dynamic>> _specific = [];
  String? _defaultIncomeAccount;

  // Months tab
  String? _monthsClass;
  List<Map<String, dynamic>> _monthsStudents = [];
  String? _monthsStudentKey;
  List<int> _hiddenMonths = [];
  final Set<int> _monthsSelected = {};
  bool _monthsBusy = false;

  // Without registration tab
  String? _withoutClass;
  List<Map<String, dynamic>> _withoutStudents = [];
  final Set<String> _withoutSelected = {};
  bool _withoutBusy = false;

  // Invoices tab
  List<Map<String, dynamic>> _paidInvoices = [];
  final Set<String> _invSelected = {};
  String _invSearch = '';
  String _invClass = '';
  bool _invBusy = false;

  // SMS tab
  List<Map<String, dynamic>> _smsRows = [];
  final Set<String> _smsSelected = {};
  String _smsSearch = '';
  String _smsClass = '';
  bool _smsBusy = false;

  @override
  void initState() {
    super.initState();
    _loadBase();
  }

  Future<void> _loadBase() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final results = await Future.wait([
      Api.getBranchJson('/finance/classes', widget.branch),
      Api.getBranchJson('/finance/accounts/tree', widget.branch),
    ]);
    if (!mounted) return;
    final clsList = <String>[];
    if (results[0].status == 200) {
      final d = extractData(results[0].body);
      final raw = d is List ? d : (d is Map ? (d['data'] as List? ?? []) : []);
      for (final e in raw.whereType<Map>()) {
        final n = (e['name'] ?? e['className'] ?? e['value'] ?? '').toString();
        if (n.isNotEmpty) clsList.add(n);
      }
    }
    String? incomeId;
    if (results[1].status == 200) {
      final list = extractList(results[1].body);
      final flat = <Map<String, dynamic>>[];
      void walk(dynamic node) {
        if (node is List) {
          for (final n in node) {
            walk(n);
          }
        } else if (node is Map) {
          final m = Map<String, dynamic>.from(node);
          flat.add(m);
          if (m['children'] is List) walk(m['children']);
        }
      }
      walk(extractData(results[1].body));
      for (final a in flat.isNotEmpty ? flat : list) {
        final t = (a['type'] ?? a['accountType'] ?? '').toString().toUpperCase();
        if (t == 'INCOME') {
          incomeId = (a['id'] ?? '').toString();
          break;
        }
      }
    }
    setState(() {
      _classes = clsList;
      _defaultIncomeAccount = incomeId;
      _loading = false;
      _error = (results[0].status == 200) ? null : errorText(results[0], 'Could not load classes');
    });
    await _loadTab();
  }

  Future<void> _loadTab() async {
    switch (_tab) {
      case 'classes':
        await _loadFeeStructures();
        break;
      case 'late':
        await _loadLateRules();
        break;
      case 'specific':
        await _loadSpecific();
        break;
      case 'invoices':
        await _loadPaidInvoices();
        break;
      case 'sms':
        await _loadSmsRows();
        break;
      default:
        break;
    }
  }

  void _selectTab(String key) {
    setState(() => _tab = key);
    _loadTab();
  }

  Future<void> _loadFeeStructures() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await Api.getBranchJson('/finance/fee-structures', widget.branch);
    if (!mounted) return;
    if (res.status == 200) {
      setState(() {
        _feeStructures = extractList(res.body, preferKeys: const ['data', 'feeStructures']);
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load fee structures');
      });
    }
  }

  Future<void> _loadLateRules() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await Api.getBranchJson('/finance/late-fee-rules', widget.branch);
    if (!mounted) return;
    if (res.status == 200) {
      setState(() {
        _lateRules = extractList(res.body, preferKeys: const ['data']);
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load late fee rules');
      });
    }
  }

  Future<void> _loadSpecific() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await Api.getBranchJson('/finance/student-fee-overrides', widget.branch);
    if (!mounted) return;
    if (res.status == 200) {
      setState(() {
        _specific = extractList(res.body, preferKeys: const ['data']);
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load specific payments');
      });
    }
  }

  Future<void> _toggleFeeStructure(Map<String, dynamic> s) async {
    final id = s['id'];
    final current = s['isActive'] != false;
    final res = await Api.putJson('/finance/fee-structures/$id', {'isActive': !current}, branch: widget.branch);
    if (!mounted) return;
    if (res.ok) {
      showSnack(context, current ? 'Class fee deactivated' : 'Class fee activated');
      await _loadFeeStructures();
    } else {
      showSnack(context, errorText(res, 'Could not update fee structure'), error: true);
    }
  }

  Future<void> _openAddClassSheet() async {
    if (_defaultIncomeAccount == null) {
      showSnack(context, 'No INCOME account found in Chart of Accounts. Add an income account first.', error: true);
      return;
    }
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AddClassFeeSheet(branch: widget.branch, classes: _classes, accountId: _defaultIncomeAccount!),
    );
    if (saved == true && mounted) {
      showSnack(context, 'Class fee structure created and invoices generation can now run.');
      await _loadFeeStructures();
    }
  }

  Future<void> _openAddLateSheet() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AddLateFeeSheet(branch: widget.branch),
    );
    if (saved == true && mounted) {
      await _loadLateRules();
    }
  }

  Future<void> _openAddSpecificSheet() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AddSpecificFeeSheet(branch: widget.branch, classes: _classes),
    );
    if (saved == true && mounted) {
      showSnack(context, 'Specific monthly fee saved');
      await _loadSpecific();
    }
  }

  Future<void> _deleteSpecific(Map<String, dynamic> row) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const T('Delete specific payment?'),
        content: T('Delete the specific monthly fee for ${row['studentName']}? Open invoices will be restored to the class fee.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const T('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), style: FilledButton.styleFrom(backgroundColor: _red), child: const T('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    final res = await Api.deleteJson('/finance/student-fee-overrides/${row['id']}', branch: widget.branch);
    if (!mounted) return;
    if (res.ok) {
      showSnack(context, 'Specific payment deleted');
      await _loadSpecific();
    } else {
      showSnack(context, errorText(res, 'Could not delete'), error: true);
    }
  }

  String _studentUuid(Map<String, dynamic> s) => '00000000-0000-0000-${toInt(s['schoolId']).toString().padLeft(4, '0')}-${toInt(s['classId']).toString().padLeft(12, '0')}';

  Future<void> _loadMonthsStudents(String className) async {
    setState(() {
      _monthsClass = className;
      _monthsStudents = [];
      _monthsStudentKey = null;
      _hiddenMonths = [];
      _monthsSelected.clear();
      _monthsBusy = true;
    });
    final res = await Api.getBranchJson('/finance/classes/${Uri.encodeComponent(className)}/students', widget.branch);
    if (!mounted) return;
    setState(() {
      _monthsBusy = false;
      _monthsStudents = res.status == 200 ? extractList(res.body, preferKeys: const ['data']) : [];
    });
    if (res.status != 200) showSnack(context, errorText(res, 'Could not load class students'), error: true);
  }

  Future<void> _loadHiddenMonths(Map<String, dynamic> st) async {
    setState(() {
      _monthsStudentKey = '${st['schoolId']}';
      _hiddenMonths = [];
      _monthsSelected.clear();
      _monthsBusy = true;
    });
    final res = await Api.getBranchJson('/finance/monthly-payments-view/hidden-months', widget.branch, params: {'studentId': _studentUuid(st)});
    if (!mounted) return;
    setState(() {
      _monthsBusy = false;
      if (res.status == 200 && res.map != null) {
        final raw = res.map!['hiddenMonths'];
        _hiddenMonths = raw is List ? raw.map((e) => toInt(e)).toList() : [];
      }
    });
  }

  Map<String, dynamic>? get _monthsStudent {
    for (final s in _monthsStudents) {
      if ('${s['schoolId']}' == _monthsStudentKey) return s;
    }
    return null;
  }

  Future<void> _saveHiddenMonths() async {
    final st = _monthsStudent;
    if (st == null || _monthsSelected.isEmpty) {
      showSnack(context, 'Select a student and at least one month', error: true);
      return;
    }
    setState(() => _monthsBusy = true);
    final res = await Api.postJson('/finance/monthly-payments-view/hidden-months', {
      'studentId': _studentUuid(st),
      'monthNumbers': _monthsSelected.toList()..sort(),
    }, widget.branch);
    if (!mounted) return;
    if (res.ok) {
      final raw = res.map?['hiddenMonths'];
      setState(() {
        _monthsBusy = false;
        _hiddenMonths = raw is List ? raw.map((e) => toInt(e)).toList() : _hiddenMonths;
        _monthsSelected.clear();
      });
      showSnack(context, 'Selected months are now hidden for this student');
    } else {
      setState(() => _monthsBusy = false);
      showSnack(context, errorText(res, 'Could not save hidden months'), error: true);
    }
  }

  Future<void> _unhideMonth(int month) async {
    final st = _monthsStudent;
    if (st == null) return;
    setState(() => _monthsBusy = true);
    final res = await Api.deleteJson('/finance/monthly-payments-view/hidden-months?studentId=${Uri.encodeComponent(_studentUuid(st))}&monthNumber=$month', branch: widget.branch);
    if (!mounted) return;
    if (res.ok) {
      final raw = res.map?['hiddenMonths'];
      setState(() {
        _monthsBusy = false;
        _hiddenMonths = raw is List ? raw.map((e) => toInt(e)).toList() : _hiddenMonths.where((m) => m != month).toList();
      });
    } else {
      setState(() => _monthsBusy = false);
      showSnack(context, errorText(res, 'Could not unhide month'), error: true);
    }
  }

  Future<void> _loadWithoutStudents(String className) async {
    setState(() {
      _withoutClass = className;
      _withoutStudents = [];
      _withoutSelected.clear();
      _withoutBusy = true;
    });
    final res = await Api.getBranchJson('/finance/classes/${Uri.encodeComponent(className)}/students', widget.branch);
    if (!mounted) return;
    setState(() {
      _withoutBusy = false;
      _withoutStudents = res.status == 200 ? extractList(res.body, preferKeys: const ['data']) : [];
    });
  }

  Future<void> _saveWithoutRegistration(bool enabled) async {
    if (_withoutClass == null || _withoutSelected.isEmpty) {
      showSnack(context, 'Select a class and at least one student', error: true);
      return;
    }
    final students = _withoutStudents
        .where((s) => _withoutSelected.contains('${s['schoolId']}'))
        .map((s) => {'schoolId': s['schoolId'], 'classId': s['classId']})
        .toList();
    setState(() => _withoutBusy = true);
    final res = await Api.postJson('/finance/payment-settings/without-registration', {
      'className': _withoutClass,
      'students': students,
      'enabled': enabled,
    }, widget.branch);
    if (!mounted) return;
    if (res.ok) {
      showSnack(context, res.map?['message']?.toString() ?? 'Saved');
      await _loadWithoutStudents(_withoutClass!);
    } else {
      setState(() => _withoutBusy = false);
      showSnack(context, errorText(res, 'Could not save'), error: true);
    }
  }

  Future<void> _loadPaidInvoices() async {
    setState(() {
      _loading = true;
      _error = null;
      _invSelected.clear();
    });
    final params = <String, String>{
      if (_invClass.isNotEmpty) 'className': _invClass,
      if (_invSearch.trim().isNotEmpty) 'search': _invSearch.trim(),
    };
    final res = await Api.getBranchJson('/finance/payment-settings/paid-invoices', widget.branch, params: params);
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (res.status == 200) {
        _paidInvoices = extractList(res.body, preferKeys: const ['data']);
      } else {
        _error = errorText(res, 'Could not load paid invoices');
      }
    });
  }

  Future<void> _regenerateInvoices() async {
    if (_invSelected.isEmpty) {
      showSnack(context, 'Select at least one paid invoice', error: true);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const T('Regenerate invoices?'),
        content: T('Regenerate ${_invSelected.length} selected invoice(s)?\n\nOld invoice(s) and their payment record(s) will be deleted and recreated as UNPAID invoices.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const T('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), style: FilledButton.styleFrom(backgroundColor: _red), child: const T('Regenerate')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _invBusy = true);
    final res = await Api.postJson('/finance/payment-settings/regenerate-invoices', {'invoiceIds': _invSelected.toList()}, widget.branch);
    if (!mounted) return;
    setState(() => _invBusy = false);
    if (res.ok || res.status == 200) {
      showSnack(context, res.map?['message']?.toString() ?? 'Invoices regenerated');
      await _loadPaidInvoices();
    } else {
      showSnack(context, errorText(res, 'Could not regenerate invoices'), error: true);
    }
  }

  Future<void> _loadSmsRows() async {
    setState(() {
      _loading = true;
      _error = null;
      _smsSelected.clear();
    });
    final params = <String, String>{
      if (_smsClass.isNotEmpty) 'className': _smsClass,
      if (_smsSearch.trim().isNotEmpty) 'search': _smsSearch.trim(),
    };
    final res = await Api.getBranchJson('/finance/payment-settings/resend-sms-list', widget.branch, params: params);
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (res.status == 200) {
        _smsRows = extractList(res.body, preferKeys: const ['data']);
      } else {
        _error = errorText(res, 'Could not load paid receipts');
      }
    });
  }

  Future<void> _resendSms() async {
    if (_smsSelected.isEmpty) {
      showSnack(context, 'Select at least one paid receipt', error: true);
      return;
    }
    setState(() => _smsBusy = true);
    final res = await Api.postJson('/finance/payment-settings/resend-sms', {'paymentIds': _smsSelected.toList()}, widget.branch);
    if (!mounted) return;
    setState(() => _smsBusy = false);
    if (res.ok) {
      final msg = res.map?['message']?.toString() ?? 'SMS sent';
      showSnack(context, msg);
      await _loadSmsRows();
    } else {
      showSnack(context, errorText(res, 'Could not resend SMS'), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return RefreshIndicator(
      onRefresh: _loadTab,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Payment Settings', subtitle: 'Branch: ${widget.branch} · Fees, late rules, months, invoices & receipt SMS', icon: Icons.settings_suggest_rounded),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: tabs.map((t) {
                final selected = _tab == t[0];
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: T(t[1] as String, style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w800, color: selected ? Colors.white : AppColors.text(dark))),
                    selected: selected,
                    onSelected: (_) => _selectTab(t[0] as String),
                    selectedColor: AppColors.primary,
                    backgroundColor: AppColors.card(dark),
                    side: BorderSide(color: selected ? AppColors.primary : AppColors.line(dark)),
                    showCheckmark: false,
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 10),
          if (_tab == 'classes') ..._buildClassesTab(dark, text, muted),
          if (_tab == 'late') ..._buildLateTab(dark, text, muted),
          if (_tab == 'specific') ..._buildSpecificTab(dark, text, muted),
          if (_tab == 'months') ..._buildMonthsTab(dark, text, muted),
          if (_tab == 'without') ..._buildWithoutTab(dark, text, muted),
          if (_tab == 'invoices') ..._buildInvoicesTab(dark, text, muted),
          if (_tab == 'sms') ..._buildSmsTab(dark, text, muted),
          if (_tab == 'general') ..._buildGeneralTab(dark, text, muted),
        ],
      ),
    );
  }

  Widget _loaderOrError() {
    if (_loading) return const PageCard(child: LoadingState());
    if (_error != null) return PageCard(child: ErrorState(message: _error!, onRetry: _loadTab));
    return const SizedBox.shrink();
  }

  List<Widget> _buildClassesTab(bool dark, Color text, Color muted) {
    return [
      Row(
        children: [
          Expanded(child: T('Class Fee Structures', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text))),
          FilledButton.icon(
            onPressed: _openAddClassSheet,
            style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8), minimumSize: const Size(0, 36)),
            icon: const Icon(Icons.add_rounded, size: 17),
            label: const T('Add class fee', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
      const SizedBox(height: 8),
      ...() {
        if (_loading || _error != null) return [_loaderOrError()];
        if (_feeStructures.isEmpty) return [const PageCard(child: EmptyState(title: 'No fee structure found', subtitle: 'Add a class fee structure to generate invoices', icon: Icons.class_rounded))];
        return _feeStructures.map((s) {
          final items = asListOfMaps(s['items']);
          final amount = items.isNotEmpty ? items.first['amount'] : s['monthlyFee'] ?? s['amount'];
          var months = <int>[];
          var oldReg = 0.0;
          var newReg = 0.0;
          final rawDesc = (s['description'] ?? '').toString();
          if (rawDesc.trim().startsWith('{')) {
            try {
              final decoded = extractData(_tryJson(rawDesc));
              final map = asMap(decoded);
              final rawMonths = map['months'];
              if (rawMonths is List) months = rawMonths.map((e) => toInt(e)).toList();
              oldReg = toNum(map['oldRegistrationFee']);
              newReg = toNum(map['newRegistrationFee']);
            } catch (_) {}
          }
          final active = s['isActive'] != false;
          return PageCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          T((s['gradeLevel'] ?? s['name'] ?? 'Class').toString(), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text)),
                          if ((s['name'] ?? '').toString().isNotEmpty && (s['gradeLevel'] ?? '').toString().isNotEmpty)
                            T((s['name'] ?? '').toString(), style: TextStyle(fontSize: 10.5, color: muted)),
                        ],
                      ),
                    ),
                    BranchChip(label: active ? 'ACTIVE' : 'INACTIVE', color: active ? _green : _red),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: miniStat('Monthly Fee', '${fmtNum(amount)} Birr', AppColors.primary, muted)),
                    Expanded(child: miniStat('Old Reg.', '${fmtNum(oldReg)} Birr', text, muted)),
                    Expanded(child: miniStat('New Reg.', '${fmtNum(newReg)} Birr', text, muted)),
                    Expanded(child: miniStat('Months', months.isEmpty ? '10' : '${months.length}', text, muted)),
                  ],
                ),
                if (months.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  T('Billing months: ${months.map((m) => ethiopianMonths[(m - 1).clamp(0, 12)]).join(', ')}', style: TextStyle(fontSize: 10.8, color: muted)),
                ],
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: () => _toggleFeeStructure(s),
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), minimumSize: const Size(0, 32)),
                    icon: Icon(active ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded, size: 16),
                    label: T(active ? 'Deactivate' : 'Activate', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          );
        }).toList();
      }(),
    ];
  }

  dynamic _tryJson(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  List<Widget> _buildLateTab(bool dark, Color text, Color muted) {
    return [
      Row(
        children: [
          Expanded(child: T('Late Fee Rules', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text))),
          FilledButton.icon(
            onPressed: _openAddLateSheet,
            style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8), minimumSize: const Size(0, 36)),
            icon: const Icon(Icons.add_rounded, size: 17),
            label: const T('Add rule', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (_loading || _error != null)
        _loaderOrError()
      else if (_lateRules.isEmpty)
        const PageCard(child: EmptyState(title: 'No late fee rules', subtitle: 'Add a late payment penalty rule if needed', icon: Icons.timer_rounded))
      else
        ..._lateRules.map((r) => PageCard(
              child: Row(
                children: [
                  CircleAvatar(backgroundColor: _orange.withValues(alpha: 0.12), child: const Icon(Icons.timer_rounded, size: 19, color: _orange)),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T((r['name'] ?? 'Late fee rule').toString(), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: text)),
                        const SizedBox(height: 2),
                        T('${(r['type'] ?? r['penaltyType'] ?? '').toString().replaceAll('_', ' ')} · ${fmtNum(r['value'] ?? r['penaltyValue'])} · Grace ${fmtNum(r['gracePeriodDays'] ?? r['grace_period_days'])} days · ${(r['applicableFeeCategories'] is List ? (r['applicableFeeCategories'] as List).join(', ') : 'TUITION')}', style: TextStyle(fontSize: 11, color: muted)),
                      ],
                    ),
                  ),
                  BranchChip(label: r['isActive'] == false ? 'INACTIVE' : 'ACTIVE', color: r['isActive'] == false ? _red : _green),
                ],
              ),
            )),
    ];
  }

  List<Widget> _buildSpecificTab(bool dark, Color text, Color muted) {
    return [
      Row(
        children: [
          Expanded(child: T('Specific Monthly Fees', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text))),
          FilledButton.icon(
            onPressed: _openAddSpecificSheet,
            style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8), minimumSize: const Size(0, 36)),
            icon: const Icon(Icons.add_rounded, size: 17),
            label: const T('Add specific', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
      const SizedBox(height: 4),
      T('Custom monthly fee for one student, overriding the class fee.', style: TextStyle(fontSize: 11, color: muted)),
      const SizedBox(height: 8),
      if (_loading || _error != null)
        _loaderOrError()
      else if (_specific.isEmpty)
        const PageCard(child: EmptyState(title: 'No specific payments', subtitle: 'All students currently use their class monthly fee', icon: Icons.tune_rounded))
      else
        ..._specific.map((r) => PageCard(
              padding: const EdgeInsets.all(13),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T((r['studentName'] ?? 'Student').toString(), style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w800, color: text)),
                        T('${r['className']} · Specific monthly fee ${fmtNum(r['monthlyFee'])} Birr${(r['notes'] ?? '').toString().isNotEmpty ? ' · ${r['notes']}' : ''}', style: TextStyle(fontSize: 11, color: muted)),
                      ],
                    ),
                  ),
                  IconButton(onPressed: () => _deleteSpecific(r), icon: const Icon(Icons.delete_outline_rounded, color: _red, size: 21)),
                ],
              ),
            )),
    ];
  }

  List<Widget> _buildMonthsTab(bool dark, Color text, Color muted) {
    final st = _monthsStudent;
    return [
      T('Hide / Deactivate Months', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
      const SizedBox(height: 4),
      T('Hide selected month invoices for one student. Hidden months are excluded from the student balance and payment list.', style: TextStyle(fontSize: 11, color: muted)),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(
        initialValue: _monthsClass,
        decoration: InputDecoration(labelText: tr('Class'), prefixIcon: Icon(Icons.class_rounded)),
        items: _classes.map((c) => DropdownMenuItem(value: c, child: T(c))).toList(),
        onChanged: (v) { if (v != null) _loadMonthsStudents(v); },
      ),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(
        key: ValueKey('mstu-${_monthsClass ?? ''}-${_monthsStudents.length}'),
        initialValue: _monthsStudentKey,
        isExpanded: true,
        decoration: InputDecoration(labelText: tr('Student'), prefixIcon: Icon(Icons.person_search_rounded)),
        items: _monthsStudents.map((s) => DropdownMenuItem(value: '${s['schoolId']}', child: T('${s['name']} · ${s['guardianName'] ?? ''}', overflow: TextOverflow.ellipsis))).toList(),
        onChanged: (v) {
          final picked = _monthsStudents.where((s) => '${s['schoolId']}' == v).cast<Map<String, dynamic>?>().firstOrNull;
          if (picked != null) _loadHiddenMonths(picked);
        },
      ),
      if (_monthsBusy) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: LinearProgressIndicator(minHeight: 3)),
      if (st != null) ...[
        const SizedBox(height: 12),
        T('Select months to hide for ${st['name']}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: text)),
        const SizedBox(height: 7),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: List.generate(10, (i) {
            final m = i + 1;
            final hidden = _hiddenMonths.contains(m);
            final selected = _monthsSelected.contains(m);
            return InkWell(
              onTap: hidden ? null : () => setState(() { if (selected) { _monthsSelected.remove(m); } else { _monthsSelected.add(m); } }),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                decoration: BoxDecoration(
                  color: hidden ? _red.withValues(alpha: 0.15) : (selected ? AppColors.primary : AppColors.scaffold(dark)),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: hidden ? _red.withValues(alpha: 0.4) : (selected ? AppColors.primary : AppColors.line(dark))),
                ),
                child: T('${m}. ${ethiopianMonths[i]}${hidden ? ' (hidden)' : ''}', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: hidden ? _red : (selected ? Colors.white : text))),
              ),
            );
          }),
        ),
        const SizedBox(height: 10),
        if (_hiddenMonths.isNotEmpty) ...[
          T('Currently hidden — tap to unhide', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: muted)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: _hiddenMonths.map((m) => ActionChip(
                  label: T('${monthName(m)} ✕', style: const TextStyle(fontSize: 11, color: _red, fontWeight: FontWeight.w700)),
                  backgroundColor: _red.withValues(alpha: 0.08),
                  side: BorderSide(color: _red.withValues(alpha: 0.25)),
                  onPressed: () => _unhideMonth(m),
                )).toList(),
          ),
          const SizedBox(height: 8),
        ],
        SizedBox(
          width: double.infinity,
          height: 44,
          child: FilledButton.icon(
            onPressed: (_monthsBusy || _monthsSelected.isEmpty) ? null : _saveHiddenMonths,
            style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
            icon: const Icon(Icons.save_rounded, size: 18),
            label: T('Hide selected months (${_monthsSelected.length})', style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
      ],
    ];
  }

  List<Widget> _buildWithoutTab(bool dark, Color text, Color muted) {
    final selectedCount = _withoutSelected.length;
    return [
      T('Without Registration (Monthly Tuition Only)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
      const SizedBox(height: 4),
      T('Students who pay monthly tuition only — no registration fee on their first-month invoice.', style: TextStyle(fontSize: 11, color: muted)),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(
        initialValue: _withoutClass,
        decoration: InputDecoration(labelText: tr('Class'), prefixIcon: Icon(Icons.class_rounded)),
        items: _classes.map((c) => DropdownMenuItem(value: c, child: T(c))).toList(),
        onChanged: (v) { if (v != null) _loadWithoutStudents(v); },
      ),
      if (_withoutBusy) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: LinearProgressIndicator(minHeight: 3)),
      const SizedBox(height: 8),
      if (_withoutClass != null && _withoutStudents.isEmpty && !_withoutBusy)
        const PageCard(child: EmptyState(title: 'No students in this class', icon: Icons.people_alt_rounded))
      else
        ..._withoutStudents.map((s) {
          final key = '${s['schoolId']}';
          final checked = _withoutSelected.contains(key);
          final without = s['withoutRegistration'] == true;
          final isFree = s['isFree'] == true;
          return PageCard(
            padding: const EdgeInsets.all(11),
            margin: const EdgeInsets.only(bottom: 7),
            child: InkWell(
              onTap: () => setState(() { if (checked) { _withoutSelected.remove(key); } else { _withoutSelected.add(key); } }),
              child: Row(
                children: [
                  Checkbox(value: checked, onChanged: (v) => setState(() { if (v == true) { _withoutSelected.add(key); } else { _withoutSelected.remove(key); } }), visualDensity: VisualDensity.compact),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T((s['name'] ?? 'Student').toString(), style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800, color: text)),
                        T('${s['guardianName'] ?? ''}${(s['guardianPhone'] ?? '').toString().isNotEmpty ? ' · ${s['guardianPhone']}' : ''}', style: TextStyle(fontSize: 10.5, color: muted)),
                      ],
                    ),
                  ),
                  if (isFree) const BranchChip(label: 'FREE', color: _orange),
                  if (without) ...[const SizedBox(width: 4), const BranchChip(label: 'NO REG FEE', color: _blue)],
                ],
              ),
            ),
          );
        }),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: (_withoutBusy || selectedCount == 0) ? null : () => _saveWithoutRegistration(false),
              icon: const Icon(Icons.restore_rounded, size: 17),
              label: T('Restore reg. fee ($selectedCount)', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton.icon(
              onPressed: (_withoutBusy || selectedCount == 0) ? null : () => _saveWithoutRegistration(true),
              style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
              icon: const Icon(Icons.check_rounded, size: 17),
              label: T('Monthly only ($selectedCount)', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      ),
    ];
  }

  List<Widget> _buildInvoicesTab(bool dark, Color text, Color muted) {
    final selectedAll = _paidInvoices.isNotEmpty && _paidInvoices.every((i) => _invSelected.contains(i['id'].toString()));
    return [
      T('Regenerate Paid Invoices', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
      const SizedBox(height: 4),
      T('Find paid invoices and regenerate them as unpaid. This deletes the old invoice and its payment record.', style: TextStyle(fontSize: 11, color: muted)),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(
            flex: 2,
            child: TextField(
              onSubmitted: (v) { setState(() => _invSearch = v); _loadPaidInvoices(); },
              decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: tr('Student, receipt, month...'), isDense: true),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: _invClass,
              isDense: true,
              decoration: InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
              items: [const DropdownMenuItem(value: '', child: T('All classes', style: TextStyle(fontSize: 11.5))), ..._classes.map((c) => DropdownMenuItem(value: c, child: T(c, style: const TextStyle(fontSize: 11.5))))],
              onChanged: (v) { setState(() => _invClass = v ?? ''); _loadPaidInvoices(); },
            ),
          ),
          IconButton(onPressed: _loadPaidInvoices, icon: Icon(Icons.search_rounded, color: AppColors.primary)),
        ],
      ),
      const SizedBox(height: 8),
      if (_loading || _error != null)
        _loaderOrError()
      else if (_paidInvoices.isEmpty)
        const PageCard(child: EmptyState(title: 'No paid invoices found', icon: Icons.receipt_long_rounded))
      else ...[
        Row(
          children: [
            TextButton.icon(
              onPressed: () => setState(() {
                if (selectedAll) {
                  _invSelected.clear();
                } else {
                  _invSelected.addAll(_paidInvoices.map((i) => i['id'].toString()));
                }
              }),
              icon: Icon(selectedAll ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, size: 18),
              label: T(selectedAll ? 'Clear all' : 'Select all (${_paidInvoices.length})', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
            ),
            const Spacer(),
            T('${_invSelected.length} selected', style: TextStyle(fontSize: 11.5, color: muted, fontWeight: FontWeight.w700)),
          ],
        ),
        SizedBox(
          width: double.infinity,
          height: 42,
          child: FilledButton.icon(
            onPressed: (_invBusy || _invSelected.isEmpty) ? null : _regenerateInvoices,
            style: FilledButton.styleFrom(backgroundColor: _red, foregroundColor: Colors.white),
            icon: _invBusy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.restart_alt_rounded, size: 18),
            label: T('Regenerate selected as unpaid (${_invSelected.length})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
          ),
        ),
        const SizedBox(height: 10),
        ..._paidInvoices.map((inv) {
          final id = inv['id'].toString();
          final selected = _invSelected.contains(id);
          return PageCard(
            padding: const EdgeInsets.all(11),
            margin: const EdgeInsets.only(bottom: 7),
            child: InkWell(
              onTap: () => setState(() { if (selected) { _invSelected.remove(id); } else { _invSelected.add(id); } }),
              child: Row(
                children: [
                  Checkbox(value: selected, onChanged: (v) => setState(() { if (v == true) { _invSelected.add(id); } else { _invSelected.remove(id); } }), visualDensity: VisualDensity.compact),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T('${inv['studentName'] ?? 'Student'} · ${inv['className'] ?? ''}', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800, color: text)),
                        T('${inv['month'] ?? ''} · Receipt ${inv['receiptNumber'] ?? '-'} · Paid ${fmtNum(inv['paidAmount'])} / ${fmtNum(inv['netAmount'])} Birr${(inv['paymentDate'] ?? '').toString().isNotEmpty ? ' · ${dateOnly(inv['paymentDate'])}' : ''}', style: TextStyle(fontSize: 10.5, color: muted)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    ];
  }

  List<Widget> _buildSmsTab(bool dark, Color text, Color muted) {
    return [
      T('Re-Send Receipt SMS', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
      const SizedBox(height: 4),
      T('Resend receipt SMS to guardians. Family payments are combined into one SMS.', style: TextStyle(fontSize: 11, color: muted)),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(
            flex: 2,
            child: TextField(
              onSubmitted: (v) { setState(() => _smsSearch = v); _loadSmsRows(); },
              decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: tr('Student, receipt, phone...'), isDense: true),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: _smsClass,
              isDense: true,
              decoration: InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
              items: [const DropdownMenuItem(value: '', child: T('All classes', style: TextStyle(fontSize: 11.5))), ..._classes.map((c) => DropdownMenuItem(value: c, child: T(c, style: const TextStyle(fontSize: 11.5))))],
              onChanged: (v) { setState(() => _smsClass = v ?? ''); _loadSmsRows(); },
            ),
          ),
          IconButton(onPressed: _loadSmsRows, icon: Icon(Icons.search_rounded, color: AppColors.primary)),
        ],
      ),
      const SizedBox(height: 8),
      if (_loading || _error != null)
        _loaderOrError()
      else if (_smsRows.isEmpty)
        const PageCard(child: EmptyState(title: 'No paid receipts found', icon: Icons.sms_rounded))
      else ...[
        SizedBox(
          width: double.infinity,
          height: 42,
          child: FilledButton.icon(
            onPressed: (_smsBusy || _smsSelected.isEmpty) ? null : _resendSms,
            style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
            icon: _smsBusy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.sms_rounded, size: 18),
            label: T('Send receipt SMS (${_smsSelected.length})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
          ),
        ),
        const SizedBox(height: 10),
        ..._smsRows.map((row) {
          final id = row['paymentId'].toString();
          final selected = _smsSelected.contains(id);
          final students = asListOfMaps(row['students']);
          final phones = students.map((s) => (s['guardianPhone'] ?? '').toString()).where((e) => e.isNotEmpty).toSet().join(', ');
          return PageCard(
            padding: const EdgeInsets.all(11),
            margin: const EdgeInsets.only(bottom: 7),
            child: InkWell(
              onTap: () => setState(() { if (selected) { _smsSelected.remove(id); } else { _smsSelected.add(id); } }),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Checkbox(value: selected, onChanged: (v) => setState(() { if (v == true) { _smsSelected.add(id); } else { _smsSelected.remove(id); } }), visualDensity: VisualDensity.compact),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(child: T('Receipt ${row['receiptNumber'] ?? '-'} · ${fmtNum(row['amount'])} Birr', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w900, color: text))),
                            if (row['isFamily'] == true) const BranchChip(label: 'FAMILY', color: _blue),
                          ],
                        ),
                        const SizedBox(height: 3),
                        T((row['studentLabel'] ?? '').toString(), style: TextStyle(fontSize: 11, color: text, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 3),
                        T('${row['paymentMethod'] ?? ''} · ${dateOnly(row['paymentDate'])}${phones.isNotEmpty ? ' · $phones' : ''}', style: TextStyle(fontSize: 10.5, color: muted)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    ];
  }

  List<Widget> _buildGeneralTab(bool dark, Color text, Color muted) {
    final activeFees = _feeStructures.where((s) => s['isActive'] != false).length;
    return [
      const InfoBanner(text: 'Payment Settings controls class fees, late fee rules, specific student fees, hidden months, registration-fee policy, invoice regeneration and receipt SMS. Use the tabs above for each workflow.'),
      PageCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            T('Branch configuration', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: miniStat('Classes', '${_classes.length}', AppColors.primary, muted)),
                Expanded(child: miniStat('Active fee structures', '$activeFees', _green, muted)),
                Expanded(child: miniStat('Income account', _defaultIncomeAccount == null ? 'Missing' : 'Ready', _defaultIncomeAccount == null ? _red : _green, muted)),
              ],
            ),
          ],
        ),
      ),
    ];
  }
}

// ---------------------------------------------------------------------------
// Sheets used by Payment Settings
// ---------------------------------------------------------------------------
class _AddClassFeeSheet extends StatefulWidget {
  const _AddClassFeeSheet({required this.branch, required this.classes, required this.accountId});
  final String branch;
  final List<String> classes;
  final String accountId;
  @override
  State<_AddClassFeeSheet> createState() => _AddClassFeeSheetState();
}

class _AddClassFeeSheetState extends State<_AddClassFeeSheet> {
  String? _className;
  final _fee = TextEditingController();
  final _oldReg = TextEditingController(text: '0');
  final _newReg = TextEditingController(text: '0');
  final _desc = TextEditingController(text: 'Monthly tuition fee');
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _fee.dispose(); _oldReg.dispose(); _newReg.dispose(); _desc.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_className == null) { setState(() => _error = 'Select a class'); return; }
    final fee = double.tryParse(_fee.text.trim());
    if (fee == null || fee <= 0) { setState(() => _error = 'Enter a valid monthly fee'); return; }
    setState(() { _saving = true; _error = null; });
    final year = DateTime.now().year;
    final academicYearId = '00000000-0000-0000-0000-${year.toString().padLeft(12, '0')}';
    final monthsData = {
      'months': [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
      'description': _desc.text.trim().isEmpty ? 'Monthly tuition fee' : _desc.text.trim(),
      'oldRegistrationFee': double.tryParse(_oldReg.text.trim()) ?? 0,
      'newRegistrationFee': double.tryParse(_newReg.text.trim()) ?? 0,
    };
    final body = {
      'name': '$_className Monthly Fee $year-${year + 1}',
      'academicYearId': academicYearId,
      'gradeLevel': _className,
      'description': jsonEncode(monthsData),
      'items': [
        {
          'feeCategory': 'TUITION',
          'amount': fee,
          'accountId': widget.accountId,
          'paymentType': 'RECURRING',
          'description': monthsData['description'],
        }
      ],
    };
    final res = await Api.postJson('/finance/fee-structures', body, widget.branch);
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() { _saving = false; _error = errorText(res, 'Could not create fee structure'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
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
                T('Add Class Fee Structure', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text)),
                const SizedBox(height: 4),
                T('Applies to months 1–10. Income account is selected automatically.', style: TextStyle(fontSize: 11.5, color: muted)),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _className,
                  decoration: InputDecoration(labelText: tr('Class'), prefixIcon: Icon(Icons.class_rounded)),
                  items: widget.classes.map((c) => DropdownMenuItem(value: c, child: T(c))).toList(),
                  onChanged: (v) => setState(() => _className = v),
                ),
                const SizedBox(height: 10),
                TextField(controller: _fee, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: tr('Monthly tuition fee (Birr)'), prefixIcon: Icon(Icons.payments_rounded))),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _oldReg, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: tr('Old reg. fee')))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: _newReg, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: tr('New reg. fee')))),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(controller: _desc, decoration: InputDecoration(labelText: tr('Description'), prefixIcon: Icon(Icons.notes_rounded))),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  T(_error!, style: const TextStyle(color: _red, fontSize: 12)),
                ],
                const SizedBox(height: 14),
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
                          label: T(_saving ? 'Saving...' : 'Save Fee Structure', style: const TextStyle(fontWeight: FontWeight.w800)),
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

class _AddLateFeeSheet extends StatefulWidget {
  const _AddLateFeeSheet({required this.branch});
  final String branch;
  @override
  State<_AddLateFeeSheet> createState() => _AddLateFeeSheetState();
}

class _AddLateFeeSheetState extends State<_AddLateFeeSheet> {
  final _name = TextEditingController();
  final _value = TextEditingController();
  final _grace = TextEditingController(text: '0');
  String _type = 'FIXED_AMOUNT';
  bool _saving = false;
  String? _error;

  @override
  void dispose() { _name.dispose(); _value.dispose(); _grace.dispose(); super.dispose(); }

  Future<void> _submit() async {
    if (_name.text.trim().isEmpty) { setState(() => _error = 'Enter rule name'); return; }
    final val = double.tryParse(_value.text.trim());
    if (val == null) { setState(() => _error = 'Enter a valid penalty value'); return; }
    setState(() { _saving = true; _error = null; });
    final res = await Api.postJson('/finance/late-fee-rules', {
      'name': _name.text.trim(),
      'type': _type,
      'value': val,
      'gracePeriodDays': int.tryParse(_grace.text.trim()) ?? 0,
      'applicableFeeCategories': ['TUITION'],
      'isActive': true,
    }, widget.branch);
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() { _saving = false; _error = errorText(res, 'Could not create rule'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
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
                T('Add Late Fee Rule', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text)),
                const SizedBox(height: 12),
                TextField(controller: _name, decoration: InputDecoration(labelText: tr('Rule name'), prefixIcon: Icon(Icons.label_rounded))),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _type,
                  decoration: InputDecoration(labelText: tr('Penalty type'), prefixIcon: Icon(Icons.tune_rounded)),
                  items: const [DropdownMenuItem(value: 'FIXED_AMOUNT', child: T('Fixed amount')), DropdownMenuItem(value: 'PERCENTAGE', child: T('Percentage'))],
                  onChanged: (v) => setState(() => _type = v ?? 'FIXED_AMOUNT'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _value, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: tr('Penalty value')))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: _grace, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Grace days')))),
                  ],
                ),
                if (_error != null) ...[const SizedBox(height: 10), T(_error!, style: const TextStyle(color: _red, fontSize: 12))],
                const SizedBox(height: 14),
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
                          label: T(_saving ? 'Saving...' : 'Save Rule', style: const TextStyle(fontWeight: FontWeight.w800)),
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

class _AddSpecificFeeSheet extends StatefulWidget {
  const _AddSpecificFeeSheet({required this.branch, required this.classes});
  final String branch;
  final List<String> classes;
  @override
  State<_AddSpecificFeeSheet> createState() => _AddSpecificFeeSheetState();
}

class _AddSpecificFeeSheetState extends State<_AddSpecificFeeSheet> {
  String? _className;
  List<Map<String, dynamic>> _students = [];
  Map<String, dynamic>? _student;
  final _fee = TextEditingController();
  final _notes = TextEditingController();
  bool _loading = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() { _fee.dispose(); _notes.dispose(); super.dispose(); }

  Future<void> _loadStudents(String cn) async {
    setState(() { _className = cn; _students = []; _student = null; _loading = true; });
    final res = await Api.getBranchJson('/finance/classes/${Uri.encodeComponent(cn)}/students', widget.branch);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _students = res.status == 200 ? extractList(res.body, preferKeys: const ['data']) : [];
    });
  }

  Future<void> _submit() async {
    if (_className == null || _student == null) { setState(() => _error = 'Select a class and a student'); return; }
    final fee = double.tryParse(_fee.text.trim());
    if (fee == null || fee < 0) { setState(() => _error = 'Enter a valid monthly fee'); return; }
    setState(() { _saving = true; _error = null; });
    final res = await Api.postJson('/finance/student-fee-overrides', {
      'schoolId': '${_student!['schoolId']}',
      'className': _className,
      'studentName': _student!['name'],
      'monthlyFee': fee,
      'notes': _notes.text.trim(),
    }, widget.branch);
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() { _saving = false; _error = errorText(res, 'Could not save specific fee'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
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
                T('Add Specific Monthly Fee', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text)),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _className,
                  decoration: InputDecoration(labelText: tr('Class'), prefixIcon: Icon(Icons.class_rounded)),
                  items: widget.classes.map((c) => DropdownMenuItem(value: c, child: T(c))).toList(),
                  onChanged: (v) { if (v != null) _loadStudents(v); },
                ),
                const SizedBox(height: 10),
                if (_loading) const LinearProgressIndicator(minHeight: 3),
                const SizedBox(height: 6),
                DropdownButtonFormField<int>(
                  key: ValueKey('sp-${_className ?? ''}-${_students.length}'),
                  initialValue: _student == null ? null : toInt(_student!['schoolId']),
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('Student'), prefixIcon: Icon(Icons.person_search_rounded)),
                  items: _students.map((s) => DropdownMenuItem<int>(value: toInt(s['schoolId']), child: T('${s['name']} · ${s['guardianName'] ?? ''}', overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) => setState(() { _student = _students.where((s) => toInt(s['schoolId']) == v).cast<Map<String, dynamic>?>().firstOrNull; }),
                ),
                const SizedBox(height: 10),
                TextField(controller: _fee, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: tr('Specific monthly fee (Birr)'), prefixIcon: Icon(Icons.payments_rounded))),
                const SizedBox(height: 10),
                TextField(controller: _notes, decoration: InputDecoration(labelText: tr('Notes (optional)'), prefixIcon: Icon(Icons.notes_rounded))),
                if (_error != null) ...[const SizedBox(height: 10), T(_error!, style: const TextStyle(color: _red, fontSize: 12))],
                const SizedBox(height: 14),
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
                          label: T(_saving ? 'Saving...' : 'Save Specific Fee', style: const TextStyle(fontWeight: FontWeight.w800)),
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
// Expenses (summary + expense requests + add expense)
// ===========================================================================
class ExpensesNative extends StatefulWidget {
  const ExpensesNative({super.key, required this.branch});
  final String branch;
  @override
  State<ExpensesNative> createState() => _ExpensesNativeState();
}

class _ExpensesNativeState extends State<ExpensesNative> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _summary = {};
  List<Map<String, dynamic>> _entries = [];
  List<Map<String, dynamic>> _requests = [];
  String _view = 'ledger';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final results = await Future.wait([
      Api.getBranchJson('/expenses/summary', widget.branch, params: {'branchCode': widget.branch}),
      Api.getBranchJson('/expenses/entries', widget.branch, params: {'branchCode': widget.branch}),
      Api.getBranchJson('/finance/expenses', widget.branch, params: {'limit': '100'}),
    ]);
    if (!mounted) return;
    final summaryRes = results[0];
    final entriesRes = results[1];
    final requestsRes = results[2];
    if (summaryRes.status == 200 || entriesRes.status == 200 || requestsRes.status == 200) {
      final sd = extractData(summaryRes.body);
      final ed = extractData(entriesRes.body);
      final entries = ed is List ? asListOfMaps(ed) : (ed is Map ? asListOfMaps(ed['entries'] ?? ed['data'] ?? ed['rows']) : <Map<String, dynamic>>[]);
      final reqs = requestsRes.status == 200 ? extractList(requestsRes.body, preferKeys: const ['data']) : <Map<String, dynamic>>[];
      setState(() {
        _summary = sd is Map ? Map<String, dynamic>.from(sd) : <String, dynamic>{};
        _entries = entries;
        _requests = reqs;
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(summaryRes, 'Could not load expenses');
      });
    }
  }

  Future<void> _openAddSheet() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AddExpenseSheet(branch: widget.branch),
    );
    if (saved == true && mounted) {
      showSnack(context, 'Expense request created (PENDING approval)');
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final s = _summary;
    final byCategory = asListOfMaps(s['byCategory']);
    return RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? const LoadingState(message: 'Loading expenses...')
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
              children: [
                NativePageHeader(
                  title: 'Expenses',
                  subtitle: 'Branch: ${widget.branch} · ${_entries.length} ledger entries · ${_requests.length} requests',
                  icon: Icons.request_quote_rounded,
                  trailing: IconButton(
                    onPressed: _openAddSheet,
                    tooltip: tr('Add expense'),
                    style: IconButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: 0.18), foregroundColor: Colors.white),
                    icon: const Icon(Icons.add_rounded),
                  ),
                ),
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
                      StatPill(label: 'Total Income', value: fmtNum(s['totalIncome'] ?? s['income']), color: _green, sub: 'Birr'),
                      StatPill(label: 'Total Expenses', value: fmtNum(s['totalExpenses'] ?? s['expenses']), color: _red, sub: 'Birr'),
                      StatPill(label: 'Balance', value: fmtNum(s['balance']), color: toNum(s['balance']) >= 0 ? _green : _red, sub: 'Income − Expenses'),
                      StatPill(label: 'Unpaid Expenses', value: fmtNum(s['expensesUnpaid']), color: _orange, sub: '${fmtNum(s['creditGivenOutstanding'])} credit outstanding'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (byCategory.isNotEmpty) ...[
                    T('By Category', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: text)),
                    const SizedBox(height: 8),
                    ...byCategory.take(12).map((c) {
                      final isIncome = (c['entry_type'] ?? '').toString().toLowerCase() == 'income';
                      final total = toNum(c['total']);
                      final paid = toNum(c['paid']);
                      final unpaid = toNum(c['unpaid']);
                      return PageCard(
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            CircleAvatar(radius: 17, backgroundColor: (isIncome ? _green : _red).withValues(alpha: 0.12), child: Icon(isIncome ? Icons.south_west_rounded : Icons.north_east_rounded, size: 18, color: isIncome ? _green : _red)),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  T((c['category'] ?? 'Category').toString(), style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800, color: text)),
                                  T('${isIncome ? 'Income' : 'Expense'} · Paid ${fmtNum(paid)}${unpaid > 0 ? ' · Unpaid ${fmtNum(unpaid)}' : ''}', style: TextStyle(fontSize: 10.8, color: muted)),
                                ],
                              ),
                            ),
                            T('${fmtNum(total)} Birr', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: isIncome ? _green : _red)),
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 6),
                  ],
                  Row(
                    children: [
                      ChoiceChip(label: T('Ledger entries (${_entries.length})', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: _view == 'ledger' ? Colors.white : text)), selected: _view == 'ledger', onSelected: (_) => setState(() => _view = 'ledger'), selectedColor: AppColors.primary, showCheckmark: false),
                      const SizedBox(width: 7),
                      ChoiceChip(label: T('Expense requests (${_requests.length})', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: _view == 'requests' ? Colors.white : text)), selected: _view == 'requests', onSelected: (_) => setState(() => _view = 'requests'), selectedColor: AppColors.primary, showCheckmark: false),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_view == 'ledger')
                    _entries.isEmpty
                        ? const PageCard(child: EmptyState(title: 'No expense entries yet', icon: Icons.request_quote_rounded))
                        : Column(
                            children: _entries.map((e) {
                              final title = (e['category'] ?? e['title'] ?? e['description'] ?? e['note'] ?? 'Expense').toString();
                              final amount = e['amount'] ?? e['total'];
                              final date = dateOnly(e['entry_date'] ?? e['entryDate'] ?? e['date']);
                              final type = (e['entry_type'] ?? e['entryType'] ?? '').toString();
                              final isIncome = type.toLowerCase() == 'income';
                              final notes = (e['note'] ?? '').toString();
                              return PageCard(
                                padding: const EdgeInsets.all(13),
                                margin: const EdgeInsets.only(bottom: 8),
                                child: Row(
                                  children: [
                                    Container(width: 38, height: 38, decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)), child: Icon(isIncome ? Icons.south_west_rounded : Icons.north_east_rounded, size: 19, color: isIncome ? _green : _red)),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          T(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: text)),
                                          T('$date${type.isNotEmpty ? ' · ${prettyKey(type)}' : ''}${notes.isNotEmpty ? ' · $notes' : ''}${(e['created_by'] ?? '').toString().isNotEmpty ? ' · ${e['created_by']}' : ''}', style: TextStyle(fontSize: 10.8, color: muted)),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    T('${isIncome ? '+' : '-'}${fmtNum(amount)} Birr', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: isIncome ? _green : _red)),
                                  ],
                                ),
                              );
                            }).toList(),
                          )
                  else
                    _requests.isEmpty
                        ? const PageCard(child: EmptyState(title: 'No expense requests yet', subtitle: 'Tap + to add an expense request', icon: Icons.fact_check_rounded))
                        : Column(
                            children: _requests.map((e) {
                              final status = (e['status'] ?? 'PENDING').toString().toUpperCase();
                              final statusColor = status == 'PAID' ? _blue : (status == 'APPROVED' ? _green : (status == 'REJECTED' ? _red : _orange));
                              return PageCard(
                                padding: const EdgeInsets.all(13),
                                margin: const EdgeInsets.only(bottom: 8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(child: T((e['description'] ?? e['category'] ?? 'Expense').toString(), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: text))),
                                        BranchChip(label: status, color: statusColor),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    T('${e['category'] ?? ''} · ${dateOnly(e['expenseDate'])} · Requested by ${e['requestedBy'] ?? '-'}${(e['vendorName'] ?? '').toString().isNotEmpty ? ' · ${e['vendorName']}' : ''}', style: TextStyle(fontSize: 10.8, color: muted)),
                                    const SizedBox(height: 4),
                                    T('${fmtNum(e['amount'])} Birr${(e['rejectionReason'] ?? '').toString().isNotEmpty ? ' · Rejected: ${e['rejectionReason']}' : ''}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: statusColor)),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                ],
              ],
            ),
    );
  }
}

class _AddExpenseSheet extends StatefulWidget {
  const _AddExpenseSheet({required this.branch});
  final String branch;
  @override
  State<_AddExpenseSheet> createState() => _AddExpenseSheetState();
}

class _AddExpenseSheetState extends State<_AddExpenseSheet> {
  final _desc = TextEditingController();
  final _amount = TextEditingController();
  final _requestedBy = TextEditingController();
  final _vendor = TextEditingController();
  final _po = TextEditingController();
  String _category = 'SUPPLIES';
  String _method = 'CASH';
  DateTime _date = DateTime.now();
  bool _saving = false;
  String? _error;
  static const categories = ['SUPPLIES', 'INVENTORY_PURCHASE', 'UTILITIES', 'MAINTENANCE', 'SALARIES', 'TRANSPORT', 'MARKETING', 'OTHER'];
  static const methods = ['CASH', 'BANK', 'CHEQUE', 'TRANSFER'];

  @override
  void dispose() { _desc.dispose(); _amount.dispose(); _requestedBy.dispose(); _vendor.dispose(); _po.dispose(); super.dispose(); }

  Future<void> _submit() async {
    if (_desc.text.trim().isEmpty) { setState(() => _error = 'Enter description'); return; }
    final amt = double.tryParse(_amount.text.trim());
    if (amt == null || amt <= 0) { setState(() => _error = 'Enter a valid amount'); return; }
    setState(() { _saving = true; _error = null; });
    final res = await Api.postJson('/finance/expenses', {
      'category': _category,
      'description': _desc.text.trim(),
      'amount': amt,
      'expenseDate': '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}',
      'requestedBy': _requestedBy.text.trim(),
      'vendorName': _vendor.text.trim(),
      'paymentMethod': _method,
      'poNumber': _po.text.trim(),
      'source': 'MANUAL',
    }, widget.branch);
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() { _saving = false; _error = errorText(res, 'Could not create expense'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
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
                T('Add Expense Request', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text)),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _category,
                  decoration: InputDecoration(labelText: tr('Category'), prefixIcon: Icon(Icons.category_rounded)),
                  items: categories.map((c) => DropdownMenuItem(value: c, child: T(prettyKey(c)))).toList(),
                  onChanged: (v) => setState(() => _category = v ?? 'SUPPLIES'),
                ),
                const SizedBox(height: 10),
                TextField(controller: _desc, decoration: InputDecoration(labelText: tr('Description *'), prefixIcon: Icon(Icons.notes_rounded))),
                const SizedBox(height: 10),
                TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: tr('Amount (Birr) *'), prefixIcon: Icon(Icons.payments_rounded))),
                const SizedBox(height: 10),
                InkWell(
                  onTap: () async {
                    final picked = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2020), lastDate: DateTime.now().add(const Duration(days: 1)));
                    if (picked != null) setState(() => _date = picked);
                  },
                  child: InputDecorator(
                    decoration: InputDecoration(labelText: tr('Expense date'), prefixIcon: Icon(Icons.calendar_month_rounded)),
                    child: T('${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}', style: TextStyle(color: text, fontSize: 13.5)),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _requestedBy, decoration: InputDecoration(labelText: tr('Requested by')))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: _vendor, decoration: InputDecoration(labelText: tr('Vendor')))),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: DropdownButtonFormField<String>(initialValue: _method, decoration: InputDecoration(labelText: tr('Payment method')), items: methods.map((m) => DropdownMenuItem(value: m, child: T(m))).toList(), onChanged: (v) => setState(() => _method = v ?? 'CASH'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: _po, decoration: InputDecoration(labelText: tr('PO number')))),
                  ],
                ),
                if (_error != null) ...[const SizedBox(height: 10), T(_error!, style: const TextStyle(color: _red, fontSize: 12))],
                const SizedBox(height: 14),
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
                          label: T(_saving ? 'Saving...' : 'Save Expense', style: const TextStyle(fontWeight: FontWeight.w800)),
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
// Expense Approval
// ===========================================================================
class ExpenseApprovalNative extends StatefulWidget {
  const ExpenseApprovalNative({super.key, required this.branch});
  final String branch;
  @override
  State<ExpenseApprovalNative> createState() => _ExpenseApprovalNativeState();
}

class _ExpenseApprovalNativeState extends State<ExpenseApprovalNative> {
  bool _loading = true;
  String? _error;
  String _status = 'PENDING';
  List<Map<String, dynamic>> _items = [];
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await Api.getBranchJson('/finance/expenses', widget.branch, params: {'status': _status, 'limit': '100'});
    if (!mounted) return;
    if (res.status == 200) {
      setState(() {
        _items = extractList(res.body, preferKeys: const ['data']);
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load expenses');
      });
    }
  }

  Future<void> _approve(Map<String, dynamic> e) async {
    final id = e['id'].toString();
    setState(() => _busy.add(id));
    final res = await Api.putJson('/finance/expenses/$id/approve', const {}, branch: widget.branch);
    if (!mounted) return;
    setState(() => _busy.remove(id));
    if (res.ok) {
      showSnack(context, 'Expense approved successfully');
      await _load();
    } else {
      showSnack(context, errorText(res, 'Could not approve expense'), error: true);
    }
  }

  Future<void> _reject(Map<String, dynamic> e) async {
    final id = e['id'].toString();
    final ctrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const T('Reject Expense'),
        content: TextField(controller: ctrl, autofocus: true, decoration: InputDecoration(labelText: tr('Rejection reason *'), hintText: tr('Enter reason...'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const T('Cancel')),
          FilledButton(
            onPressed: () {
              if (ctrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, ctrl.text.trim());
            },
            style: FilledButton.styleFrom(backgroundColor: _red),
            child: const T('Reject'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (reason == null) return;
    setState(() => _busy.add(id));
    final res = await Api.putJson('/finance/expenses/$id/reject', {'reason': reason}, branch: widget.branch);
    if (!mounted) return;
    setState(() => _busy.remove(id));
    if (res.ok) {
      showSnack(context, 'Expense rejected');
      await _load();
    } else {
      showSnack(context, errorText(res, 'Could not reject expense'), error: true);
    }
  }

  Future<void> _markPaid(Map<String, dynamic> e) async {
    final id = e['id'].toString();
    setState(() => _busy.add(id));
    final res = await Api.putJson('/finance/expenses/$id/mark-paid', const {}, branch: widget.branch);
    if (!mounted) return;
    setState(() => _busy.remove(id));
    if (res.ok) {
      showSnack(context, 'Expense marked as paid');
      await _load();
    } else {
      showSnack(context, errorText(res, 'Could not mark paid'), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    const statuses = ['PENDING', 'APPROVED', 'REJECTED', 'PAID', 'ALL'];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Expense Approval', subtitle: 'Branch: ${widget.branch} · Review, approve, reject and pay expense requests', icon: Icons.fact_check_rounded),
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: statuses.map((st) {
                final selected = _status == st;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: T(st == 'ALL' ? 'All' : prettyKey(st), style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: selected ? Colors.white : text)),
                    selected: selected,
                    onSelected: (_) { setState(() => _status = st); _load(); },
                    selectedColor: AppColors.primary,
                    backgroundColor: AppColors.card(dark),
                    side: BorderSide(color: selected ? AppColors.primary : AppColors.line(dark)),
                    showCheckmark: false,
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 10),
          if (_loading)
            const PageCard(child: LoadingState())
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else if (_items.isEmpty)
            PageCard(child: EmptyState(title: _status == 'PENDING' ? 'No pending expenses' : 'No ${_status.toLowerCase()} expenses', subtitle: 'Expense requests will appear here', icon: Icons.fact_check_rounded))
          else
            ..._items.map((e) {
              final id = e['id'].toString();
              final status = (e['status'] ?? 'PENDING').toString().toUpperCase();
              final busy = _busy.contains(id);
              final color = status == 'PAID' ? _blue : (status == 'APPROVED' ? _green : (status == 'REJECTED' ? _red : _orange));
              return PageCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: T((e['description'] ?? e['category'] ?? 'Expense').toString(), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: text))),
                        BranchChip(label: status, color: color),
                      ],
                    ),
                    const SizedBox(height: 4),
                    T('${e['category'] ?? ''} · ${e['expenseNumber'] ?? ''} · ${dateOnly(e['expenseDate'])}', style: TextStyle(fontSize: 11, color: muted)),
                    const SizedBox(height: 2),
                    T('Requested by: ${e['requestedBy'] ?? '-'}${(e['vendorName'] ?? '').toString().isNotEmpty ? ' · Vendor: ${e['vendorName']}' : ''}${(e['paymentMethod'] ?? '').toString().isNotEmpty ? ' · ${e['paymentMethod']}' : ''}', style: TextStyle(fontSize: 11, color: muted)),
                    const SizedBox(height: 6),
                    T('${fmtNum(e['amount'])} Birr', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: color)),
                    if ((e['rejectionReason'] ?? '').toString().isNotEmpty) ...[
                      const SizedBox(height: 5),
                      T('Rejection reason: ${e['rejectionReason']}', style: const TextStyle(fontSize: 11.5, color: _red, fontWeight: FontWeight.w600)),
                    ],
                    if (busy)
                      const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator(minHeight: 3))
                    else if (status == 'PENDING' || status == 'APPROVED')
                      Padding(
                        padding: const EdgeInsets.only(top: 9),
                        child: Row(
                          children: [
                            if (status == 'PENDING') ...[
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: () => _approve(e),
                                  style: FilledButton.styleFrom(backgroundColor: _green, foregroundColor: Colors.white, minimumSize: const Size(0, 38)),
                                  icon: const Icon(Icons.check_rounded, size: 17),
                                  label: const T('Approve', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () => _reject(e),
                                  style: OutlinedButton.styleFrom(foregroundColor: _red, side: const BorderSide(color: _red), minimumSize: const Size(0, 38)),
                                  icon: const Icon(Icons.close_rounded, size: 17),
                                  label: const T('Reject', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                                ),
                              ),
                            ],
                            if (status == 'APPROVED')
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: () => _markPaid(e),
                                  style: FilledButton.styleFrom(backgroundColor: _blue, foregroundColor: Colors.white, minimumSize: const Size(0, 38)),
                                  icon: const Icon(Icons.payments_rounded, size: 17),
                                  label: const T('Mark as Paid', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                                ),
                              ),
                          ],
                        ),
                      ),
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
// Budgets
// ===========================================================================
class BudgetsNative extends StatefulWidget {
  const BudgetsNative({super.key, required this.branch});
  final String branch;
  @override
  State<BudgetsNative> createState() => _BudgetsNativeState();
}

class _BudgetsNativeState extends State<BudgetsNative> {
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
    final res = await Api.getBranchJson('/finance/budgets', widget.branch, params: {'limit': '100'});
    if (!mounted) return;
    if (res.status == 200) {
      setState(() { _items = extractList(res.body, preferKeys: const ['data']); _loading = false; });
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not load budgets'); });
    }
  }

  Future<void> _openAdd() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AddBudgetSheet(branch: widget.branch),
    );
    if (saved == true && mounted) {
      showSnack(context, 'Budget created successfully');
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final total = _items.fold<double>(0, (s, b) => s + toNum(b['amount']));
    final spent = _items.fold<double>(0, (s, b) => s + toNum(b['spentAmount']));
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(
            title: 'Budgets',
            subtitle: 'Branch: ${widget.branch} · ${_items.length} budgets · planning and tracking',
            icon: Icons.savings_rounded,
            trailing: IconButton(
              onPressed: _openAdd,
              tooltip: tr('Add budget'),
              style: IconButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: 0.18), foregroundColor: Colors.white),
              icon: const Icon(Icons.add_rounded),
            ),
          ),
          Row(
            children: [
              Expanded(child: StatPill(label: 'Total Budget', value: fmtNum(total), color: AppColors.primary, sub: 'Birr')),
              const SizedBox(width: 10),
              Expanded(child: StatPill(label: 'Spent', value: fmtNum(spent), color: _red, sub: 'Birr')),
              const SizedBox(width: 10),
              Expanded(child: StatPill(label: 'Remaining', value: fmtNum(total - spent), color: _green, sub: 'Birr')),
            ],
          ),
          const SizedBox(height: 12),
          if (_loading)
            const PageCard(child: LoadingState())
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else if (_items.isEmpty)
            const PageCard(child: EmptyState(title: 'No budgets yet', subtitle: 'Tap + to create the first budget', icon: Icons.savings_rounded))
          else
            ..._items.map((b) {
              final amount = toNum(b['amount']);
              final used = toNum(b['spentAmount']);
              final remaining = amount - used;
              final rate = amount > 0 ? (used / amount).clamp(0.0, 1.0) : 0.0;
              final status = (b['status'] ?? 'APPROVED').toString().toUpperCase();
              return PageCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: T((b['name'] ?? 'Budget').toString(), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text))),
                        BranchChip(label: status, color: status == 'APPROVED' ? _green : _orange),
                      ],
                    ),
                    const SizedBox(height: 3),
                    T('${b['department'] ?? '-'} · FY ${b['fiscalYear'] ?? '-'}${(b['budgetNumber'] ?? '').toString().isNotEmpty ? ' · ${b['budgetNumber']}' : ''}', style: TextStyle(fontSize: 11, color: muted)),
                    const SizedBox(height: 9),
                    ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: rate, minHeight: 8, backgroundColor: AppColors.line(dark), color: rate > 0.9 ? _red : AppColors.primary)),
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        Expanded(child: miniStat('Budget', fmtNum(amount), text, muted)),
                        Expanded(child: miniStat('Spent', fmtNum(used), _red, muted)),
                        Expanded(child: miniStat('Remaining', fmtNum(remaining), remaining >= 0 ? _green : _red, muted)),
                        Expanded(child: miniStat('Used', '${(rate * 100).toStringAsFixed(1)}%', text, muted)),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _AddBudgetSheet extends StatefulWidget {
  const _AddBudgetSheet({required this.branch});
  final String branch;
  @override
  State<_AddBudgetSheet> createState() => _AddBudgetSheetState();
}

class _AddBudgetSheetState extends State<_AddBudgetSheet> {
  final _name = TextEditingController();
  final _dept = TextEditingController();
  final _year = TextEditingController(text: '${currentEthiopianDate().year} E.C.');
  final _amount = TextEditingController();
  final _desc = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() { _name.dispose(); _dept.dispose(); _year.dispose(); _amount.dispose(); _desc.dispose(); super.dispose(); }

  Future<void> _submit() async {
    if (_name.text.trim().isEmpty || _dept.text.trim().isEmpty || _year.text.trim().isEmpty) { setState(() => _error = 'Fill name, department and fiscal year'); return; }
    final amt = double.tryParse(_amount.text.trim());
    if (amt == null || amt <= 0) { setState(() => _error = 'Enter a valid budget amount'); return; }
    setState(() { _saving = true; _error = null; });
    final res = await Api.postJson('/finance/budgets', {
      'name': _name.text.trim(),
      'department': _dept.text.trim(),
      'fiscalYear': _year.text.trim(),
      'amount': amt,
      'description': _desc.text.trim(),
    }, widget.branch);
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() { _saving = false; _error = errorText(res, 'Could not create budget'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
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
                T('Add Budget', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text)),
                const SizedBox(height: 12),
                TextField(controller: _name, decoration: InputDecoration(labelText: tr('Budget name *'), prefixIcon: Icon(Icons.label_rounded))),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _dept, decoration: InputDecoration(labelText: tr('Department *')))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: _year, decoration: InputDecoration(labelText: tr('Fiscal year *')))),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: tr('Budget amount (Birr) *'), prefixIcon: Icon(Icons.payments_rounded))),
                const SizedBox(height: 10),
                TextField(controller: _desc, decoration: InputDecoration(labelText: tr('Description'), prefixIcon: Icon(Icons.notes_rounded))),
                if (_error != null) ...[const SizedBox(height: 10), T(_error!, style: const TextStyle(color: _red, fontSize: 12))],
                const SizedBox(height: 14),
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
                          label: T(_saving ? 'Saving...' : 'Save Budget', style: const TextStyle(fontWeight: FontWeight.w800)),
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
// Finance Payroll
// ===========================================================================
class FinancePayrollNative extends StatefulWidget {
  const FinancePayrollNative({super.key, required this.branch});
  final String branch;
  @override
  State<FinancePayrollNative> createState() => _FinancePayrollNativeState();
}

class _FinancePayrollNativeState extends State<FinancePayrollNative> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _report = {};
  List<Map<String, dynamic>> _payrolls = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final results = await Future.wait([
      Api.getBranchJson('/super-admin/report/payroll', widget.branch, params: {'branchCode': widget.branch}),
      Api.getBranchJson('/finance/payroll', widget.branch),
    ]);
    if (!mounted) return;
    if (results[0].status == 200 && results[0].data != null) {
      setState(() {
        _report = results[0].data!;
        _payrolls = results[1].status == 200 ? extractList(results[1].body, preferKeys: const ['data']) : [];
        _loading = false;
      });
    } else {
      setState(() { _loading = false; _error = errorText(results[0], 'Could not load payroll'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final branches = asListOfMaps(_report['branches']);
    return RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? const LoadingState(message: 'Loading payroll...')
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
              children: [
                NativePageHeader(title: 'Payroll', subtitle: 'Branch: ${widget.branch} · ${_report['currentEthMonthName'] ?? ''} ${_report['currentEthYear'] ?? ''} overview', icon: Icons.account_balance_wallet_rounded),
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
                      StatPill(label: 'Months Done', value: fmtNum(_report['grandDone']), color: _green),
                      StatPill(label: 'Months Pending', value: fmtNum(_report['grandPending']), color: _orange),
                      StatPill(label: 'Total Net Payroll', value: fmtNum(_report['grandNet']), color: AppColors.primary, sub: 'Birr'),
                      StatPill(label: 'Branches', value: fmtNum(branches.length), sub: 'In report'),
                    ],
                  ),
                  const SizedBox(height: 14),
                  ...branches.map((b) {
                    final months = asListOfMaps(b['months']);
                    final err = (b['error'] ?? '').toString();
                    return PageCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(child: T((b['branchName'] ?? b['branchCode'] ?? 'Branch').toString(), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text))),
                              BranchChip(label: '${b['branchCode'] ?? ''}'),
                            ],
                          ),
                          const SizedBox(height: 7),
                          Row(
                            children: [
                              Expanded(child: miniStat('Done', fmtNum(b['doneCount']), _green, muted)),
                              Expanded(child: miniStat('Pending', fmtNum(b['pendingCount']), _orange, muted)),
                              Expanded(child: miniStat('Staff', fmtNum(b['staffTotal']), text, muted)),
                              Expanded(child: miniStat('Net', fmtNum(b['totalNet']), AppColors.primary, muted)),
                            ],
                          ),
                          if (err.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            InfoBanner(text: err, icon: Icons.info_outline_rounded, color: _orange),
                          ],
                          if (months.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            ...months.map((m) => Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  child: Row(
                                    children: [
                                      Expanded(child: T('${m['month'] ?? ''}. ${m['monthName'] ?? monthName(m['month'])}', style: TextStyle(fontSize: 12.3, fontWeight: FontWeight.w700, color: text))),
                                      T('${m['started'] == true ? 'Started' : 'Not started'} · ${m['done'] == true ? 'DONE' : 'Pending'}${toNum(m['totalNet']) > 0 ? ' · ${fmtNum(m['totalNet'])} Birr' : ''}', style: TextStyle(fontSize: 10.8, color: muted)),
                                    ],
                                  ),
                                )),
                          ],
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 6),
                  T('Processed Payrolls', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
                  const SizedBox(height: 8),
                  if (_payrolls.isEmpty)
                    const PageCard(child: EmptyState(title: 'No processed payrolls', subtitle: 'Use HR → Payroll System to generate and lock monthly payroll', icon: Icons.account_balance_wallet_rounded))
                  else
                    ..._payrolls.map((p) => NativeRecordCard(item: p)),
                ],
              ],
            ),
    );
  }
}

// ===========================================================================
// SMS Counter
// ===========================================================================
class SmsCounterNative extends StatefulWidget {
  const SmsCounterNative({super.key, required this.branch});
  final String branch;
  @override
  State<SmsCounterNative> createState() => _SmsCounterNativeState();
}

class _SmsCounterNativeState extends State<SmsCounterNative> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _totals = {};
  List<Map<String, dynamic>> _byTemplate = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final res = await Api.getBranchJson('/sms/counter', widget.branch);
    if (!mounted) return;
    if (res.status == 200) {
      final d = res.data ?? {};
      setState(() {
        _totals = asMap(d['totals']);
        _byTemplate = asListOfMaps(d['byTemplate']);
        _loading = false;
      });
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not load SMS counter'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final totalSends = toNum(_totals['total_sends']);
    final totalSegments = toNum(_totals['total_segments']);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'SMS Counter', subtitle: 'Branch: ${widget.branch} · SMS sends, segments and template breakdown', icon: Icons.sms_rounded),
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
                StatPill(label: 'Total Sends', value: fmtNum(_totals['total_sends']), color: AppColors.primary, sub: '${fmtNum(_totals['total_segments'])} segments'),
                StatPill(label: 'Sent', value: fmtNum(_totals['sent']), color: _green),
                StatPill(label: 'Failed', value: fmtNum(_totals['failed']), color: toNum(_totals['failed']) > 0 ? _red : _green),
                StatPill(label: 'Pending', value: fmtNum(_totals['pending']), color: toNum(_totals['pending']) > 0 ? _orange : _green),
                StatPill(label: 'Today Sends', value: fmtNum(_totals['today_sends']), color: _blue, sub: '${fmtNum(_totals['today_segments'])} segments today'),
                StatPill(label: 'Avg Segments / SMS', value: totalSends > 0 ? (totalSegments / totalSends).toStringAsFixed(2) : '0', sub: 'Delivery estimate'),
              ],
            ),
            const SizedBox(height: 14),
            T('By Template', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
            const SizedBox(height: 8),
            if (_byTemplate.isEmpty)
              const PageCard(child: EmptyState(title: 'No SMS data yet', icon: Icons.sms_rounded))
            else
              ..._byTemplate.map((r) {
                final sends = toNum(r['sends']);
                final segments = toNum(r['segments']);
                final failed = toNum(r['failed']);
                final key = (r['template_key'] ?? 'template').toString();
                return PageCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: T(prettyKey(key), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: text))),
                          T('${fmtNum(sends)} sends · ${fmtNum(segments)} segments', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.primary)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: totalSends > 0 ? (sends / totalSends).clamp(0.0, 1.0) : 0, minHeight: 7, backgroundColor: AppColors.line(dark), color: AppColors.primary)),
                      const SizedBox(height: 7),
                      Row(
                        children: [
                          Expanded(child: miniStat('Sent', fmtNum(r['sent']), _green, muted)),
                          Expanded(child: miniStat('Failed', fmtNum(failed), failed > 0 ? _red : _green, muted)),
                          Expanded(child: miniStat('Pending', fmtNum(r['pending']), _orange, muted)),
                          Expanded(child: miniStat('Segments/SMS', sends > 0 ? (segments / sends).toStringAsFixed(2) : '0', text, muted)),
                        ],
                      ),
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
