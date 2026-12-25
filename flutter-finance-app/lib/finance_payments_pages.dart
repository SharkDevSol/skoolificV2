import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'api.dart';
import 'app_back.dart';
import 'ethiopian.dart';
import 'invoice_voucher.dart';
import 'native_common.dart';
import 'theme.dart';
import 'l10n.dart';

const _green = Color(0xFF107C41);
const _red = Color(0xFFD64545);
const _blue = Color(0xFF2563EB);
const _orange = Color(0xFFD97706);

Future<void> _callGuardianPhone(String phone) async {
  final digits = phone.replaceAll(RegExp(r'[^0-9+]'), '');
  if (digits.isEmpty) return;
  try {
    await launchUrl(Uri(scheme: 'tel', path: digits));
  } catch (_) {}
}

// ===========================================================================
// Monthly Payments (fixed amount, multi-month, family payment, receipts)
// ===========================================================================
class _SheetResult {
  final String? paidInvoiceId;
  final bool openFamily;
  final List<int> familyMonths;
  const _SheetResult.paid(this.paidInvoiceId) : openFamily = false, familyMonths = const [];
  const _SheetResult.family(this.familyMonths) : paidInvoiceId = null, openFamily = true;
}

double _invoiceBalance(Map<String, dynamic> inv) {
  final b = toNum(inv['netAmount']) - toNum(inv['paidAmount']);
  return b > 0 ? b : 0;
}

int _invoiceMonthNumber(Map<String, dynamic> inv) {
  final meta = asMap(inv['metadata']);
  final n = toInt(meta['monthNumber'] ?? inv['monthNumber'] ?? inv['month_number']);
  return n;
}

String _invoiceMonthLabel(Map<String, dynamic> inv) {
  final meta = asMap(inv['metadata']);
  return (meta['month'] ?? inv['month'] ?? '').toString().isNotEmpty ? (meta['month'] ?? inv['month']).toString() : 'Month ${_invoiceMonthNumber(inv)}';
}

class MonthlyPaymentsNative extends StatefulWidget {
  const MonthlyPaymentsNative({super.key, required this.branch});
  final String branch;
  @override
  State<MonthlyPaymentsNative> createState() => _MonthlyPaymentsNativeState();
}

class _MonthlyPaymentsNativeState extends State<MonthlyPaymentsNative> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _summary = {};
  List<Map<String, dynamic>> _classes = [];
  String? _openClass;
  Map<String, dynamic>? _classData;
  bool _classLoading = false;
  String _studentSearch = '';
  int? _backId;

  @override
  void initState() {
    super.initState();
    _backId = AppBack.register(_handleSystemBack);
    _load();
  }

  @override
  void dispose() {
    AppBack.unregister(_backId);
    super.dispose();
  }

  Future<bool> _handleSystemBack() async {
    if (_openClass != null) {
      setState(() {
        _openClass = null;
        _classData = null;
      });
      return true;
    }
    return false;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await Api.getBranchJson('/finance/monthly-payments-view/overview', widget.branch);
    if (!mounted) return;
    if (res.status == 200 && res.map != null) {
      final root = res.map!;
      final s = asMap(root['summary']);
      setState(() {
        _summary = s.isNotEmpty ? s : root;
        _classes = asListOfMaps(root['classes']);
        _loading = false;
      });
      if (_openClass != null) await _openClassDetails(_openClass!, silent: true);
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load monthly payments');
      });
    }
  }

  Future<void> _openClassDetails(String className, {bool silent = false}) async {
    setState(() {
      _openClass = className;
      _classLoading = true;
      if (!silent) _classData = null;
      if (!silent) _studentSearch = '';
    });
    final res = await Api.getBranchJson('/finance/monthly-payments-view/class/${Uri.encodeComponent(className)}', widget.branch);
    if (!mounted) return;
    if (res.status == 200 && res.map != null) {
      setState(() {
        _classData = Map<String, dynamic>.from(res.map!);
        _classLoading = false;
      });
    } else {
      setState(() {
        _classLoading = false;
        _classData = {'__error': errorText(res, 'Could not load class students')};
      });
    }
  }

  Future<void> _refreshAfterPayment() async {
    await _load();
    if (_openClass != null) await _openClassDetails(_openClass!, silent: true);
  }

  Future<void> _showReceiptSheet(String invoiceId) async {
    if (!mounted) return;
    await showInvoiceVoucher(context, widget.branch, invoiceId);
  }

  Future<void> _handleSheetResult(_SheetResult? result, Map<String, dynamic> student) async {
    if (result == null || !mounted) return;
    if (result.openFamily) {
      await _openFamilySheet(student, result.familyMonths);
      return;
    }
    if (result.paidInvoiceId != null) {
      showSnack(context, 'Payment recorded successfully. Receipt & SMS generated.');
      await _refreshAfterPayment();
      if (!mounted) return;
      await _showReceiptSheet(result.paidInvoiceId!);
    }
  }

  Future<void> _openPaymentSheet(Map<String, dynamic> student, Map<String, dynamic> invoice) async {
    final result = await showModalBottomSheet<_SheetResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _PaymentSheet(branch: widget.branch, student: student, invoice: invoice),
    );
    await _handleSheetResult(result, student);
  }

  Future<void> _openMultiMonthSheet(Map<String, dynamic> student) async {
    final result = await showModalBottomSheet<_SheetResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _MultiMonthSheet(branch: widget.branch, student: student),
    );
    await _handleSheetResult(result, student);
  }

  Future<void> _openFamilySheet(Map<String, dynamic> student, List<int> months) async {
    final result = await showModalBottomSheet<_SheetResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _FamilyPaymentSheet(branch: widget.branch, student: student, monthNumbers: months),
    );
    if (result == null || !mounted) return;
    if (result.paidInvoiceId != null) {
      showSnack(context, 'Family payment recorded. One receipt & one combined SMS generated.');
      await _refreshAfterPayment();
      if (!mounted) return;
      await _showReceiptSheet(result.paidInvoiceId!);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_openClass != null) return _buildClassDetail(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? const LoadingState(message: 'Loading monthly payments...')
          : _error != null
              ? ListView(children: [
                  NativePageHeader(title: 'Monthly Payments', subtitle: 'Collections, balances and class status', icon: Icons.payments_rounded),
                  ErrorState(message: _error!, onRetry: _load)
                ])
              : ListView(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
                  children: [
                    NativePageHeader(title: 'Monthly Payments', subtitle: 'Branch: ${widget.branch} · ${_classes.length} classes · tap a class to view students and record payments', icon: Icons.payments_rounded),
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: 1.55,
                      children: [
                        StatPill(label: 'Collected Today', value: fmtNum(_summary['todayCollected']), color: _green, sub: 'Birr'),
                        StatPill(label: 'Total Collected', value: fmtNum(_summary['totalCollected']), color: AppColors.primary, sub: 'All collections'),
                        StatPill(label: 'Pending (Unlocked)', value: fmtNum(_summary['unlockedTotalPending'] ?? _summary['totalPending']), color: _red, sub: 'Birr'),
                        StatPill(label: 'Total Students', value: fmtNum(_summary['totalStudents']), sub: '${fmtNum(_summary['payingStudents'])} paying · ${fmtNum(_summary['freeStudents'])} free'),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(child: T('Classes', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text))),
                        T('${_classes.length} classes', style: TextStyle(fontSize: 11.5, color: muted)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_classes.isEmpty)
                      const PageCard(child: EmptyState(title: 'No classes found', icon: Icons.class_rounded))
                    else
                      ..._classes.map(_classCard),
                  ],
                ),
    );
  }

  Widget _classCard(Map<String, dynamic> c) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final expected = toNum(c['unlockedTotalAmount']);
    final paid = toNum(c['unlockedTotalPaid']);
    final pending = toNum(c['unlockedTotalPending']);
    final rate = expected > 0 ? (paid / expected).clamp(0.0, 1.0) : 0.0;
    final name = (c['className'] ?? 'Class').toString();
    return InkWell(
      onTap: () => _openClassDetails(name),
      borderRadius: BorderRadius.circular(18),
      child: PageCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: T(name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text))),
                BranchChip(label: '${fmtNum(c['totalStudents'])} students'),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, color: muted),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: miniStat('Monthly Fee', fmtNum(c['monthlyFee']), text, muted)),
                Expanded(child: miniStat('Paid', fmtNum(paid), _green, muted)),
                Expanded(child: miniStat('Pending', fmtNum(pending), _red, muted)),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(value: rate, minHeight: 7, backgroundColor: AppColors.line(dark), color: AppColors.primary),
            ),
            const SizedBox(height: 5),
            T('${(rate * 100).toStringAsFixed(1)}% collected · Expected ${fmtNum(expected)} Birr', style: TextStyle(fontSize: 11, color: muted)),
          ],
        ),
      ),
    );
  }

  Widget _buildClassDetail(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final error = _classData?['__error']?.toString();
    final allStudents = _classData == null ? <Map<String, dynamic>>[] : asListOfMaps(_classData!['students']);
    final q = _studentSearch.trim().toLowerCase();
    final students = q.isEmpty
        ? allStudents
        : allStudents.where((s) => (s['studentName'] ?? '').toString().toLowerCase().contains(q) || (s['guardianName'] ?? '').toString().toLowerCase().contains(q)).toList();
    final summary = _classData == null ? <String, dynamic>{} : asMap(_classData!['summary']);
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(color: AppColors.card(dark), border: Border(bottom: BorderSide(color: AppColors.line(dark)))),
          child: Row(
            children: [
              IconButton(onPressed: () => setState(() { _openClass = null; _classData = null; }), icon: const Icon(Icons.arrow_back_rounded)),
              Expanded(child: T('Class $_openClass', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text))),
              IconButton(onPressed: () => _openClassDetails(_openClass!), icon: const Icon(Icons.refresh_rounded)),
            ],
          ),
        ),
        Expanded(
          child: _classLoading && _classData == null
              ? const LoadingState(message: 'Loading students...')
              : error != null
                  ? ListView(children: [ErrorState(message: error, onRetry: () => _openClassDetails(_openClass!))])
                  : RefreshIndicator(
                      onRefresh: () async {
                        await _load();
                        if (_openClass != null) await _openClassDetails(_openClass!, silent: true);
                      },
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
                        children: [
                          GridView.count(
                            crossAxisCount: 2,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            crossAxisSpacing: 10,
                            mainAxisSpacing: 10,
                            childAspectRatio: 1.65,
                            children: [
                              StatPill(label: 'Students', value: fmtNum(summary['totalStudents'] ?? allStudents.length), color: AppColors.primary),
                              StatPill(label: 'Paying', value: fmtNum(summary['payingStudents']), color: _green),
                              StatPill(label: 'Free', value: fmtNum(summary['freeStudents']), color: AppColors.accent),
                              StatPill(label: 'Pending', value: fmtNum(summary['unlockedTotalPending'] ?? summary['totalPending']), color: _red, sub: 'Birr'),
                            ],
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            onChanged: (v) => setState(() => _studentSearch = v),
                            decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: tr('Search student or guardian...')),
                          ),
                          const SizedBox(height: 12),
                          if (_classLoading) const LinearProgressIndicator(minHeight: 3),
                          if (students.isEmpty)
                            const PageCard(child: EmptyState(title: 'No students found', icon: Icons.people_alt_rounded))
                          else
                            ...students.map((s) => _studentCard(s)),
                        ],
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _studentCard(Map<String, dynamic> s) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final invoices = asListOfMaps(s['invoices']);
    final activeInvoices = invoices.where((i) => (i['status'] ?? '') != 'CANCELLED').toList()
      ..sort((a, b) => _invoiceMonthNumber(a).compareTo(_invoiceMonthNumber(b)));
    final isFree = s['is_free'] == true;
    final unpaidInvoices = activeInvoices.where((i) => (i['status'] ?? '') != 'PAID' && _invoiceBalance(i) > 0.009).toList();
    final firstUnpaidMonth = unpaidInvoices.isNotEmpty ? _invoiceMonthNumber(unpaidInvoices.first) : 0;
    return PageCard(
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: T((s['studentName'] ?? 'Student').toString(), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: text))),
              if (isFree) ...[BranchChip(label: 'FREE', color: AppColors.accent), const SizedBox(width: 5)],
              BranchChip(label: unpaidInvoices.isEmpty ? 'PAID' : '${unpaidInvoices.length} unpaid', color: unpaidInvoices.isEmpty ? _green : _red),
            ],
          ),
          const SizedBox(height: 4),
          T(
            'Paid ${fmtNum(s['totalPaid'])} · Balance ${fmtNum(s['totalBalance'])} · ${activeInvoices.length} invoice(s)${(s['guardianName'] ?? '').toString().isNotEmpty ? ' · ${s['guardianName']}' : ''}',
            style: TextStyle(fontSize: 11, color: muted),
          ),
          if ((s['guardianPhone'] ?? s['guardian_phone'] ?? '').toString().trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  const Icon(Icons.phone_rounded, size: 15, color: _green),
                  const SizedBox(width: 5),
                  Expanded(child: T('${s['guardianPhone'] ?? s['guardian_phone']}', style: TextStyle(fontSize: 11.3, color: text, fontWeight: FontWeight.w700))),
                  TextButton.icon(
                    onPressed: () => _callGuardianPhone((s['guardianPhone'] ?? s['guardian_phone']).toString()),
                    style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2), minimumSize: const Size(0, 28)),
                    icon: const Icon(Icons.call_rounded, size: 15),
                    label: const T('Call Guardian', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ),
          if (unpaidInvoices.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _openMultiMonthSheet(s),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    minimumSize: const Size(0, 34),
                    side: BorderSide(color: AppColors.primary.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.playlist_add_check_rounded, size: 16),
                  label: const T('Pay Multiple Months', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w800)),
                ),
                if (firstUnpaidMonth > 0)
                  OutlinedButton.icon(
                    onPressed: () => _openFamilySheet(s, [firstUnpaidMonth]),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      minimumSize: const Size(0, 34),
                      side: BorderSide(color: AppColors.primary.withValues(alpha: 0.5)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.family_restroom_rounded, size: 16),
                    label: const T('Family Payment', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w800)),
                  ),
              ],
            ),
          ],
          if (activeInvoices.isNotEmpty) ...activeInvoices.map((inv) => _invoiceRow(s, inv)),
        ],
      ),
    );
  }

  Widget _invoiceRow(Map<String, dynamic> s, Map<String, dynamic> inv) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final meta = asMap(inv['metadata']);
    final net = toNum(inv['netAmount']);
    final paid = toNum(inv['paidAmount']);
    final balance = net - paid;
    final status = (inv['status'] ?? '').toString();
    final paidOff = status == 'PAID' || balance <= 0.009;
    final month = (meta['month'] ?? '').toString();
    final label = month.isNotEmpty ? month : (inv['invoiceNumber'] ?? 'Invoice').toString();
    final due = dateOnly(inv['dueDate']);
    final invoiceId = (inv['id'] ?? '').toString();
    return Container(
      margin: const EdgeInsets.only(top: 7),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(color: AppColors.scaffold(dark), borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line(dark))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(child: T(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: text))),
                        if (status == 'PARTIALLY_PAID') ...[const SizedBox(width: 5), const BranchChip(label: 'PARTIAL', color: _orange)],
                      ],
                    ),
                    const SizedBox(height: 2),
                    T('Total ${fmtNum(net)} · Paid ${fmtNum(paid)} · Balance ${fmtNum(balance > 0 ? balance : 0)}${due.isNotEmpty ? ' · Due $due' : ''}', style: TextStyle(fontSize: 10.5, color: muted)),
                  ],
                ),
              ),
              if (paidOff)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: _green.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(12)),
                  child: const T('PAID', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: _green)),
                ),
            ],
          ),
          if (!paidOff || paid > 0) ...[
            const SizedBox(height: 7),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (invoiceId.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => _showReceiptSheet(invoiceId),
                    style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7), minimumSize: const Size(0, 34)),
                    icon: const Icon(Icons.description_outlined, size: 15),
                    label: T('Invoice', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w800)),
                  ),
                if (invoiceId.isNotEmpty && (paid > 0 || !paidOff)) const SizedBox(width: 4),
                if (paid > 0 && invoiceId.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () => _showReceiptSheet(invoiceId),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                      minimumSize: const Size(0, 34),
                      side: BorderSide(color: _green.withValues(alpha: 0.5)),
                      foregroundColor: _green,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.receipt_long_rounded, size: 15),
                    label: const T('Show Receipt', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w800)),
                  ),
                if (paid > 0 && !paidOff) const SizedBox(width: 7),
                if (!paidOff)
                  FilledButton.icon(
                    onPressed: () => _openPaymentSheet(s, inv),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                      minimumSize: const Size(0, 34),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.payments_rounded, size: 15),
                    label: const T('Pay', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Single invoice payment sheet (amount is fixed / non-editable)
// ---------------------------------------------------------------------------
class _PaymentSheet extends StatefulWidget {
  const _PaymentSheet({required this.branch, required this.student, required this.invoice});
  final String branch;
  final Map<String, dynamic> student;
  final Map<String, dynamic> invoice;

  @override
  State<_PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends State<_PaymentSheet> {
  final _reference = TextEditingController();
  final _notes = TextEditingController();
  String _method = 'CASH';
  DateTime _date = DateTime.now();
  bool _saving = false;
  String? _error;
  String _regType = 'none';

  static const methods = ['CASH', 'CBE', 'ABAY', 'ABYSSINIA', 'EBIRR', 'COOPAY_EBIRR', 'AWASH', 'HIJRA', 'DASHEN', 'RAMIS', 'COOPERATIVE', 'TELEBIRR', 'MPESA', 'MOBILE_MONEY', 'ONLINE'];

  Map<String, dynamic> get _meta => asMap(widget.invoice['metadata']);
  double get _oldReg => toNum(_meta['oldRegistrationFee']);
  double get _newReg => toNum(_meta['newRegistrationFee']);
  int get _monthNumber => toInt(_meta['monthNumber']);
  bool get _hasRegOptions => _oldReg > 0 || _newReg > 0;

  double _netFor(String regType) {
    var net = toNum(widget.invoice['netAmount']);
    if (!_hasRegOptions) return net;
    final appliedType = (_meta['studentType'] ?? 'new').toString();
    final appliedReg = appliedType == 'old' ? _oldReg : _newReg;
    if (regType == 'none' && _monthNumber != 1 && appliedReg > 0) {
      net -= appliedReg;
    } else if (regType == 'old' || regType == 'new') {
      final target = regType == 'old' ? _oldReg : _newReg;
      net = net - appliedReg + target;
    }
    return net < 0 ? 0 : net;
  }

  @override
  void initState() {
    super.initState();
    if (_hasRegOptions) {
      _regType = _monthNumber == 1 ? ((_meta['studentType'] ?? 'new').toString() == 'old' ? 'old' : 'new') : 'none';
    }
  }

  double get _remaining {
    final net = _netFor(_regType);
    final paid = toNum(widget.invoice['paidAmount']);
    final r = net - paid;
    return r > 0 ? r : 0;
  }

  @override
  void dispose() {
    _reference.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _submit() async {
    if (_saving) return;
    final amount = _remaining;
    if (amount <= 0.009) {
      setState(() => _error = 'Nothing left to pay on this invoice');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final localDate = DateTime(_date.year, _date.month, _date.day, 12, 0, 0);
    final fields = <String, String>{
      'invoiceId': (widget.invoice['id'] ?? '').toString(),
      'amount': amount.toStringAsFixed(2),
      'paymentMethod': _method,
      'paymentDate': localDate.toIso8601String(),
    };
    if (_hasRegOptions) fields['registrationFeeType'] = _regType;
    if (_reference.text.trim().isNotEmpty) fields['reference'] = _reference.text.trim();
    if (_notes.text.trim().isNotEmpty) fields['notes'] = _notes.text.trim();
    final res = await Api.postMultipartBranch('/finance/payments', widget.branch, fields);
    if (!mounted) return;
    if (res.offlineQueued) {
      showSnack(context, res.map?['message']?.toString() ?? 'Saved offline — it will sync automatically when the connection returns.');
      Navigator.of(context).pop();
      return;
    }
    if (res.ok) {
      Navigator.of(context).pop(_SheetResult.paid((widget.invoice['id'] ?? '').toString()));
    } else {
      setState(() {
        _saving = false;
        _error = errorText(res, 'Payment failed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final inv = widget.invoice;
    final meta = _meta;
    final net = _netFor(_regType);
    final paid = toNum(inv['paidAmount']);
    final balance = net - paid;
    final month = (meta['month'] ?? '').toString();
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
                T('Record Payment', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text)),
                const SizedBox(height: 4),
                T('${widget.student['studentName'] ?? 'Student'}${month.isNotEmpty ? ' · $month' : ''}', style: TextStyle(fontSize: 12.5, color: muted)),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: AppColors.scaffold(dark), borderRadius: BorderRadius.circular(11), border: Border.all(color: AppColors.line(dark))),
                  child: T('Invoice total ${fmtNum(net)} · Paid ${fmtNum(paid)} · Balance ${fmtNum(balance > 0 ? balance : 0)} Birr', style: TextStyle(fontSize: 11.5, color: text, fontWeight: FontWeight.w600)),
                ),
                if (_hasRegOptions) ...[
                  const SizedBox(height: 12),
                  T('Registration fee option', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: text)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      if (_monthNumber != 1) _regChip('No reg. fee', _regType == 'none', () => setState(() => _regType = 'none')),
                      if (_oldReg > 0) _regChip('Old ${fmtNum(_oldReg)}', _regType == 'old', () => setState(() => _regType = 'old')),
                      if (_newReg > 0) _regChip('New ${fmtNum(_newReg)}', _regType == 'new', () => setState(() => _regType = 'new')),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                InputDecorator(
                  decoration: InputDecoration(
                    labelText: tr('Amount (fixed — not editable)'),
                    prefixIcon: const Icon(Icons.lock_rounded, size: 20),
                    filled: true,
                    fillColor: AppColors.scaffold(dark),
                  ),
                  child: T(
                    '${_remaining.toStringAsFixed(2)} Birr',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: text),
                  ),
                ),
                const SizedBox(height: 4),
                T('The full outstanding balance is charged. Change the registration fee option above to adjust it.', style: TextStyle(fontSize: 10.5, color: muted)),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _method,
                  decoration: InputDecoration(labelText: tr('Payment method'), prefixIcon: Icon(Icons.account_balance_wallet_rounded)),
                  items: methods.map((m) => DropdownMenuItem(value: m, child: T(m.replaceAll('_', ' ')))).toList(),
                  onChanged: (v) => setState(() => _method = v ?? 'CASH'),
                ),
                const SizedBox(height: 10),
                InkWell(
                  onTap: _pickDate,
                  child: InputDecorator(
                    decoration: InputDecoration(labelText: tr('Payment date'), prefixIcon: Icon(Icons.calendar_month_rounded)),
                    child: T('${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}', style: TextStyle(color: text, fontSize: 13.5)),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(controller: _reference, decoration: InputDecoration(labelText: tr('Reference (optional)'))),
                const SizedBox(height: 10),
                TextField(controller: _notes, decoration: InputDecoration(labelText: tr('Notes (optional)'))),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _saving ? null : () => Navigator.of(context).pop(_SheetResult.family([_monthNumber])),
                    icon: const Icon(Icons.family_restroom_rounded, size: 18),
                    label: const T('Pay Family (same guardian)', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: _red.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                    child: T(_error!, style: const TextStyle(color: _red, fontSize: 12)),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _saving ? null : () => Navigator.of(context).pop(),
                        child: const T('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: SizedBox(
                        height: 46,
                        child: FilledButton.icon(
                          onPressed: _saving ? null : _submit,
                          style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                          icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.check_circle_rounded, size: 19),
                          label: T(_saving ? 'Saving...' : 'Confirm Payment', style: const TextStyle(fontWeight: FontWeight.w800)),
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

  Widget _regChip(String label, bool selected, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppColors.primary : AppColors.scaffold(Theme.of(context).brightness == Brightness.dark),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: selected ? AppColors.primary : AppColors.line(Theme.of(context).brightness == Brightness.dark)),
          ),
          child: T(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: selected ? Colors.white : AppColors.text(Theme.of(context).brightness == Brightness.dark))),
        ),
      );
}

// ---------------------------------------------------------------------------
// Multi-month payment sheet
// ---------------------------------------------------------------------------
class _MultiMonthSheet extends StatefulWidget {
  const _MultiMonthSheet({required this.branch, required this.student});
  final String branch;
  final Map<String, dynamic> student;
  @override
  State<_MultiMonthSheet> createState() => _MultiMonthSheetState();
}

class _MultiMonthSheetState extends State<_MultiMonthSheet> {
  final _reference = TextEditingController();
  final _notes = TextEditingController();
  final Set<String> _selected = {};
  String _method = 'CASH';
  DateTime _date = DateTime.now();
  bool _saving = false;
  String? _error;

  static const methods = ['CASH', 'CBE', 'ABAY', 'ABYSSINIA', 'EBIRR', 'COOPAY_EBIRR', 'AWASH', 'HIJRA', 'DASHEN', 'RAMIS', 'COOPERATIVE', 'TELEBIRR', 'MPESA', 'MOBILE_MONEY', 'ONLINE'];

  List<Map<String, dynamic>> get _unpaid {
    final invs = asListOfMaps(widget.student['invoices'])
        .where((i) => (i['status'] ?? '') != 'CANCELLED' && _invoiceBalance(i) > 0.009)
        .toList()
      ..sort((a, b) => _invoiceMonthNumber(a).compareTo(_invoiceMonthNumber(b)));
    return invs;
  }

  @override
  void initState() {
    super.initState();
    final unpaid = _unpaid;
    if (unpaid.isNotEmpty) _selected.add(unpaid.first['id'].toString());
  }

  @override
  void dispose() {
    _reference.dispose();
    _notes.dispose();
    super.dispose();
  }

  bool _canToggle(Map<String, dynamic> inv) {
    final id = inv['id'].toString();
    if (_selected.contains(id)) return true;
    final unpaid = _unpaid;
    if (_selected.isEmpty) return unpaid.isNotEmpty && unpaid.first['id'].toString() == id;
    final selectedInvs = unpaid.where((i) => _selected.contains(i['id'].toString())).toList();
    if (selectedInvs.isEmpty) return false;
    selectedInvs.sort((a, b) => _invoiceMonthNumber(a).compareTo(_invoiceMonthNumber(b)));
    final lastMonth = _invoiceMonthNumber(selectedInvs.last);
    final next = unpaid.where((i) => _invoiceMonthNumber(i) > lastMonth).toList();
    return next.isNotEmpty && next.first['id'].toString() == id;
  }

  void _toggle(Map<String, dynamic> inv) {
    if (!_canToggle(inv)) return;
    final id = inv['id'].toString();
    final m = _invoiceMonthNumber(inv);
    setState(() {
      if (_selected.contains(id)) {
        // Deselecting a month also deselects all later months (keeps sequence).
        final keep = _unpaid.where((i) => _invoiceMonthNumber(i) < m).map((i) => i['id'].toString()).toSet();
        final next = _selected.where(keep.contains).toList();
        _selected
          ..clear()
          ..addAll(next);
      } else {
        _selected.add(id);
      }
    });
  }

  List<Map<String, dynamic>> get _selectedInvoices => _unpaid.where((i) => _selected.contains(i['id'].toString())).toList();
  double get _total => _selectedInvoices.fold<double>(0, (s, i) => s + _invoiceBalance(i));

  Future<void> _pickDate() async {
    final picked = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2020), lastDate: DateTime.now().add(const Duration(days: 1)));
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _submit() async {
    if (_saving) return;
    final selected = _selectedInvoices;
    if (selected.isEmpty) {
      setState(() => _error = 'Select at least one month');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final localDate = DateTime(_date.year, _date.month, _date.day, 12, 0, 0);
    final payload = <String, dynamic>{
      'invoiceIds': selected.map((i) => i['id'].toString()).toList(),
      'amounts': selected.map((i) => _invoiceBalance(i)).toList(),
      'paymentMethod': _method,
      'paymentDate': localDate.toIso8601String(),
      if (_reference.text.trim().isNotEmpty) 'reference': _reference.text.trim(),
      if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
    };
    final res = await Api.postJson('/finance/payments/multi', payload, widget.branch);
    if (!mounted) return;
    if (res.offlineQueued) {
      showSnack(context, res.map?['message']?.toString() ?? 'Saved offline — it will sync automatically when the connection returns.');
      Navigator.of(context).pop();
      return;
    }
    if (res.ok) {
      Navigator.of(context).pop(_SheetResult.paid(selected.first['id'].toString()));
    } else {
      setState(() {
        _saving = false;
        _error = errorText(res, 'Multi-month payment failed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final unpaid = _unpaid;
    final selectedInvs = _selectedInvoices;
    final selectedMonths = selectedInvs.map(_invoiceMonthNumber).where((n) => n > 0).toSet().toList()..sort();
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
                T('Pay Multiple Months', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text)),
                const SizedBox(height: 4),
                T('${widget.student['studentName'] ?? 'Student'} · select consecutive unpaid months', style: TextStyle(fontSize: 12.3, color: muted)),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: AppColors.scaffold(dark), borderRadius: BorderRadius.circular(11), border: Border.all(color: AppColors.line(dark))),
                  child: T('One payment, one receipt and one SMS for all selected months.', style: TextStyle(fontSize: 11.5, color: text, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(height: 10),
                if (unpaid.isEmpty)
                  T('No unpaid months available for this student.', style: TextStyle(fontSize: 12.5, color: muted))
                else ...[
                  T('Unpaid months', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: text)),
                  const SizedBox(height: 6),
                  ...unpaid.map((inv) {
                    final id = inv['id'].toString();
                    final selected = _selected.contains(id);
                    final can = _canToggle(inv);
                    final m = _invoiceMonthNumber(inv);
                    final label = _invoiceMonthLabel(inv);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: InkWell(
                        onTap: can ? () => _toggle(inv) : null,
                        borderRadius: BorderRadius.circular(11),
                        child: Opacity(
                          opacity: can || selected ? 1 : 0.45,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: selected ? AppColors.primary.withValues(alpha: 0.10) : AppColors.scaffold(dark),
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(color: selected ? AppColors.primary : AppColors.line(dark)),
                            ),
                            child: Row(
                              children: [
                                Icon(selected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, size: 20, color: selected ? AppColors.primary : muted),
                                const SizedBox(width: 8),
                                Expanded(child: T('$m. $label', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: text))),
                                T('${_invoiceBalance(inv).toStringAsFixed(2)} Birr', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: selected ? AppColors.primary : text)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 4),
                  InputDecorator(
                    decoration: InputDecoration(labelText: tr('Total amount (fixed — not editable)'), prefixIcon: const Icon(Icons.lock_rounded, size: 20), filled: true, fillColor: AppColors.scaffold(dark)),
                    child: T('${_total.toStringAsFixed(2)} Birr', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: text)),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _method,
                    decoration: InputDecoration(labelText: tr('Payment method'), prefixIcon: Icon(Icons.account_balance_wallet_rounded)),
                    items: methods.map((m) => DropdownMenuItem(value: m, child: T(m.replaceAll('_', ' ')))).toList(),
                    onChanged: (v) => setState(() => _method = v ?? 'CASH'),
                  ),
                  const SizedBox(height: 10),
                  InkWell(
                    onTap: _pickDate,
                    child: InputDecorator(
                      decoration: InputDecoration(labelText: tr('Payment date'), prefixIcon: Icon(Icons.calendar_month_rounded)),
                      child: T('${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}', style: TextStyle(color: text, fontSize: 13.5)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: _reference, decoration: InputDecoration(labelText: tr('Reference (optional)'))),
                  const SizedBox(height: 10),
                  TextField(controller: _notes, decoration: InputDecoration(labelText: tr('Notes (optional)'))),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: (_saving || selectedInvs.isEmpty) ? null : () => Navigator.of(context).pop(_SheetResult.family(selectedMonths)),
                      icon: const Icon(Icons.family_restroom_rounded, size: 18),
                      label: T('Pay Family for selected month(s) (${selectedMonths.map(monthName).join(', ')})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5)),
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: _red.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                    child: T(_error!, style: const TextStyle(color: _red, fontSize: 12)),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: OutlinedButton(onPressed: _saving ? null : () => Navigator.of(context).pop(), child: const T('Cancel'))),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: SizedBox(
                        height: 46,
                        child: FilledButton.icon(
                          onPressed: (_saving || selectedInvs.isEmpty) ? null : _submit,
                          style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                          icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.check_circle_rounded, size: 19),
                          label: T(_saving ? 'Saving...' : 'Pay ${selectedInvs.length} Month(s)', style: const TextStyle(fontWeight: FontWeight.w800)),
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

// ---------------------------------------------------------------------------
// Family payment sheet
// ---------------------------------------------------------------------------
class _FamilyPaymentSheet extends StatefulWidget {
  const _FamilyPaymentSheet({required this.branch, required this.student, required this.monthNumbers});
  final String branch;
  final Map<String, dynamic> student;
  final List<int> monthNumbers;
  @override
  State<_FamilyPaymentSheet> createState() => _FamilyPaymentSheetState();
}

class _FamilyPaymentSheetState extends State<_FamilyPaymentSheet> {
  final _reference = TextEditingController();
  final _notes = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  String? _error;
  Map<String, dynamic> _guardian = {};
  List<Map<String, dynamic>> _rows = [];
  final Map<String, bool> _selected = {};
  String _method = 'CASH';
  DateTime _date = DateTime.now();
  late List<int> _months;

  static const methods = ['CASH', 'CBE', 'ABAY', 'ABYSSINIA', 'EBIRR', 'COOPAY_EBIRR', 'AWASH', 'HIJRA', 'DASHEN', 'RAMIS', 'COOPERATIVE', 'TELEBIRR', 'MPESA', 'MOBILE_MONEY', 'ONLINE'];

  @override
  void initState() {
    super.initState();
    _months = widget.monthNumbers.where((n) => n > 0).toSet().toList()..sort();
    _load();
  }

  @override
  void dispose() {
    _reference.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final studentId = (widget.student['studentId'] ?? '').toString();
    final res = await Api.getBranchJson('/finance/monthly-payments-view/student/$studentId/family', widget.branch);
    if (!mounted) return;
    if (res.status != 200 || res.map == null) {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load family students');
      });
      return;
    }
    final data = res.map!;
    final guardian = asMap(data['guardian']);
    final rawStudents = asListOfMaps(data['students']);
    final rows = <Map<String, dynamic>>[];
    final months = _months;
    final isSingle = months.length == 1;
    final maxTarget = months.isEmpty ? 0 : months.reduce((a, b) => a > b ? a : b);
    final targetLabel = months.map(monthName).join(', ');
    for (final st in rawStudents) {
      final invs = asListOfMaps(st['invoices']).where((inv) => (inv['status'] ?? '') != 'CANCELLED').toList()
        ..sort((a, b) => _invoiceMonthNumber(a).compareTo(_invoiceMonthNumber(b)));
      final unpaid = invs.where((inv) => _invoiceBalance(inv) > 0.009).toList();
      String status = 'eligible';
      String reason = '';
      var matching = <Map<String, dynamic>>[];
      var extraMonths = <String>[];
      if (isSingle) {
        final m = months.first;
        final invM = invs.where((inv) => _invoiceMonthNumber(inv) == m).cast<Map<String, dynamic>?>().firstOrNull;
        if (invM == null) {
          status = 'blocked';
          reason = 'No ${monthName(m)} invoice for this student';
        } else if (_invoiceBalance(invM) <= 0.009) {
          status = 'paid';
          reason = 'Already paid for ${monthName(m)}';
        } else {
          final earlierUnpaid = unpaid.where((inv) => _invoiceMonthNumber(inv) < m).toList();
          if (earlierUnpaid.isNotEmpty) {
            status = 'blocked';
            reason = 'Hasn\'t paid ${earlierUnpaid.map((i) => _invoiceMonthLabel(i)).join(' and ')} yet';
          } else {
            matching = [invM];
          }
        }
      } else {
        matching = unpaid.where((inv) => _invoiceMonthNumber(inv) <= maxTarget).toList();
        if (matching.isEmpty) {
          final targetInvs = invs.where((inv) => months.contains(_invoiceMonthNumber(inv))).toList();
          final allTargetPaid = targetInvs.isNotEmpty && targetInvs.every((inv) => _invoiceBalance(inv) <= 0.009);
          status = allTargetPaid ? 'paid' : 'blocked';
          reason = allTargetPaid ? 'Already paid for $targetLabel' : 'No unpaid months for $targetLabel';
        } else {
          extraMonths = matching.where((inv) => !months.contains(_invoiceMonthNumber(inv))).map(_invoiceMonthLabel).toSet().toList();
        }
      }
      final row = Map<String, dynamic>.from(st);
      row['__matching'] = matching;
      row['__extraMonths'] = extraMonths;
      row['__status'] = status;
      row['__reason'] = reason;
      row['__amount'] = matching.fold<double>(0, (s, inv) => s + _invoiceBalance(inv));
      rows.add(row);
      _selected[st['studentId'].toString()] = status == 'eligible';
    }
    setState(() {
      _guardian = guardian;
      _rows = rows;
      _loading = false;
    });
  }

  List<Map<String, dynamic>> get _selectedRows => _rows.where((r) => _selected[r['studentId'].toString()] == true && r['__status'] == 'eligible').toList();
  double get _total => _selectedRows.fold<double>(0, (s, r) => s + toNum(r['__amount']));

  Future<void> _pickDate() async {
    final picked = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2020), lastDate: DateTime.now().add(const Duration(days: 1)));
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _submit() async {
    if (_saving) return;
    final rows = _selectedRows;
    final allInvoices = <Map<String, dynamic>>[];
    for (final r in rows) {
      allInvoices.addAll(asListOfMaps(r['__matching']));
    }
    if (allInvoices.isEmpty) {
      setState(() => _error = 'Select at least one eligible student');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final localDate = DateTime(_date.year, _date.month, _date.day, 12, 0, 0);
    final payload = <String, dynamic>{
      'invoiceIds': allInvoices.map((i) => i['id'].toString()).toList(),
      'amounts': allInvoices.map(_invoiceBalance).toList(),
      'paymentMethod': _method,
      'paymentDate': localDate.toIso8601String(),
      if (_reference.text.trim().isNotEmpty) 'reference': _reference.text.trim(),
      if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
    };
    final res = await Api.postJson('/finance/payments/multi', payload, widget.branch);
    if (!mounted) return;
    if (res.offlineQueued) {
      showSnack(context, res.map?['message']?.toString() ?? 'Saved offline — it will sync automatically when the connection returns.');
      Navigator.of(context).pop();
      return;
    }
    if (res.ok) {
      Navigator.of(context).pop(_SheetResult.paid(allInvoices.first['id'].toString()));
    } else {
      setState(() {
        _saving = false;
        _error = errorText(res, 'Family payment failed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final selectedCount = _selectedRows.length;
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
                T('Family Payment', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text)),
                const SizedBox(height: 4),
                if (_loading)
                  const LoadingState(message: 'Loading family students...')
                else if (_error != null && _rows.isEmpty)
                  ErrorState(message: _error!, onRetry: _load)
                else ...[
                  Row(
                    children: [
                      Expanded(child: T('Guardian: ${_guardian['name'] ?? '-'}${(_guardian['phone'] ?? '').toString().isNotEmpty ? ' · ${_guardian['phone']}' : ''}', style: TextStyle(fontSize: 12.3, color: muted, fontWeight: FontWeight.w700))),
                      if ((_guardian['phone'] ?? '').toString().trim().isNotEmpty)
                        TextButton.icon(
                          onPressed: () => _callGuardianPhone(_guardian['phone'].toString()),
                          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), minimumSize: const Size(0, 32)),
                          icon: const Icon(Icons.call_rounded, size: 16),
                          label: const T('Call', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  T('Months: ${_months.map(monthName).join(', ')}', style: TextStyle(fontSize: 12.3, color: text, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  if (_rows.isEmpty)
                    const EmptyState(title: 'No students found for this family', icon: Icons.family_restroom_rounded)
                  else ...[
                    ..._rows.map((r) {
                      final sid = r['studentId'].toString();
                      final eligible = r['__status'] == 'eligible';
                      final checked = eligible && (_selected[sid] == true);
                      final matching = asListOfMaps(r['__matching']);
                      final paidMonths = matching.map(_invoiceMonthLabel).toSet().join(', ');
                      final extra = (r['__extraMonths'] as List?)?.map((e) => e.toString()).toList() ?? [];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: InkWell(
                          onTap: !eligible ? null : () => setState(() => _selected[sid] = !checked),
                          borderRadius: BorderRadius.circular(11),
                          child: Opacity(
                            opacity: eligible ? 1 : 0.72,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                              decoration: BoxDecoration(
                                color: checked ? AppColors.primary.withValues(alpha: 0.10) : AppColors.scaffold(dark),
                                borderRadius: BorderRadius.circular(11),
                                border: Border.all(color: checked ? AppColors.primary : AppColors.line(dark)),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(checked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, size: 20, color: checked ? AppColors.primary : muted),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        T('${r['name'] ?? 'Student'} (${r['className'] ?? ''})', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: text)),
                                        const SizedBox(height: 2),
                                        if (eligible)
                                          T('$paidMonths${extra.isNotEmpty ? ' · includes ${extra.join(', ')}' : ''}', style: TextStyle(fontSize: 10.7, color: muted, fontWeight: FontWeight.w600))
                                        else
                                          T((r['__reason'] ?? '').toString(), style: TextStyle(fontSize: 10.7, color: r['__status'] == 'paid' ? _green : _red, fontWeight: FontWeight.w700)),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  T(eligible ? '${toNum(r['__amount']).toStringAsFixed(2)} Birr' : '—', style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w900, color: eligible ? AppColors.primary : muted)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 4),
                    InputDecorator(
                      decoration: InputDecoration(labelText: tr('Total family amount (fixed — not editable)'), prefixIcon: const Icon(Icons.lock_rounded, size: 20), filled: true, fillColor: AppColors.scaffold(dark)),
                      child: T('${_total.toStringAsFixed(2)} Birr', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: text)),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: _method,
                      decoration: InputDecoration(labelText: tr('Payment method'), prefixIcon: Icon(Icons.account_balance_wallet_rounded)),
                      items: methods.map((m) => DropdownMenuItem(value: m, child: T(m.replaceAll('_', ' ')))).toList(),
                      onChanged: (v) => setState(() => _method = v ?? 'CASH'),
                    ),
                    const SizedBox(height: 10),
                    InkWell(
                      onTap: _pickDate,
                      child: InputDecorator(
                        decoration: InputDecoration(labelText: tr('Payment date'), prefixIcon: Icon(Icons.calendar_month_rounded)),
                        child: T('${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}', style: TextStyle(color: text, fontSize: 13.5)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(controller: _reference, decoration: InputDecoration(labelText: tr('Reference (optional)'))),
                    const SizedBox(height: 10),
                    TextField(controller: _notes, decoration: InputDecoration(labelText: tr('Notes (optional)'))),
                  ],
                ],
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: _red.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                    child: T(_error!, style: const TextStyle(color: _red, fontSize: 12)),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: OutlinedButton(onPressed: _saving ? null : () => Navigator.of(context).pop(), child: const T('Cancel'))),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: SizedBox(
                        height: 46,
                        child: FilledButton.icon(
                          onPressed: (_saving || _loading || selectedCount == 0) ? null : _submit,
                          style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                          icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.family_restroom_rounded, size: 19),
                          label: T(_saving ? 'Saving...' : 'Pay Family (${_total.toStringAsFixed(2)} Birr)', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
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

// ---------------------------------------------------------------------------
// Receipt preview sheet
// ---------------------------------------------------------------------------
class _ReceiptSheet extends StatefulWidget {
  const _ReceiptSheet({required this.branch, required this.invoiceId});
  final String branch;
  final String invoiceId;
  @override
  State<_ReceiptSheet> createState() => _ReceiptSheetState();
}

class _ReceiptSheetState extends State<_ReceiptSheet> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _data = {};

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
    final res = await Api.getBranchJson('/finance/monthly-payments-view/invoice/${widget.invoiceId}/receipt-details', widget.branch);
    if (!mounted) return;
    if (res.status == 200 && res.data != null) {
      setState(() {
        _data = res.data!;
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load receipt');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final d = _data;
    final students = asListOfMaps(d['students']);
    final receiptNo = (d['receiptNumber'] ?? d['paymentReceiptNumber'] ?? d['invoiceNumber'] ?? '-').toString();
    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      margin: const EdgeInsets.only(top: 42),
      decoration: BoxDecoration(color: AppColors.scaffold(dark), borderRadius: const BorderRadius.vertical(top: Radius.circular(22))),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Container(margin: const EdgeInsets.only(top: 9), width: 38, height: 4, decoration: BoxDecoration(color: AppColors.line(dark), borderRadius: BorderRadius.circular(99))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
              child: Row(
                children: [
                  Icon(Icons.receipt_long_rounded, color: AppColors.primary, size: 24),
                  const SizedBox(width: 9),
                  Expanded(child: T('Payment Receipt', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: text))),
                  IconButton(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const LoadingState(message: 'Loading receipt...')
                  : _error != null
                      ? ErrorState(message: _error!, onRetry: _load)
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                          children: [
                            PageCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(child: T('Receipt No.', style: TextStyle(fontSize: 11, color: muted, fontWeight: FontWeight.w700))),
                                      BranchChip(label: 'PAID', color: _green),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  T(receiptNo, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: text, letterSpacing: 0.4)),
                                  const SizedBox(height: 10),
                                  const Divider(height: 1),
                                  const SizedBox(height: 10),
                                  _row('Student', (d['studentName'] ?? '-').toString(), text, muted),
                                  _row('Class', (d['className'] ?? '-').toString(), text, muted),
                                  _row('Month', (d['month'] ?? '-').toString(), text, muted),
                                  _row('Payment date', dateOnly(d['paymentDate']).isEmpty ? '-' : dateOnly(d['paymentDate']), text, muted),
                                  _row('Payment method', (d['paymentMethod'] ?? '-').toString().replaceAll('_', ' '), text, muted),
                                  if ((d['invoiceRefCode'] ?? '').toString().isNotEmpty) _row('Invoice ref', (d['invoiceRefCode'] ?? '').toString(), text, muted),
                                  const Divider(height: 18),
                                  Row(
                                    children: [
                                      Expanded(child: T('Amount Paid', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: text))),
                                      T('${fmtNum(d['totalAmount'] ?? d['paidAmount'])} Birr', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: _green)),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Row(
                                    children: [
                                      Expanded(child: T('Remaining balance', style: TextStyle(fontSize: 11.5, color: muted))),
                                      T('${fmtNum(d['remainingBalance'])} Birr', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: toNum(d['remainingBalance']) > 0 ? _red : _green)),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            if (students.isNotEmpty) ...[
                              T('Payment breakdown', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: text)),
                              const SizedBox(height: 8),
                              ...students.map((st) {
                                final months = asListOfMaps(st['months']);
                                return PageCard(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(child: T('${st['studentName'] ?? 'Student'}${(st['className'] ?? '').toString().isNotEmpty ? ' (${st['className']})' : ''}', style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w900, color: text))),
                                          T('${fmtNum(st['subtotal'])} Birr', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w900, color: AppColors.primary)),
                                        ],
                                      ),
                                      const SizedBox(height: 7),
                                      ...months.map((m) => Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 3),
                                            child: Row(
                                              children: [
                                                Icon(Icons.check_circle_rounded, size: 15, color: _green),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      T('${m['month'] ?? monthName(m['monthNumber'])}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: text)),
                                                      if ((m['invoiceRefCode'] ?? '').toString().isNotEmpty) T('Ref ${m['invoiceRefCode']}', style: TextStyle(fontSize: 10.3, color: muted)),
                                                    ],
                                                  ),
                                                ),
                                                T('${fmtNum(m['amount'])} Birr', style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w800, color: text)),
                                              ],
                                            ),
                                          )),
                                    ],
                                  ),
                                );
                              }),
                            ],
                            const InfoBanner(text: 'This receipt is generated from the recorded school finance payment. Guardian SMS is sent automatically by the system.', icon: Icons.verified_rounded, color: _green),
                            SizedBox(
                              width: double.infinity,
                              height: 46,
                              child: FilledButton.icon(
                                onPressed: () => Navigator.of(context).pop(),
                                style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                                icon: const Icon(Icons.close_rounded, size: 18),
                                label: const T('Close Receipt', style: TextStyle(fontWeight: FontWeight.w800)),
                              ),
                            ),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value, Color text, Color muted) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: T(label, style: TextStyle(fontSize: 11.5, color: muted))),
            const SizedBox(width: 10),
            Flexible(child: T(value, textAlign: TextAlign.right, style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: text))),
          ],
        ),
      );
}


// ===========================================================================
// Free Students (list + add free student)
// ===========================================================================
class FreeStudentsNative extends StatefulWidget {
  const FreeStudentsNative({super.key, required this.branch});
  final String branch;
  @override
  State<FreeStudentsNative> createState() => _FreeStudentsNativeState();
}

class _FreeStudentsNativeState extends State<FreeStudentsNative> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _students = [];
  Map<String, dynamic> _summary = {};
  String _classFilter = 'ALL';
  String _search = '';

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
    final res = await Api.getBranchJson('/finance/monthly-payments-view/free-students', widget.branch);
    if (!mounted) return;
    if (res.status == 200 && res.map != null) {
      setState(() {
        _students = asListOfMaps(res.map!['students']);
        _summary = asMap(res.map!['summary']);
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load free students');
      });
    }
  }

  Future<void> _openAddSheet() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AddFreeStudentSheet(branch: widget.branch),
    );
    if (added == true) {
      if (!mounted) return;
      showSnack(context, 'Student marked as free and invoices synced.');
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final classes = _students.map((s) => (s['className'] ?? '').toString()).where((e) => e.isNotEmpty).toSet().toList()..sort();
    final q = _search.trim().toLowerCase();
    final filtered = _students.where((s) {
      if (_classFilter != 'ALL' && (s['className'] ?? '').toString() != _classFilter) return false;
      if (q.isEmpty) return true;
      return '${s['studentName']} ${s['guardianName']} ${s['guardianPhone']} ${s['className']}'.toLowerCase().contains(q);
    }).toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? const LoadingState(message: 'Loading free students...')
          : _error != null
              ? ListView(children: [
                  NativePageHeader(title: 'Free Students', subtitle: 'Exempt students and registration fee only', icon: Icons.school_rounded),
                  ErrorState(message: _error!, onRetry: _load)
                ])
              : ListView(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
                  children: [
                    NativePageHeader(
                      title: 'Free Students',
                      subtitle: 'Branch: ${widget.branch} · ${_students.length} free students',
                      icon: Icons.school_rounded,
                      trailing: IconButton(
                        onPressed: _openAddSheet,
                        tooltip: tr('Add free student'),
                        style: IconButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: 0.18), foregroundColor: Colors.white),
                        icon: const Icon(Icons.person_add_alt_1_rounded),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(child: StatPill(label: 'Free Students', value: fmtNum(_summary['totalFree'] ?? _students.length), color: AppColors.primary)),
                        const SizedBox(width: 10),
                        Expanded(child: StatPill(label: 'Reg. Fee Paid', value: fmtNum(_summary['totalPaid']), color: _green, sub: 'Birr')),
                        const SizedBox(width: 10),
                        Expanded(child: StatPill(label: 'Reg. Balance', value: fmtNum(_summary['totalBalance']), color: _red, sub: 'Birr')),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      onChanged: (v) => setState(() => _search = v),
                      decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: tr('Search free students...')),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _filterChip('All classes', _classFilter == 'ALL', () => setState(() => _classFilter = 'ALL')),
                          ...classes.map((c) => _filterChip(c, _classFilter == c, () => setState(() => _classFilter = c))),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (filtered.isEmpty)
                      const PageCard(child: EmptyState(title: 'No free students found', icon: Icons.school_rounded))
                    else
                      ...filtered.map((s) {
                        final type = (s['registrationFeeType'] ?? '').toString();
                        final feeLabel = type == 'none' ? 'Pays Nothing' : (type == 'old' ? 'Old Reg. Fee' : 'New Reg. Fee');
                        final paid = toNum(s['paidAmount']);
                        final balance = toNum(s['balance']);
                        return PageCard(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              CircleAvatar(backgroundColor: AppColors.primary.withValues(alpha: 0.14), child: Icon(Icons.person_rounded, color: AppColors.primary, size: 20)),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    T((s['studentName'] ?? '').toString(), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: text)),
                                    const SizedBox(height: 2),
                                    T('${s['className']} · ${s['exemptionType'] ?? 'Free'} · $feeLabel', style: TextStyle(fontSize: 11.5, color: muted)),
                                    const SizedBox(height: 4),
                                    T('Reg. Fee ${fmtNum(s['registrationFee'])} · Paid ${fmtNum(paid)} · Balance ${fmtNum(balance)} Birr', style: TextStyle(fontSize: 11, color: muted)),
                                    if ((s['guardianName'] ?? '').toString().isNotEmpty)
                                      T('Guardian: ${s['guardianName']}${(s['guardianPhone'] ?? '').toString().isNotEmpty ? ' · ${s['guardianPhone']}' : ''}', style: TextStyle(fontSize: 10.8, color: muted)),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              BranchChip(
                                label: type == 'none' && paid == 0 ? 'NO FEE' : (s['paymentStatus'] ?? '').toString(),
                                color: (s['paymentStatus'] ?? '') == 'PAID' ? _green : _red,
                              ),
                            ],
                          ),
                        );
                      }),
                  ],
                ),
    );
  }

  Widget _filterChip(String label, bool selected, VoidCallback onTap) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(right: 7),
      child: ChoiceChip(
        label: T(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: selected ? Colors.white : AppColors.text(dark))),
        selected: selected,
        onSelected: (_) => onTap(),
        selectedColor: AppColors.primary,
        backgroundColor: AppColors.card(dark),
        side: BorderSide(color: selected ? AppColors.primary : AppColors.line(dark)),
        showCheckmark: false,
      ),
    );
  }
}

class _AddFreeStudentSheet extends StatefulWidget {
  const _AddFreeStudentSheet({required this.branch});
  final String branch;
  @override
  State<_AddFreeStudentSheet> createState() => _AddFreeStudentSheetState();
}

class _AddFreeStudentSheetState extends State<_AddFreeStudentSheet> {
  bool _loading = true;
  bool _studentsLoading = false;
  bool _saving = false;
  String? _error;
  List<String> _classes = [];
  String? _className;
  List<Map<String, dynamic>> _students = [];
  Map<String, dynamic>? _student;
  String _exemptionType = 'Learning for Free';
  String _regType = 'new';
  final _reason = TextEditingController();
  static const exemptionTypes = ['Learning for Free', 'Orphan', 'Staff Child', 'Scholarship', 'Other'];

  @override
  void initState() {
    super.initState();
    _loadClasses();
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _loadClasses() async {
    final res = await Api.getBranchJson('/finance/classes', widget.branch);
    if (!mounted) return;
    if (res.status == 200) {
      final d = extractData(res.body);
      final raw = d is List ? d : (d is Map ? (d['data'] as List? ?? []) : []);
      final names = raw.whereType<Map>().map((e) => (e['name'] ?? e['className'] ?? e['value'] ?? '').toString()).where((e) => e.isNotEmpty).toList();
      setState(() {
        _classes = names;
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load classes');
      });
    }
  }

  Future<void> _loadStudents(String className) async {
    setState(() {
      _className = className;
      _student = null;
      _studentsLoading = true;
      _error = null;
    });
    final res = await Api.getBranchJson('/finance/classes/${Uri.encodeComponent(className)}/students', widget.branch);
    if (!mounted) return;
    if (res.status == 200) {
      final d = extractData(res.body);
      final list = d is List ? asListOfMaps(d) : (d is Map ? asListOfMaps(d['data'] ?? d['students']) : <Map<String, dynamic>>[]);
      setState(() {
        _students = list;
        _studentsLoading = false;
      });
    } else {
      setState(() {
        _studentsLoading = false;
        _error = errorText(res, 'Could not load class students');
      });
    }
  }

  Future<void> _submit() async {
    if (_className == null || _student == null) {
      setState(() => _error = 'Select a class and a student');
      return;
    }
    if (_student!['isFree'] == true) {
      setState(() => _error = 'This student is already free.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final schoolId = _student!['schoolId'];
    final classId = _student!['classId'];
    final res = await Api.putJson(
      '/student-list/toggle-free/${Uri.encodeComponent(_className!)}/$schoolId/$classId',
      {
        'is_free': true,
        'exemption_type': _exemptionType,
        'exemption_reason': _reason.text.trim(),
        'registration_fee_type': _regType,
      },
      branch: widget.branch,
    );
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _saving = false;
        _error = errorText(res, 'Could not mark student as free');
      });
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
                T('Add Free Student', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text)),
                const SizedBox(height: 4),
                T('Branch: ${widget.branch} · Student pays no monthly tuition, only the selected registration fee option.', style: TextStyle(fontSize: 11.8, color: muted)),
                const SizedBox(height: 12),
                if (_loading)
                  const LoadingState(message: 'Loading classes...')
                else ...[
                  DropdownButtonFormField<String>(
                    initialValue: _className,
                    decoration: InputDecoration(labelText: tr('Class'), prefixIcon: Icon(Icons.class_rounded)),
                    items: _classes.map((c) => DropdownMenuItem(value: c, child: T(c))).toList(),
                    onChanged: (v) { if (v != null) _loadStudents(v); },
                  ),
                  const SizedBox(height: 10),
                  if (_studentsLoading)
                    const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
                  else
                    DropdownButtonFormField<int>(
                      key: ValueKey('student-${_className ?? ''}-${_students.length}'),
                      initialValue: _student == null ? null : toInt(_student!['schoolId']),
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tr('Student'), prefixIcon: Icon(Icons.person_search_rounded)),
                      items: _students.map((s) => DropdownMenuItem<int>(
                            value: toInt(s['schoolId']),
                            child: T('${s['name']} · ${s['guardianName'] ?? ''}${s['isFree'] == true ? ' (already free)' : ''}', overflow: TextOverflow.ellipsis),
                          )).toList(),
                      onChanged: (v) => setState(() {
                        _student = _students.where((s) => toInt(s['schoolId']) == v).cast<Map<String, dynamic>?>().firstOrNull;
                      }),
                    ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _exemptionType,
                    decoration: InputDecoration(labelText: tr('Exemption type'), prefixIcon: Icon(Icons.volunteer_activism_rounded)),
                    items: exemptionTypes.map((e) => DropdownMenuItem(value: e, child: T(e))).toList(),
                    onChanged: (v) => setState(() => _exemptionType = v ?? exemptionTypes.first),
                  ),
                  const SizedBox(height: 10),
                  T('Registration fee option', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: text)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      _optChip('Pays New Reg. Fee', _regType == 'new', () => setState(() => _regType = 'new')),
                      _optChip('Pays Old Reg. Fee', _regType == 'old', () => setState(() => _regType = 'old')),
                      _optChip('Pays Nothing', _regType == 'none', () => setState(() => _regType = 'none')),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: _reason, decoration: InputDecoration(labelText: tr('Reason (optional)'), prefixIcon: Icon(Icons.notes_rounded))),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: _red.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                    child: T(_error!, style: const TextStyle(color: _red, fontSize: 12)),
                  ),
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
                          onPressed: (_saving || _loading) ? null : _submit,
                          style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                          icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.check_circle_rounded, size: 19),
                          label: T(_saving ? 'Saving...' : 'Mark as Free Student', style: const TextStyle(fontWeight: FontWeight.w800)),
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

  Widget _optChip(String label, bool selected, VoidCallback onTap) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.scaffold(dark),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: selected ? AppColors.primary : AppColors.line(dark)),
        ),
        child: T(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: selected ? Colors.white : AppColors.text(dark))),
      ),
    );
  }
}

// ===========================================================================
// Finance Dashboard
// ===========================================================================
class FinanceDashboardNative extends StatefulWidget {
  const FinanceDashboardNative({super.key, required this.branch});
  final String branch;
  @override
  State<FinanceDashboardNative> createState() => _FinanceDashboardNativeState();
}

class _FinanceDashboardNativeState extends State<FinanceDashboardNative> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _data = {};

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
    if (widget.branch == 'ALL') {
      final res = await Api.getBranchJson('/super-admin/report/finance', 'ALL', params: {'branchCode': 'ALL'});
      if (!mounted) return;
      if (res.status == 200 && res.data != null) {
        final d = res.data!;
        setState(() {
          _data = {
            'grandStudents': d['grandStudents'],
            'grandPayingStudents': d['grandPayingStudents'],
            'grandFreeStudents': d['grandFreeStudents'],
            'grandExpected': d['grandExpected'],
            'grandCollected': d['grandCollected'],
            'grandPending': d['grandPending'],
            'grandAdvance': d['grandAdvance'],
            'grandCollectedToday': d['grandCollectedToday'],
            'grandUnpaidUnlocked': d['grandUnpaidUnlocked'],
            'grandRate': d['grandRate'],
            'academicYear': d['academicYear'],
            'currentEthMonthName': d['currentEthMonthName'],
            'grandMonths': d['grandMonths'],
            'byBranch': d['byBranch'],
            'byClass': d['byClass'],
          };
          _loading = false;
        });
      } else {
        setState(() {
          _loading = false;
          _error = errorText(res, 'Could not load finance dashboard');
        });
      }
      return;
    }
    final res = await Api.getBranchJson('/finance/monthly-payments-view/overview', widget.branch);
    if (!mounted) return;
    if (res.status == 200 && res.map != null) {
      setState(() {
        _data = asMap(res.map!['summary']);
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load finance dashboard');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final all = widget.branch == 'ALL';
    final expected = toNum(_data[all ? 'grandExpected' : 'unlockedTotalAmount']);
    final collected = toNum(_data[all ? 'grandCollected' : 'totalCollected']);
    final pending = toNum(_data[all ? 'grandPending' : 'unlockedTotalPending']);
    final rate = expected > 0 ? collected / expected : 0.0;
    final months = asListOfMaps(_data['grandMonths']);
    return RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? const LoadingState(message: 'Loading finance dashboard...')
          : _error != null
              ? ListView(children: [
                  NativePageHeader(title: 'Finance Dashboard', subtitle: 'Branch: ${all ? 'All Branches' : widget.branch}', icon: Icons.dashboard_rounded),
                  ErrorState(message: _error!, onRetry: _load)
                ])
              : ListView(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
                  children: [
                    NativePageHeader(title: 'Finance Dashboard', subtitle: '${all ? 'All Branches' : widget.branch} · ${_data['academicYear'] ?? 'Finance overview'}', icon: Icons.dashboard_rounded),
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: 1.48,
                      children: [
                        StatPill(label: 'Collected Today', value: fmtNum(_data[all ? 'grandCollectedToday' : 'todayCollected']), color: _green, sub: 'Birr'),
                        StatPill(label: 'Total Collected', value: fmtNum(collected), color: AppColors.primary, sub: 'Birr'),
                        StatPill(label: all ? 'Expected (All)' : 'Expected (Unlocked)', value: fmtNum(expected), sub: 'Birr'),
                        StatPill(label: all ? 'Pending (All)' : 'Pending (Unlocked)', value: fmtNum(pending), color: _red, sub: 'Birr'),
                        StatPill(label: 'Total Students', value: fmtNum(_data[all ? 'grandStudents' : 'totalStudents']), sub: '${fmtNum(_data[all ? 'grandPayingStudents' : 'payingStudents'])} paying'),
                        StatPill(label: 'Free Students', value: fmtNum(_data[all ? 'grandFreeStudents' : 'freeStudents']), color: AppColors.accent, sub: 'Reg. fee ${fmtNum(_data['freeRegPaid'])} Birr'),
                        StatPill(label: 'Advance Prepayments', value: fmtNum(_data[all ? 'grandAdvance' : 'advanceTotalPaid']), color: _blue, sub: 'Locked months'),
                        StatPill(label: 'Collection Rate', value: '${(rate * 100).toStringAsFixed(1)}%', color: rate >= 0.7 ? _green : _orange, sub: '${fmtNum(_data[all ? 'grandUnpaidUnlocked' : 'unpaidUnlockedStudents'])} unpaid students'),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (months.isNotEmpty) ...[
                      T('Monthly Collections', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
                      const SizedBox(height: 8),
                      ...months.map((m) {
                        final e = toNum(m['expected']);
                        final c = toNum(m['collected'] ?? m['paid']);
                        final p = e - c > 0 ? e - c : 0.0;
                        final r = e > 0 ? (c / e).clamp(0.0, 1.0) : 0.0;
                        return PageCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(child: T('${m['monthName'] ?? monthName(m['month'])}', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: text))),
                                  T('${(r * 100).toStringAsFixed(1)}%', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.primary)),
                                ],
                              ),
                              const SizedBox(height: 7),
                              ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: r, minHeight: 7, backgroundColor: AppColors.line(dark), color: AppColors.primary)),
                              const SizedBox(height: 6),
                              T('Expected ${fmtNum(e)} · Collected ${fmtNum(c)} · Pending ${fmtNum(p)} Birr', style: TextStyle(fontSize: 11, color: muted)),
                            ],
                          ),
                        );
                      }),
                      const SizedBox(height: 6),
                    ],
                    if (all) ...[
                      T('By Branch', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
                      const SizedBox(height: 8),
                      ...asListOfMaps(_data['byBranch']).map((b) => PageCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(child: T((b['branchName'] ?? b['branchCode'] ?? 'Branch').toString(), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text))),
                                    BranchChip(label: (b['branchCode'] ?? '').toString()),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(child: miniStat('Students', fmtNum(b['totalStudents']), text, muted)),
                                    Expanded(child: miniStat('Collected', fmtNum(b['collectedUnlocked'] ?? b['totalCollected'] ?? b['collected']), _green, muted)),
                                    Expanded(child: miniStat('Pending', fmtNum(b['pendingUnlocked'] ?? b['unlockedTotalPending'] ?? b['pending']), _red, muted)),
                                  ],
                                ),
                              ],
                            ),
                          )),
                    ] else ...[
                      T('Class Overview', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
                      const SizedBox(height: 8),
                      ...asListOfMaps(_data['classes']).take(12).map((c) {
                        final e = toNum(c['unlockedTotalAmount']);
                        final cPaid = toNum(c['unlockedTotalPaid']);
                        final cPending = toNum(c['unlockedTotalPending']);
                        final r = e > 0 ? (cPaid / e) * 100 : 0.0;
                        return PageCard(
                          child: Row(
                            children: [
                              Expanded(child: T((c['className'] ?? 'Class').toString(), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: text))),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  T('Paid ${fmtNum(cPaid)} · Pending ${fmtNum(cPending)}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: text)),
                                  T('${fmtNum(c['totalStudents'])} students · ${r.toStringAsFixed(1)}% collected', style: TextStyle(fontSize: 10.5, color: muted)),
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

String monthName(dynamic n) {
  final i = toInt(n);
  return (i >= 1 && i <= 13) ? ethiopianMonths[i - 1] : 'Month $i';
}

// ===========================================================================
// Reports (full web report parity)
// ===========================================================================
class ReportsNative extends StatefulWidget {
  const ReportsNative({super.key, required this.branch});
  final String branch;
  @override
  State<ReportsNative> createState() => _ReportsNativeState();
}

class _ReportsNativeState extends State<ReportsNative> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _summary = {};
  List<Map<String, dynamic>> _classes = [];
  List<Map<String, dynamic>> _byBranch = [];
  int _reportMonth = 10;
  late int _ethYear;
  late int _ethMonth;
  late int _ethDay;
  String _mode = 'day';
  final Map<int, String> _selectedClassByMonth = {};

  // ALL branches mode data
  Map<String, dynamic> _allData = {};

  @override
  void initState() {
    super.initState();
    final now = currentEthiopianDate();
    _ethYear = now.year;
    _ethMonth = now.month;
    _ethDay = now.day;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    if (widget.branch == 'ALL') {
      await _loadAllBranches();
      return;
    }
    final days = daysInEthMonth(_ethMonth, _ethYear);
    final day = _ethDay.clamp(1, days);
    final cur = currentEthiopianDate();
    final params = <String, String>{
      'currentMonth': cur.month.toString(),
      if (_mode == 'day') 'ethDate': '$_ethYear-${_ethMonth.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}' else 'ethMonth': '$_ethYear-${_ethMonth.toString().padLeft(2, '0')}',
    };
    final res = await Api.getBranchJson('/finance/monthly-payments-view/overview', widget.branch, params: params);
    if (!mounted) return;
    if (res.status == 200 && res.map != null) {
      final root = res.map!;
      final s = asMap(root['summary']);
      final classes = asListOfMaps(root['classes']);
      var maxMonth = toInt(root['reportMonth'], cur.month).clamp(1, 10);
      final monthly = asListOfMaps(s['monthlyBreakdown']);
      for (final m in monthly) {
        if (toNum(m['paid']) > 0) {
          final n = toInt(m['monthNumber']);
          if (n > maxMonth && n <= 10) maxMonth = n;
        }
      }
      setState(() {
        _summary = s;
        _classes = classes;
        _byBranch = asListOfMaps(root['byBranch']);
        _reportMonth = maxMonth < 1 ? 1 : maxMonth;
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load reports');
      });
    }
  }

  Future<void> _loadAllBranches() async {
    final res = await Api.getBranchJson('/super-admin/report/finance', 'ALL', params: {'branchCode': 'ALL'});
    if (!mounted) return;
    if (res.status == 200 && res.data != null) {
      setState(() {
        _allData = res.data!;
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load all-branch report');
      });
    }
  }

  void _jumpToday() {
    final now = currentEthiopianDate();
    setState(() {
      _ethYear = now.year;
      _ethMonth = now.month;
      _ethDay = now.day;
    });
    _load();
  }

  Future<void> _showUnpaidSheet() async {
    final cur = currentEthiopianDate();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _UnpaidStudentsSheet(branch: widget.branch, currentMonth: cur.month),
    );
  }

  Map<int, int> get _monthAggregateInvoices {
    final out = <int, int>{};
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (widget.branch == 'ALL') {
      return RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const LoadingState(message: 'Loading all-branch report...')
            : _error != null
                ? ListView(children: [
                    NativePageHeader(title: 'Reports', subtitle: 'All Branches · Consolidated collection statement', icon: Icons.bar_chart_rounded),
                    ErrorState(message: _error!, onRetry: _load)
                  ])
                : _buildAllBranches(context),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: _loading && _summary.isEmpty
          ? const LoadingState(message: 'Loading reports...')
          : _error != null
              ? ListView(children: [
                  NativePageHeader(title: 'Reports', subtitle: 'Finance collection reports', icon: Icons.bar_chart_rounded),
                  ErrorState(message: _error!, onRetry: _load)
                ])
              : _buildBranchReport(context, dark),
    );
  }

  Widget _filterBar(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final days = daysInEthMonth(_ethMonth, _ethYear);
    final day = _ethDay.clamp(1, days);
    return PageCard(
      padding: const EdgeInsets.all(11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.calendar_month_rounded, size: 18, color: AppColors.primary),
              const SizedBox(width: 7),
              Expanded(child: T('Collection period', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.text(dark)))),
              TextButton(
                onPressed: _jumpToday,
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size(0, 32), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                child: const T('Today', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: DropdownButtonFormField<String>(
                  initialValue: _mode,
                  isDense: true,
                  decoration: InputDecoration(labelText: tr('Mode'), contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                  items: const [DropdownMenuItem(value: 'day', child: T('Ethiopian Day', style: TextStyle(fontSize: 11.5))), DropdownMenuItem(value: 'month', child: T('Whole Month', style: TextStyle(fontSize: 11.5)))],
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() => _mode = v);
                    _load();
                  },
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 2,
                child: TextFormField(
                  key: ValueKey('year-$_ethYear'),
                  initialValue: _ethYear.toString(),
                  keyboardType: TextInputType.number,
                  style: const TextStyle(fontSize: 12),
                  decoration: InputDecoration(labelText: tr('Year'), contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                  onFieldSubmitted: (v) {
                    final y = int.tryParse(v.trim());
                    if (y != null && y >= 2000 && y <= 2200) {
                      setState(() => _ethYear = y);
                      _load();
                    }
                  },
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 3,
                child: DropdownButtonFormField<int>(
                  initialValue: _ethMonth,
                  isDense: true,
                  decoration: InputDecoration(labelText: tr('Month'), contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                  items: List.generate(13, (i) => DropdownMenuItem(value: i + 1, child: T(ethiopianMonths[i], style: const TextStyle(fontSize: 11.5)))),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _ethMonth = v;
                      final maxD = daysInEthMonth(v, _ethYear);
                      if (_ethDay > maxD) _ethDay = maxD;
                    });
                    _load();
                  },
                ),
              ),
              if (_mode == 'day') ...[
                const SizedBox(width: 6),
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<int>(
                    key: ValueKey('day-$_ethYear-$_ethMonth-$day'),
                    initialValue: day,
                    isDense: true,
                    decoration: InputDecoration(labelText: tr('Day'), contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                    items: List.generate(days, (i) => DropdownMenuItem(value: i + 1, child: T('${i + 1}', style: const TextStyle(fontSize: 11.5)))),
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _ethDay = v);
                      _load();
                    },
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBranchReport(BuildContext context, bool dark) {
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final s = _summary;
    final expected = toNum(s['unlockedTotalAmount']);
    final paid = toNum(s['unlockedTotalPaid']);
    final pending = toNum(s['unlockedTotalPending']);
    final rate = expected > 0 ? (paid / expected) * 100 : 0.0;
    final monthly = asListOfMaps(s['monthlyBreakdown']);
    final paidOn = s['paidOn'] is Map ? asMap(s['paidOn']) : <String, dynamic>{};
    final reportMonths = List.generate(_reportMonth, (i) => i + 1);
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
      children: [
        NativePageHeader(
          title: 'Reports',
          subtitle: 'Branch: ${widget.branch} · Full monthly payment statement and collection overview',
          icon: Icons.bar_chart_rounded,
        ),
        _filterBar(context),
        const SizedBox(height: 10),
        // Period banner
        PageCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.calendar_month_rounded, color: AppColors.primary, size: 22),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T('School year', style: TextStyle(fontSize: 10.5, color: muted, fontWeight: FontWeight.w700)),
                        T('Meskerem – Sene', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text)),
                      ],
                    ),
                  ),
                  TextButton.icon(onPressed: _showUnpaidSheet, icon: const Icon(Icons.warning_amber_rounded, size: 16), label: T('Unpaid (${fmtNum(s['unpaidUnlockedStudents'])})', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                ],
              ),
              const Divider(height: 18),
              T('Billed months', style: TextStyle(fontSize: 10.5, color: muted, fontWeight: FontWeight.w700)),
              const SizedBox(height: 3),
              T(reportMonths.map((m) => ethiopianMonths[m - 1]).join(' • '), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: text)),
              const SizedBox(height: 9),
              Row(
                children: [
                  Expanded(child: T('Collections (${_mode == 'day' ? 'selected day' : 'selected month'}) · ${(paidOn['label'] ?? '${ethiopianMonths[_ethMonth - 1]} ${_ethDay}, $_ethYear')}', style: TextStyle(fontSize: 11, color: muted))),
                  T('${fmtNum(s['todayCollected'])} Birr', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: _orange)),
                ],
              ),
            ],
          ),
        ),
        // Grand total breakdown
        PageCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              T('GRAND TOTAL CASH COLLECTED', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: muted, letterSpacing: 0.5)),
              const SizedBox(height: 9),
              Row(
                children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [T('Unlocked Paid', style: TextStyle(fontSize: 10.5, color: muted)), const SizedBox(height: 2), T(fmtNum(paid), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text)), T('Meskerem + Tikimt', style: TextStyle(fontSize: 9.5, color: muted))])),
                  T('+', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: muted)),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [T('Advance', style: TextStyle(fontSize: 10.5, color: muted)), const SizedBox(height: 2), T(fmtNum(s['advanceTotalPaid']), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text)), T('Months 3–10', style: TextStyle(fontSize: 9.5, color: muted))])),
                  T('+', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: muted)),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [T('Free Reg.', style: TextStyle(fontSize: 10.5, color: muted)), const SizedBox(height: 2), T(fmtNum(s['freeRegPaid']), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text)), T('${fmtNum(s['freeStudents'])} exempt', style: TextStyle(fontSize: 9.5, color: muted))])),
                ],
              ),
              const Divider(height: 18),
              Row(
                children: [
                  Expanded(child: T('Grand Total Cash', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: text))),
                  T('${fmtNum(s['totalCollected'])} Birr', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: _green)),
                ],
              ),
            ],
          ),
        ),
        // Stats grid
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.48,
          children: [
            StatPill(label: 'Total Students', value: fmtNum(s['totalStudents']), sub: '${fmtNum(s['payingStudents'])} paying · ${fmtNum(s['freeStudents'])} free'),
            StatPill(label: 'Collected Today', value: fmtNum(s['todayCollected']), color: _green, sub: paidOn['label']?.toString() ?? 'Birr'),
            StatPill(label: 'Free Students', value: fmtNum(s['freeStudents']), color: AppColors.accent, sub: 'Reg. collected ${fmtNum(s['freeRegPaid'])} Birr'),
            StatPill(label: 'Expected (Unlocked)', value: fmtNum(s['unlockedTotalAmount']), color: AppColors.primary, sub: 'Due months'),
            StatPill(label: 'Paid (Unlocked)', value: fmtNum(s['unlockedTotalPaid']), color: _green, sub: 'Collected unlocked'),
            StatPill(label: 'Pending (Unlocked)', value: fmtNum(s['unlockedTotalPending']), color: _red, sub: 'Currently overdue'),
            StatPill(label: 'Advance Prepayments', value: fmtNum(s['advanceTotalPaid']), color: _blue, sub: '${fmtNum(s['advancePaymentsCount'])} payments'),
            StatPill(label: 'Total Paid (All Months)', value: fmtNum(s['totalCollected']), color: _green, sub: 'Grand total cash'),
            StatPill(label: 'Total Pending (All)', value: fmtNum(s['totalPendingAll']), color: _red, sub: 'Full school year'),
            StatPill(label: 'Collection Rate', value: '${rate.toStringAsFixed(1)}%', color: rate >= 70 ? _green : (rate >= 40 ? _orange : _red), sub: '${fmtNum(s['unpaidUnlockedStudents'])} unpaid students'),
            StatPill(label: 'Total Paid Invoices', value: fmtNum(s['totalPaid']), color: _green, sub: '${fmtNum(s['totalPartial'])} partial'),
            StatPill(label: 'Unpaid Invoices', value: fmtNum(s['totalUnpaid']), color: _red, sub: '${fmtNum(s['totalInvoices'])} total invoices'),
          ],
        ),
        const SizedBox(height: 14),
        // paidOn details
        if (paidOn.isNotEmpty) ...[
          Row(
            children: [
              Expanded(
                child: T(
                  paidOn['mode'] == 'month' ? 'Payments collected in ${paidOn['label'] ?? paidOn['date'] ?? ''}' : 'Payments collected on ${paidOn['label'] ?? paidOn['date'] ?? ''}',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: text),
                ),
              ),
              BranchChip(label: '${fmtNum(paidOn['total'])} Birr · ${fmtNum(paidOn['count'])} payments', color: _green),
            ],
          ),
          const SizedBox(height: 8),
          if (asListOfMaps(paidOn['students']).isEmpty)
            PageCard(child: T('No payments were collected on this date.', style: TextStyle(fontSize: 12, color: muted)))
          else
            PageCard(
              padding: const EdgeInsets.all(10),
              child: Column(
                children: asListOfMaps(paidOn['students']).map((st) {
                  final parts = <String>[
                    if ((st['class'] ?? '').toString().isNotEmpty) (st['class'] ?? '').toString(),
                    if ((st['time'] ?? '').toString().isNotEmpty) (st['time'] ?? '').toString(),
                    if ((st['receiptNumber'] ?? '').toString().isNotEmpty) 'Rcpt ${st['receiptNumber']}',
                    if (paidOn['mode'] == 'month' && (st['gregorianDate'] ?? '').toString().isNotEmpty) (st['gregorianDate'] ?? '').toString(),
                  ];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.check_circle_rounded, size: 17, color: _green),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              T((st['name'] ?? 'Student').toString(), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: text)),
                              if (parts.isNotEmpty) T(parts.join(' · '), style: TextStyle(fontSize: 10.5, color: muted)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        T('${fmtNum(st['amount'])} Birr', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: _green)),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          const SizedBox(height: 14),
        ],
        // Monthly breakdown
        T('Monthly Payment Breakdown', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
        const SizedBox(height: 4),
        T('Tap a class chip to see which students paid and who did not pay for that month.', style: TextStyle(fontSize: 11, color: muted)),
        const SizedBox(height: 8),
        ...reportMonths.map((mn) => _monthSection(mn, monthly, dark)),
        // Subtotal / free reg / grand total summary
        _totalSummaryCards(s, monthly, reportMonths, dark),
        // Branch breakdown
        if (_byBranch.isNotEmpty) ...[
          const SizedBox(height: 8),
          T('Branch-by-Branch Performance', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
          const SizedBox(height: 8),
          ..._byBranch.map(_branchCard),
        ],
        const SizedBox(height: 8),
        // Class breakdown
        T('Class Breakdown', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
        const SizedBox(height: 8),
        if (_classes.isEmpty)
          const PageCard(child: EmptyState(title: 'No class data', icon: Icons.class_rounded))
        else
          ..._classes.map(_classBreakdownCard),
        const SizedBox(height: 8),
        // Monthly matrix
        T('Monthly Collection Matrix', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
        const SizedBox(height: 4),
        T('Paid / still pending, per class and month.', style: TextStyle(fontSize: 11, color: muted)),
        const SizedBox(height: 8),
        ..._classes.map((c) => _matrixCard(c, reportMonths, dark)),
      ],
    );
  }

  Widget _monthSection(int monthNum, List<Map<String, dynamic>> monthly, bool dark) {
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final monthRow = monthly.where((m) => toInt(m['monthNumber']) == monthNum).cast<Map<String, dynamic>?>().firstOrNull ?? <String, dynamic>{};
    final expected = toNum(monthRow['expected']);
    final paid = toNum(monthRow['paid']);
    final pending = toNum(monthRow['pending']);
    final invoices = toInt(monthRow['invoices']);
    final paidInvoices = toInt(monthRow['paidInvoices']);
    final rate = expected > 0 ? (paid / expected) * 100 : 0.0;
    final currentMonth = currentEthiopianDate().month;
    final groups = <Map<String, dynamic>>[];
    for (final c in _classes) {
      final rows = asListOfMaps(c['monthlyBreakdown']);
      final row = rows.where((x) => toInt(x['monthNumber']) == monthNum).cast<Map<String, dynamic>?>().firstOrNull;
      if (row == null) continue;
      final paidStudents = asListOfMaps(row['paidStudents']);
      final unpaidStudents = asListOfMaps(row['unpaidStudents']);
      if (paidStudents.isEmpty && unpaidStudents.isEmpty && toNum(row['expected']) == 0 && toNum(row['paid']) == 0) continue;
      groups.add({
        'className': (c['className'] ?? 'Class').toString(),
        'paidStudents': paidStudents,
        'unpaidStudents': unpaidStudents,
        'pending': toNum(row['pending']),
        'paid': toNum(row['paid']),
        'expected': toNum(row['expected']),
      });
    }
    final totalUnpaid = groups.fold<int>(0, (sum, g) => sum + asListOfMaps(g['unpaidStudents']).length);
    final selected = _selectedClassByMonth[monthNum];
    final active = groups.where((g) => g['className'] == selected).cast<Map<String, dynamic>?>().firstOrNull;
    final rateColor = rate >= 70 ? _green : (rate >= 40 ? _orange : _red);
    return PageCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: T('$monthNum. ${ethiopianMonths[monthNum - 1]}', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: text))),
              if (monthNum == currentMonth) ...[BranchChip(label: 'CURRENT', color: AppColors.primary), const SizedBox(width: 6)],
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: rateColor.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                child: T('${rate.toStringAsFixed(1)}%', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: rateColor)),
              ),
            ],
          ),
          const SizedBox(height: 3),
          T('$paidInvoices / $invoices invoices paid', style: TextStyle(fontSize: 10.8, color: muted)),
          const SizedBox(height: 8),
          ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: (rate / 100).clamp(0.0, 1.0), minHeight: 7, backgroundColor: AppColors.line(dark), color: rateColor)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: miniStat('Expected', fmtNum(expected), text, muted)),
              Expanded(child: miniStat('Paid', fmtNum(paid), _green, muted)),
              Expanded(child: miniStat('Pending', fmtNum(pending), _red, muted)),
            ],
          ),
          const SizedBox(height: 10),
          if (groups.isEmpty)
            T('No student details for this month', style: TextStyle(fontSize: 11.5, color: muted))
          else ...[
            Row(
              children: [
                Expanded(child: T('${ethiopianMonths[monthNum - 1]} — total unpaid students: $totalUnpaid', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: text))),
                if (selected != null)
                  TextButton(
                    onPressed: () => setState(() => _selectedClassByMonth.remove(monthNum)),
                    style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6), minimumSize: const Size(0, 28), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                    child: const T('All classes', style: TextStyle(fontSize: 11)),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: groups.map((g) {
                final cn = g['className'] as String;
                final u = asListOfMaps(g['unpaidStudents']).length;
                final isSelected = selected == cn;
                return InkWell(
                  onTap: () => setState(() {
                    if (isSelected) {
                      _selectedClassByMonth.remove(monthNum);
                    } else {
                      _selectedClassByMonth[monthNum] = cn;
                    }
                  }),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                    decoration: BoxDecoration(
                      color: isSelected ? AppColors.primary : (u == 0 ? _green.withValues(alpha: 0.10) : AppColors.scaffold(dark)),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: isSelected ? AppColors.primary : AppColors.line(dark)),
                    ),
                    child: T('$cn: $u', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w800, color: isSelected ? Colors.white : AppColors.text(dark))),
                  ),
                );
              }).toList(),
            ),
            if (active == null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: T('Tap a class above to view its unpaid and paid students for this month.', style: TextStyle(fontSize: 11, color: muted)),
              )
            else ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(color: AppColors.scaffold(dark), borderRadius: BorderRadius.circular(13), border: Border.all(color: AppColors.line(dark))),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        BranchChip(label: active['className'] as String),
                        const SizedBox(width: 8),
                        Expanded(
                          child: T(
                            'Not paid: ${asListOfMaps(active['unpaidStudents']).length} · Paid: ${asListOfMaps(active['paidStudents']).length}${toNum(active['pending']) > 0 ? ' · Pending ${fmtNum(active['pending'])}' : ''}',
                            style: TextStyle(fontSize: 10.8, color: muted, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 9),
                    _studentListBlock('Students who paid', asListOfMaps(active['paidStudents']), true, 'amount', 'No payments recorded', dark),
                    const SizedBox(height: 9),
                    _studentListBlock('Students who did not pay', asListOfMaps(active['unpaidStudents']), false, 'pending', 'All students paid this month', dark),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _studentListBlock(String title, List<Map<String, dynamic>> students, bool paid, String amountKey, String emptyText, bool dark) {
    final color = paid ? _green : _red;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(paid ? Icons.check_circle_rounded : Icons.cancel_rounded, size: 15, color: color),
            const SizedBox(width: 5),
            T(title, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: color)),
            const SizedBox(width: 5),
            BranchChip(label: '${students.length}', color: color),
          ],
        ),
        const SizedBox(height: 6),
        if (students.isEmpty)
          T(emptyText, style: TextStyle(fontSize: 11, color: muted))
        else
          ...students.map((st) {
            final gphone = (st['guardianPhone'] ?? st['guardian_phone'] ?? '').toString().trim();
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T((st['name'] ?? 'Student').toString(), style: TextStyle(fontSize: 11.8, color: text, fontWeight: FontWeight.w600)),
                        if (!paid && gphone.isNotEmpty)
                          T('${st['guardianName'] ?? st['guardian_name'] ?? 'Guardian'}: $gphone', style: TextStyle(fontSize: 9.8, color: muted)),
                      ],
                    ),
                  ),
                  if (!paid && gphone.isNotEmpty)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 30),
                      onPressed: () => _callGuardianPhone(gphone),
                      tooltip: tr('Call guardian'),
                      icon: const Icon(Icons.call_rounded, size: 17, color: Color(0xFF107C41)),
                    ),
                  T('${fmtNum(st[amountKey])} Birr', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: color)),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _totalSummaryCards(Map<String, dynamic> s, List<Map<String, dynamic>> monthly, List<int> months, bool dark) {
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    double sumExpected = 0, sumPaid = 0, sumPending = 0;
    for (final m in months) {
      final row = monthly.where((x) => toInt(x['monthNumber']) == m).cast<Map<String, dynamic>?>().firstOrNull;
      if (row == null) continue;
      sumExpected += toNum(row['expected']);
      sumPaid += toNum(row['paid']);
      sumPending += toNum(row['pending']);
    }
    final freeRegTotal = toNum(s['freeRegTotal']);
    final freeRegPaid = toNum(s['freeRegPaid']);
    final freeRegPending = toNum(s['freeRegPending']);
    final grandExpected = sumExpected + freeRegTotal;
    final grandPaid = sumPaid + freeRegPaid;
    final grandPending = sumPending + freeRegPending;
    final grandRate = grandExpected > 0 ? (grandPaid / grandExpected) * 100 : 0.0;
    return PageCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          T('Totals Summary', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: text)),
          const SizedBox(height: 8),
          _totalRow('Subtotal — Tuition (Paying Students)', fmtNum(sumExpected), fmtNum(sumPaid), fmtNum(sumPending), dark, muted, text, _green, _red),
          if (freeRegPaid > 0 || freeRegTotal > 0) ...[
            const Divider(height: 16),
            _totalRow('Free Students Registration Fee (${fmtNum(s['freeStudents'])} exempt)', fmtNum(freeRegTotal), '+${fmtNum(freeRegPaid)}', fmtNum(freeRegPending), dark, muted, text, _green, _orange),
          ],
          const Divider(height: 16),
          _totalRow('GRAND TOTAL CASH COLLECTED', fmtNum(grandExpected), fmtNum(grandPaid), fmtNum(grandPending), dark, muted, text, _green, _red, bold: true, rate: grandRate),
        ],
      ),
    );
  }

  Widget _totalRow(String label, String expected, String paid, String pending, bool dark, Color muted, Color text, Color paidColor, Color pendingColor, {bool bold = false, double? rate}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: T(label, style: TextStyle(fontSize: 11.5, fontWeight: bold ? FontWeight.w900 : FontWeight.w700, color: text))),
              if (rate != null) BranchChip(label: '${rate.toStringAsFixed(1)}%', color: rate >= 70 ? _green : _orange),
            ],
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Expanded(child: T('Expected: $expected', style: TextStyle(fontSize: 10.8, color: muted))),
              Expanded(child: T('Paid: $paid', textAlign: TextAlign.center, style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w800, color: paidColor))),
              Expanded(child: T('Pending: $pending', textAlign: TextAlign.end, style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: pendingColor))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _branchCard(Map<String, dynamic> b) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final expected = toNum(b['unlockedTotalAmount']);
    final paid = toNum(b['unlockedTotalPaid']);
    final pending = toNum(b['unlockedTotalPending']);
    final rate = expected > 0 ? (paid / expected) * 100 : 0.0;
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
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: miniStat('Collected', fmtNum(b['totalCollected']), _green, muted)),
              Expanded(child: miniStat('Expected', fmtNum(expected), AppColors.primary, muted)),
              Expanded(child: miniStat('Advance', fmtNum(b['advanceTotalPaid']), _blue, muted)),
              Expanded(child: miniStat('Free Reg', fmtNum(b['freeRegPaid']), AppColors.accent, muted)),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(child: miniStat('Pending', fmtNum(pending), _red, muted)),
              Expanded(child: miniStat('Students', fmtNum(b['totalStudents']), text, muted)),
              Expanded(child: miniStat('Paying', fmtNum(b['payingStudents']), text, muted)),
              Expanded(child: miniStat('Rate', '${rate.toStringAsFixed(1)}%', rate >= 70 ? _green : _orange, muted)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _classBreakdownCard(Map<String, dynamic> c) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final expected = toNum(c['unlockedTotalAmount']);
    final paid = toNum(c['unlockedTotalPaid']);
    final pending = toNum(c['unlockedTotalPending']);
    final rate = expected > 0 ? (paid / expected) * 100 : 0.0;
    return PageCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: T((c['className'] ?? 'Class').toString(), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text))),
              T('${fmtNum(c['totalStudents'])} students · ${fmtNum(c['freeStudents'])} free', style: TextStyle(fontSize: 11, color: muted)),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Expanded(child: miniStat('Monthly Fee', fmtNum(c['monthlyFee']), text, muted)),
              Expanded(child: miniStat('Paying', fmtNum(c['payingStudents']), text, muted)),
              Expanded(child: miniStat('Free Reg Paid', fmtNum(c['freeRegPaid']), _green, muted)),
              Expanded(child: miniStat('Rate', '${rate.toStringAsFixed(1)}%', rate >= 70 ? _green : _orange, muted)),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(child: miniStat('Expected', fmtNum(expected), AppColors.primary, muted)),
              Expanded(child: miniStat('Paid', fmtNum(paid), _green, muted)),
              Expanded(child: miniStat('Pending', fmtNum(pending), _red, muted)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _matrixCard(Map<String, dynamic> c, List<int> months, bool dark) {
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final rows = asListOfMaps(c['monthlyBreakdown']);
    return PageCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          T((c['className'] ?? 'Class').toString(), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: text)),
          const SizedBox(height: 7),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: months.map((mn) {
              final row = rows.where((r) => toInt(r['monthNumber']) == mn).cast<Map<String, dynamic>?>().firstOrNull;
              final paid = toNum(row?['paid']);
              final pending = toNum(row?['pending']);
              final done = pending <= 0 && paid > 0;
              final color = done ? _green : (pending > 0 ? _red : muted);
              return Container(
                width: 76,
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: color.withValues(alpha: 0.25)),
                ),
                child: Column(
                  children: [
                    T(ethiopianMonths[mn - 1].substring(0, 3), style: TextStyle(fontSize: 9, color: muted, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    FittedBox(fit: BoxFit.scaleDown, child: T(paid > 0 || pending > 0 ? fmtNum(paid) : '—', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: done ? _green : text))),
                    if (pending > 0) FittedBox(fit: BoxFit.scaleDown, child: T('-${fmtNum(pending)}', style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: _red))),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildAllBranches(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final d = _allData;
    final expected = toNum(d['grandExpected']);
    final collected = toNum(d['grandCollected']);
    final rate = expected > 0 ? (collected / expected) * 100 : 0.0;
    final months = asListOfMaps(d['grandMonths']);
    final branches = asListOfMaps(d['byBranch']);
    final classes = asListOfMaps(d['byClass']);
    final unpaid = asListOfMaps(d['unpaidStudents']);
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
      children: [
        NativePageHeader(title: 'Reports', subtitle: 'All Branches · ${d['academicYear'] ?? 'Consolidated report'}', icon: Icons.bar_chart_rounded),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.5,
          children: [
            StatPill(label: 'Collected Today', value: fmtNum(d['grandCollectedToday']), color: _green, sub: 'Birr'),
            StatPill(label: 'Total Collected', value: fmtNum(collected), color: AppColors.primary, sub: 'Birr'),
            StatPill(label: 'Expected', value: fmtNum(expected), sub: 'Birr'),
            StatPill(label: 'Pending (All Months)', value: fmtNum(d['grandPendingAll']), color: _red, sub: 'Birr'),
            StatPill(label: 'Total Students', value: fmtNum(d['grandStudents']), sub: '${fmtNum(d['grandPayingStudents'])} paying'),
            StatPill(label: 'Free Students', value: fmtNum(d['grandFreeStudents']), color: AppColors.accent),
            StatPill(label: 'Unpaid Students', value: fmtNum(d['grandUnpaidUnlocked']), color: _red),
            StatPill(label: 'Collection Rate', value: '${rate.toStringAsFixed(1)}%', color: rate >= 70 ? _green : _orange),
          ],
        ),
        const SizedBox(height: 14),
        if (months.isNotEmpty) ...[
          T('Monthly Collections', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
          const SizedBox(height: 8),
          ...months.map((m) {
            final e = toNum(m['expected']);
            final c = toNum(m['collected']);
            final p = e - c > 0 ? e - c : 0.0;
            final r = e > 0 ? (c / e).clamp(0.0, 1.0) : 0.0;
            return PageCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: T('${m['month']}. ${m['monthName']}', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: text))),
                      T('${(r * 100).toStringAsFixed(1)}% · ${fmtNum(m['paidCount'])} paid', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.primary)),
                    ],
                  ),
                  const SizedBox(height: 7),
                  ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: r, minHeight: 7, backgroundColor: AppColors.line(dark), color: AppColors.primary)),
                  const SizedBox(height: 6),
                  T('Expected ${fmtNum(e)} · Collected ${fmtNum(c)} · Pending ${fmtNum(p)} Birr', style: TextStyle(fontSize: 11, color: muted)),
                ],
              ),
            );
          }),
          const SizedBox(height: 6),
        ],
        if (branches.isNotEmpty) ...[
          T('Branch-by-Branch Performance', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
          const SizedBox(height: 8),
          ...branches.map((b) => _branchCard({
                'branchName': b['branchName'],
                'branchCode': b['branchCode'],
                'totalStudents': b['totalStudents'],
                'payingStudents': b['payingStudents'],
                'freeStudents': b['freeStudents'],
                'unlockedTotalAmount': b['unlockedTotalAmount'] ?? b['expected'],
                'unlockedTotalPaid': b['unlockedTotalPaid'] ?? b['collectedUnlocked'],
                'unlockedTotalPending': b['unlockedTotalPending'] ?? b['pendingUnlocked'] ?? b['pending'],
                'advanceTotalPaid': b['advanceTotalPaid'] ?? b['advanceCollected'],
                'freeRegPaid': b['freeRegPaid'] ?? 0,
                'totalCollected': b['totalCollected'] ?? b['collected'],
              })),
          const SizedBox(height: 6),
        ],
        if (classes.isNotEmpty) ...[
          T('Class Breakdown', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
          const SizedBox(height: 8),
          ...classes.map((c) => PageCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: T((c['className'] ?? 'Class').toString(), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: text))),
                        BranchChip(label: '${fmtNum(c['students'] ?? c['totalStudents'])} students'),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        Expanded(child: miniStat('Expected', fmtNum(c['expected']), AppColors.primary, muted)),
                        Expanded(child: miniStat('Collected', fmtNum(c['collected']), _green, muted)),
                        Expanded(child: miniStat('Pending', fmtNum(c['pending']), _red, muted)),
                        Expanded(child: miniStat('Free', fmtNum(c['freeStudents']), AppColors.accent, muted)),
                      ],
                    ),
                  ],
                ),
              )),
          const SizedBox(height: 6),
        ],
        if (unpaid.isNotEmpty) ...[
          T('Unpaid Students (${unpaid.length})', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
          const SizedBox(height: 8),
          ...unpaid.take(120).map((u) => PageCard(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          T((u['studentName'] ?? 'Student').toString(), style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800, color: text)),
                          T('${u['branchCode'] ?? ''} · ${u['class'] ?? ''} · ${(u['unpaidMonths'] is List ? (u['unpaidMonths'] as List).join(', ') : '')}', style: TextStyle(fontSize: 10.5, color: muted)),
                        ],
                      ),
                    ),
                    T('${fmtNum(u['totalDue'])} Birr', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: _red)),
                  ],
                ),
              )),
          if (unpaid.length > 120) Padding(padding: const EdgeInsets.only(top: 4), child: T('Showing 120 of ${unpaid.length} unpaid students', style: TextStyle(fontSize: 11, color: muted))),
        ],
      ],
    );
  }
}

class _UnpaidStudentsSheet extends StatefulWidget {
  const _UnpaidStudentsSheet({required this.branch, required this.currentMonth});
  final String branch;
  final int currentMonth;
  @override
  State<_UnpaidStudentsSheet> createState() => _UnpaidStudentsSheetState();
}

class _UnpaidStudentsSheetState extends State<_UnpaidStudentsSheet> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _students = [];
  Map<String, dynamic> _meta = {};
  String _search = '';
  String _classFilter = 'ALL';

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
    final res = await Api.getBranchJson('/finance/monthly-payments-view/unpaid-students', widget.branch, params: {'currentMonth': widget.currentMonth.toString()});
    if (!mounted) return;
    if (res.status == 200 && res.map != null) {
      final m = res.map!;
      setState(() {
        _students = asListOfMaps(m['students']);
        _meta = m;
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load unpaid students');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final classes = _students.map((s) => (s['class'] ?? '').toString()).where((e) => e.isNotEmpty).toSet().toList()..sort();
    final q = _search.trim().toLowerCase();
    final filtered = _students.where((s) {
      if (_classFilter != 'ALL' && (s['class'] ?? '').toString() != _classFilter) return false;
      if (q.isEmpty) return true;
      return '${s['student_name']} ${s['class']} ${s['unpaid_months']} ${s['guardian_name'] ?? ''} ${s['guardian_phone'] ?? ''}'.toLowerCase().contains(q);
    }).toList();
    return Container(
      height: MediaQuery.of(context).size.height * 0.86,
      margin: const EdgeInsets.only(top: 40),
      decoration: BoxDecoration(color: AppColors.scaffold(dark), borderRadius: const BorderRadius.vertical(top: Radius.circular(22))),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 9),
              width: 38,
              height: 4,
              decoration: BoxDecoration(color: AppColors.line(dark), borderRadius: BorderRadius.circular(99)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T('Unpaid Students', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text)),
                        T('${fmtNum(_meta['totalUnpaidStudents'] ?? _students.length)} students · Net pending ${fmtNum(_meta['netTotalPending'])} Birr', style: TextStyle(fontSize: 11.5, color: muted)),
                      ],
                    ),
                  ),
                  IconButton(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: TextField(
                onChanged: (v) => setState(() => _search = v),
                decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: tr('Search unpaid students...'), isDense: true),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(label: const T('All', style: TextStyle(fontSize: 11)), selected: _classFilter == 'ALL', onSelected: (_) => setState(() => _classFilter = 'ALL'), showCheckmark: false),
                  ),
                  ...classes.map((c) => Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(label: T(c, style: const TextStyle(fontSize: 11)), selected: _classFilter == c, onSelected: (_) => setState(() => _classFilter = c), showCheckmark: false),
                      )),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: _loading
                  ? const LoadingState(message: 'Loading unpaid students...')
                  : _error != null
                      ? ErrorState(message: _error!, onRetry: _load)
                      : filtered.isEmpty
                          ? const EmptyState(title: 'No unpaid students', icon: Icons.check_circle_rounded)
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(14, 6, 14, 18),
                              itemCount: filtered.length,
                              itemBuilder: (_, i) {
                                final s = filtered[i];
                                return PageCard(
                                  padding: const EdgeInsets.all(12),
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      CircleAvatar(radius: 17, backgroundColor: _red.withValues(alpha: 0.12), child: const Icon(Icons.person_rounded, size: 17, color: _red)),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            T((s['student_name'] ?? 'Student').toString(), style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800, color: text)),
                                            const SizedBox(height: 2),
                                            T('${s['class'] ?? ''} · ${fmtNum(s['unpaid_months_count'])} month(s): ${s['unpaid_months'] ?? ''}', style: TextStyle(fontSize: 10.8, color: muted)),
                                            if ((s['guardian_phone'] ?? '').toString().trim().isNotEmpty) ...[
                                              const SizedBox(height: 3),
                                              Row(
                                                children: [
                                                  const Icon(Icons.phone_rounded, size: 14, color: Color(0xFF107C41)),
                                                  const SizedBox(width: 4),
                                                  Expanded(child: T('${s['guardian_name'] ?? 'Guardian'} · ${s['guardian_phone']}', style: TextStyle(fontSize: 10.5, color: muted, fontWeight: FontWeight.w600))),
                                                  TextButton.icon(
                                                    onPressed: () => _callGuardianPhone(s['guardian_phone'].toString()),
                                                    style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), minimumSize: const Size(0, 28)),
                                                    icon: const Icon(Icons.call_rounded, size: 14),
                                                    label: const T('Call', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w800)),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      T('${fmtNum(s['total_pending'])} Birr', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: _red)),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

// ===========================================================================
// Chart of Accounts
// ===========================================================================
class AccountsTreeNative extends StatefulWidget {
  const AccountsTreeNative({super.key, required this.branch});
  final String branch;
  @override
  State<AccountsTreeNative> createState() => _AccountsTreeNativeState();
}

class _AccountsTreeNativeState extends State<AccountsTreeNative> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _flat = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _walk(dynamic node, int depth) {
    if (node is List) {
      for (final n in node) {
        _walk(n, depth);
      }
      return;
    }
    if (node is Map) {
      final m = Map<String, dynamic>.from(node);
      m['__depth'] = depth;
      _flat.add(m);
      final children = m['children'];
      if (children is List && children.isNotEmpty) _walk(children, depth + 1);
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await Api.getBranchJson('/finance/accounts/tree', widget.branch);
    if (!mounted) return;
    if (res.status == 200) {
      final d = extractData(res.body);
      _flat = [];
      if (d is List) {
        _walk(d, 0);
      } else if (d is Map) {
        _walk(d['tree'] ?? d['accounts'] ?? d, 0);
      }
      setState(() => _loading = false);
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load chart of accounts');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final types = <String, int>{};
    for (final a in _flat) {
      final t = (a['type'] ?? a['accountType'] ?? 'OTHER').toString();
      types[t] = (types[t] ?? 0) + 1;
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? const LoadingState(message: 'Loading chart of accounts...')
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
              children: [
                NativePageHeader(title: 'Chart of Accounts', subtitle: 'Branch: ${widget.branch} · ${_flat.length} accounts', icon: Icons.account_tree_rounded),
                if (types.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: types.entries.map((e) => BranchChip(label: '${prettyKey(e.key)}: ${e.value}', color: _accountTypeColor(e.key))).toList(),
                    ),
                  ),
                if (_error != null)
                  PageCard(child: ErrorState(message: _error!, onRetry: _load))
                else if (_flat.isEmpty)
                  const PageCard(child: EmptyState(title: 'No accounts found', icon: Icons.account_tree_rounded))
                else
                  ..._flat.map((a) {
                    final depth = toInt(a['__depth']);
                    final name = (a['name'] ?? a['accountName'] ?? a['account_name'] ?? 'Account').toString();
                    final code = (a['code'] ?? '').toString();
                    final type = (a['type'] ?? a['accountType'] ?? '').toString();
                    final balance = a['balance'] ?? a['currentBalance'] ?? a['amount'];
                    final color = _accountTypeColor(type);
                    return Container(
                      margin: EdgeInsets.only(left: depth * 14.0, bottom: 7),
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                      decoration: BoxDecoration(color: AppColors.card(dark), borderRadius: BorderRadius.circular(13), border: Border.all(color: AppColors.line(dark))),
                      child: Row(
                        children: [
                          Icon(depth == 0 ? Icons.folder_rounded : Icons.account_balance_wallet_outlined, size: 18, color: color),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                T(code.isNotEmpty ? '$code · $name' : name, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: text)),
                                if (type.isNotEmpty) T(type, style: TextStyle(fontSize: 10.5, color: muted, fontWeight: FontWeight.w700)),
                              ],
                            ),
                          ),
                          if (balance != null) T(fmtNum(balance), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: color)),
                        ],
                      ),
                    );
                  }),
              ],
            ),
    );
  }

  Color _accountTypeColor(String type) {
    switch (type.toUpperCase()) {
      case 'ASSET':
        return _blue;
      case 'LIABILITY':
        return _orange;
      case 'EQUITY':
        return AppColors.primary;
      case 'INCOME':
      case 'REVENUE':
        return _green;
      case 'EXPENSE':
        return _red;
      default:
        return AppColors.primary;
    }
  }
}

// ===========================================================================
// Payments list (real finance payments)
// ===========================================================================
class PaymentsNative extends StatefulWidget {
  const PaymentsNative({super.key, required this.branch});
  final String branch;
  @override
  State<PaymentsNative> createState() => _PaymentsNativeState();
}

class _PaymentsNativeState extends State<PaymentsNative> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _payments = [];
  String _search = '';
  String _methodFilter = 'ALL';
  String _viewMode = 'list'; // list | report
  String _reportClass = 'ALL';
  String _reportMonth = 'ALL';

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
    final res = await Api.getBranchJson('/finance/payments', widget.branch, params: {'limit': '500'});
    if (!mounted) return;
    if (res.status == 200) {
      final d = extractData(res.body);
      final list = d is List ? asListOfMaps(d) : (d is Map ? asListOfMaps(d['payments'] ?? d['data'] ?? d['rows']) : <Map<String, dynamic>>[]);
      list.sort((a, b) => (b['paymentDate'] ?? b['createdAt'] ?? '').toString().compareTo((a['paymentDate'] ?? a['createdAt'] ?? '').toString()));
      setState(() {
        _payments = list;
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = errorText(res, 'Could not load payments');
      });
    }
  }

  List<Map<String, dynamic>> _allocationRows() {
    final rows = <Map<String, dynamic>>[];
    for (final p in _payments) {
      final date = dateOnly(p['paymentDate'] ?? p['createdAt']);
      final method = (p['paymentMethod'] ?? '-').toString().replaceAll('_', ' ');
      final receipt = (p['receiptNumber'] ?? p['receipt'] ?? '-').toString();
      final allocs = asListOfMaps(p['allocations']);
      if (allocs.isEmpty) {
        rows.add({
          'className': (p['className'] ?? 'Unassigned').toString(),
          'amount': toNum(p['amount']),
          'date': date,
          'method': method,
          'receipt': receipt,
          'studentName': (p['studentName'] ?? '-').toString(),
          'month': '-',
          'invoiceId': '',
          'invoiceNumber': '-',
        });
        continue;
      }
      for (final a in allocs) {
        final inv = asMap(a['invoice']);
        final meta = asMap(inv['metadata']);
        final cls = (inv['className'] ?? p['className'] ?? '').toString().trim();
        rows.add({
          'className': cls.isEmpty ? 'Unassigned' : cls,
          'amount': toNum(a['amount']),
          'date': date,
          'method': method,
          'receipt': receipt,
          'studentName': (inv['studentName'] ?? p['studentName'] ?? 'Student').toString(),
          'month': (meta['month'] ?? monthName(toInt(meta['monthNumber']))).toString(),
          'invoiceId': (inv['id'] ?? '').toString(),
          'invoiceNumber': (inv['invoiceNumber'] ?? '').toString(),
        });
      }
    }
    return rows;
  }

  Future<void> _openInvoice(String invoiceId) async {
    if (invoiceId.isEmpty) return;
    await showInvoiceVoucher(context, widget.branch, invoiceId);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final allRows = _allocationRows();
    final months = allRows.map((r) => (r['month'] ?? '').toString()).where((e) => e.isNotEmpty && e != '-').toSet().toList();
    final classes = allRows.map((r) => (r['className'] ?? '').toString()).where((e) => e.isNotEmpty).toSet().toList()..sort();
    final rows = allRows.where((r) {
      if (_reportClass != 'ALL' && r['className'] != _reportClass) return false;
      if (_reportMonth != 'ALL' && r['month'] != _reportMonth) return false;
      return true;
    }).toList();
    final methods = _payments.map((p) => (p['paymentMethod'] ?? '').toString()).where((e) => e.isNotEmpty).toSet().toList()..sort();
    final q = _search.trim().toLowerCase();
    final filtered = _payments.where((p) {
      if (_methodFilter != 'ALL' && (p['paymentMethod'] ?? '').toString() != _methodFilter) return false;
      if (q.isEmpty) return true;
      final allocText = asListOfMaps(p['allocations']).map((a) {
        final inv = asMap(a['invoice']);
        final meta = asMap(inv['metadata']);
        return '${inv['invoiceNumber'] ?? ''} ${meta['month'] ?? ''} ${inv['studentName'] ?? ''} ${inv['className'] ?? ''}';
      }).join(' ');
      return '${p['receiptNumber']} ${p['referenceNumber']} ${p['studentName'] ?? ''} ${p['className'] ?? ''} ${p['paymentMethod']} $allocText'.toLowerCase().contains(q);
    }).toList();
    final total = _payments.fold<double>(0, (s, p) => s + toNum(p['amount']));
    final filteredTotal = filtered.fold<double>(0, (s, p) => s + toNum(p['amount']));

    return RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? const LoadingState(message: 'Loading payments...')
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
              children: [
                NativePageHeader(title: 'Payments', subtitle: 'Branch: ${widget.branch} · ${_payments.length} recorded payments', icon: Icons.receipt_long_rounded),
                Row(
                  children: [
                    Expanded(
                      child: ChoiceChip(
                        label: T('Payments', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _viewMode == 'list' ? Colors.white : text)),
                        selected: _viewMode == 'list',
                        onSelected: (_) => setState(() => _viewMode = 'list'),
                        selectedColor: AppColors.primary,
                        showCheckmark: false,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ChoiceChip(
                        label: T('Payment Report by Class', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _viewMode == 'report' ? Colors.white : text)),
                        selected: _viewMode == 'report',
                        onSelected: (_) => setState(() => _viewMode = 'report'),
                        selectedColor: AppColors.primary,
                        showCheckmark: false,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_error != null)
                  PageCard(child: ErrorState(message: _error!, onRetry: _load))
                else if (_viewMode == 'report')
                  ..._buildReport(context, rows, classes, months, dark, text, muted)
                else ...[
                  Row(
                    children: [
                      Expanded(child: StatPill(label: 'Payments', value: fmtNum(_payments.length), color: AppColors.primary, sub: 'Loaded records')),
                      const SizedBox(width: 10),
                      Expanded(child: StatPill(label: 'Total Collected', value: fmtNum(total), color: _green, sub: 'Birr')),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    onChanged: (v) => setState(() => _search = v),
                    decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: tr('Search receipt, reference, month, student, class...')),
                  ),
                  const SizedBox(height: 9),
                  SizedBox(
                    height: 34,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _chip('All methods', _methodFilter == 'ALL', () => setState(() => _methodFilter = 'ALL')),
                        ...methods.map((m) => _chip(m.replaceAll('_', ' '), _methodFilter == m, () => setState(() => _methodFilter = m))),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      T('Showing ${filtered.length} of ${_payments.length}', style: TextStyle(fontSize: 11.5, color: muted, fontWeight: FontWeight.w600)),
                      const Spacer(),
                      T('Filtered total: ${fmtNum(filteredTotal)} Birr', style: TextStyle(fontSize: 11.5, color: text, fontWeight: FontWeight.w800)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (filtered.isEmpty)
                    const PageCard(child: EmptyState(title: 'No payments found', icon: Icons.receipt_long_rounded))
                  else
                    ...filtered.map((p) => _paymentCard(p, dark)),
                ],
              ],
            ),
    );
  }

  List<Widget> _buildReport(BuildContext context, List<Map<String, dynamic>> rows, List<String> classes, List<String> months, bool dark, Color text, Color muted) {
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final r in rows) {
      grouped.putIfAbsent((r['className'] ?? 'Unassigned').toString(), () => []).add(r);
    }
    final sortedClasses = grouped.keys.toList()..sort();
    final total = rows.fold<double>(0, (s, r) => s + toNum(r['amount']));
    final receiptCount = rows.map((r) => r['receipt']).toSet().length;
    final studentCount = rows.map((r) => r['studentName']).toSet().length;
    return <Widget>[
      Row(
        children: [
          Expanded(child: StatPill(label: 'Total Collected', value: fmtNum(total), color: _green, sub: 'Birr')),
          const SizedBox(width: 8),
          Expanded(child: StatPill(label: 'Classes', value: fmtNum(sortedClasses.length), color: AppColors.primary)),
          const SizedBox(width: 8),
          Expanded(child: StatPill(label: 'Payments', value: fmtNum(receiptCount), color: _blue, sub: '${fmtNum(studentCount)} students')),
        ],
      ),
      const SizedBox(height: 10),
      T('Filter by month', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: muted)),
      const SizedBox(height: 5),
      SizedBox(
        height: 34,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            _chip('All months', _reportMonth == 'ALL', () => setState(() => _reportMonth = 'ALL')),
            ...months.map((m) => _chip(m, _reportMonth == m, () => setState(() => _reportMonth = m))),
          ],
        ),
      ),
      const SizedBox(height: 7),
      T('Filter by class', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: muted)),
      const SizedBox(height: 5),
      SizedBox(
        height: 34,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            _chip('All classes', _reportClass == 'ALL', () => setState(() => _reportClass = 'ALL')),
            ...classes.map((c) => _chip(c, _reportClass == c, () => setState(() => _reportClass = c))),
          ],
        ),
      ),
      const SizedBox(height: 10),
      if (sortedClasses.isEmpty)
        const PageCard(child: EmptyState(title: 'No payments found', icon: Icons.receipt_long_rounded))
      else
        ...sortedClasses.map((cls) {
          final list = grouped[cls]!..sort((a, b) => (b['date'] ?? '').toString().compareTo((a['date'] ?? '').toString()));
          final classTotal = list.fold<double>(0, (s, r) => s + toNum(r['amount']));
          final students = list.map((r) => r['studentName']).toSet();
          final dates = list.map((r) => (r['date'] ?? '').toString()).where((d) => d.isNotEmpty).toSet();
          return PageCard(
            padding: const EdgeInsets.all(13),
            margin: const EdgeInsets.only(bottom: 9),
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                initiallyExpanded: sortedClasses.length <= 3,
                title: Row(
                  children: [
                    Expanded(child: Text(cls, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: text))),
                    Text('${fmtNum(classTotal)} Birr', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: _green)),
                  ],
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: T('${list.length} payment(s) · ${students.length} student(s) · ${dates.length} payment date(s)', style: TextStyle(fontSize: 10.8, color: muted)),
                ),
                children: [
                  const Divider(height: 12),
                  ...list.map((r) {
                    final invNo = (r['invoiceNumber'] ?? '').toString();
                    return InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => _openInvoice((r['invoiceId'] ?? '').toString()),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                        child: Row(
                          children: [
                            CircleAvatar(radius: 14, backgroundColor: _green.withValues(alpha: 0.12), child: const Icon(Icons.check_rounded, color: _green, size: 15)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text((r['studentName'] ?? 'Student').toString(), style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: text)),
                                  T('${r['month']} · ${r['date']} · ${r['method']} · ${r['receipt']}${invNo.isNotEmpty && invNo != '-' ? ' · $invNo' : ''}', style: TextStyle(fontSize: 10.2, color: muted)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text('${fmtNum(r['amount'])} Birr', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: text)),
                            const SizedBox(width: 2),
                            Icon(Icons.chevron_right_rounded, size: 18, color: muted),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
          );
        }),
    ];
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: T(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: selected ? Colors.white : AppColors.text(dark))),
        selected: selected,
        onSelected: (_) => onTap(),
        selectedColor: AppColors.primary,
        backgroundColor: AppColors.card(dark),
        side: BorderSide(color: selected ? AppColors.primary : AppColors.line(dark)),
        showCheckmark: false,
      ),
    );
  }

  Widget _paymentCard(Map<String, dynamic> p, bool dark) {
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final allocs = asListOfMaps(p['allocations']);
    final months = <String>[];
    final classNames = <String>{};
    final studentNames = <String>{};
    String? firstInvoiceId;
    for (final a in allocs) {
      final inv = asMap(a['invoice']);
      final meta = asMap(inv['metadata']);
      if ((meta['month'] ?? '').toString().isNotEmpty) months.add((meta['month'] ?? '').toString());
      if ((inv['className'] ?? '').toString().isNotEmpty) classNames.add((inv['className'] ?? '').toString());
      if ((inv['studentName'] ?? '').toString().isNotEmpty) studentNames.add((inv['studentName'] ?? '').toString());
      if (firstInvoiceId == null && (inv['id'] ?? '').toString().isNotEmpty) firstInvoiceId = (inv['id'] ?? '').toString();
    }
    if (classNames.isEmpty && (p['className'] ?? '').toString().isNotEmpty) classNames.add((p['className'] ?? '').toString());
    if (studentNames.isEmpty && (p['studentName'] ?? '').toString().isNotEmpty) studentNames.add((p['studentName'] ?? '').toString());
    final date = dateOnly(p['paymentDate'] ?? p['createdAt']);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: firstInvoiceId == null ? null : () => _openInvoice(firstInvoiceId!),
      child: PageCard(
        padding: const EdgeInsets.all(13),
        margin: const EdgeInsets.only(bottom: 9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(backgroundColor: _green.withValues(alpha: 0.12), radius: 19, child: const Icon(Icons.check_rounded, color: _green, size: 20)),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: T('Receipt ${p['receiptNumber'] ?? p['receipt'] ?? '-'}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: text))),
                      T('${fmtNum(p['amount'])} Birr', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: _green)),
                    ],
                  ),
                  const SizedBox(height: 3),
                  T('${(p['paymentMethod'] ?? '-').toString().replaceAll('_', ' ')} · $date${(p['referenceNumber'] ?? '').toString().isNotEmpty ? ' · Ref ${p['referenceNumber']}' : ''}', style: TextStyle(fontSize: 11, color: muted)),
                  if (studentNames.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(studentNames.join(', '), style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: text)),
                    ),
                  if (months.isNotEmpty || classNames.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 5,
                      runSpacing: 5,
                      children: [
                        ...months.toSet().map((m) => BranchChip(label: m, color: AppColors.primary)),
                        ...classNames.map((c) => BranchChip(label: c, color: _blue)),
                      ],
                    ),
                  ],
                  if (allocs.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: T('${allocs.length} invoice allocation(s) · status ${p['status'] ?? 'COMPLETED'} · tap to view invoice', style: TextStyle(fontSize: 10.5, color: muted)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
