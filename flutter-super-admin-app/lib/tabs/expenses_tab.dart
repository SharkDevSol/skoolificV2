import 'package:flutter/material.dart';

import '../api.dart';
import '../ethiopian_date.dart';
import '../tab_handle.dart';
import '../theme.dart';
import '../ui.dart';

/// Super Admin Expenses module: dashboard, income, expenses, credits and
/// analysis. All dates shown to the user are Ethiopian.
class ExpensesTab extends StatefulWidget {
  const ExpensesTab({
    super.key,
    required this.branch,
    required this.active,
    required this.handle,
  });

  final String branch;
  final bool active;
  final TabHandle handle;

  @override
  State<ExpensesTab> createState() => _ExpensesTabState();
}

class _ExpensesTabState extends State<ExpensesTab> {
  static const _tabs = ['Dashboard', 'Income', 'Expenses', 'Credit', 'Analysis'];

  int _view = 0;
  bool _loaded = false;
  bool _loading = false;
  int _loadSeq = 0;
  String? _error;

  Map<String, dynamic>? _summary;
  List<Map<String, dynamic>> _entries = [];
  List<Map<String, dynamic>> _credits = [];
  Map<String, List<String>> _categories = {'income': [], 'expense': []};

  DateTime? _from;
  DateTime? _to;
  String _category = '';
  String _analysisKind = 'ALL';
  final _analysisQuery = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.handle.refresh = _load;
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(covariant ExpensesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branch != widget.branch) {
      _loaded = false;
      if (widget.active) _load();
    } else if (!oldWidget.active && widget.active && !_loaded) {
      _load();
    }
  }

  @override
  void dispose() {
    _analysisQuery.dispose();
    super.dispose();
  }

  String? get _fromStr =>
      _from == null ? null : _from!.toIso8601String().substring(0, 10);
  String? get _toStr =>
      _to == null ? null : _to!.toIso8601String().substring(0, 10);

  String get _kindForEntries {
    if (_view == 1) return 'income';
    if (_view == 2) return 'expense';
    return 'ALL';
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    final base = <String, String>{'branchCode': widget.branch};
    final summaryParams = <String, String>{
      ...base,
      if (_fromStr != null) 'from': _fromStr!,
      if (_toStr != null) 'to': _toStr!,
      if (_view == 4) 'kind': _analysisKind,
      if (_view == 4 && _analysisQuery.text.trim().isNotEmpty)
        'q': _analysisQuery.text.trim(),
    };
    final entryParams = <String, String>{
      ...base,
      'kind': _kindForEntries,
      'limit': '200',
      if (_fromStr != null) 'from': _fromStr!,
      if (_toStr != null) 'to': _toStr!,
      if (_category.isNotEmpty) 'category': _category,
    };

    final results = await Future.wait([
      Api.getJson('/expenses/summary', params: summaryParams),
      Api.getJson('/expenses/entries', params: entryParams),
      Api.getJson('/expenses/credits', params: base),
      Api.getJson('/expenses/categories', params: base),
    ]);
    if (!mounted || seq != _loadSeq) return;

    final summary = results[0].data;
    final entries = results[1].data;
    final credits = results[2].data;
    final categories = results[3].data;

    setState(() {
      if (summary != null) _summary = summary;
      if (entries != null) _entries = mapList(entries['entries']);
      if (credits != null) _credits = mapList(credits['credits']);
      if (categories != null) {
        final cats = categories['categories'];
        if (cats is Map) {
          _categories = {
            'income': _stringList(cats['income']),
            'expense': _stringList(cats['expense']),
          };
        }
      }
      _loading = false;
      _loaded = true;
      if (results.every((r) => r.data == null)) {
        _error = 'Could not load expenses. Pull down to retry.';
      }
    });
  }

  List<String> _stringList(dynamic raw) {
    if (raw is! List) return [];
    return raw.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
  }

  Future<void> _pickRange({required bool from}) async {
    final picked = await showEthiopianDatePicker(
      context,
      initialDate: from ? _from : _to,
    );
    if (picked == null) return;
    setState(() {
      if (from) {
        _from = picked;
      } else {
        _to = picked;
      }
    });
    _load();
  }

  void _clearRange() {
    setState(() {
      _from = null;
      _to = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return TabScroll(
      onRefresh: _load,
      children: [
        PillTabs(
          options: _tabs,
          value: _view,
          onChanged: (i) {
            setState(() {
              _view = i;
              _category = '';
            });
            _load();
          },
        ),
        const SizedBox(height: 12),
        if (_loading && !_loaded)
          const LoadingBox(text: 'Loading expenses...')
        else if (_error != null)
          CardBox(child: MessageBanner(_error!, isError: true))
        else ...[
          if (_view == 0) ..._dashboard(c),
          if (_view == 1) ..._entryView(c, 'income'),
          if (_view == 2) ..._entryView(c, 'expense'),
          if (_view == 3) ..._creditView(c),
          if (_view == 4) ..._analysis(c),
        ],
      ],
    );
  }

  // ---------------- dashboard ----------------
  List<Widget> _dashboard(AppColors c) {
    final s = _summary ?? {};
    final balance = toNum(s['balance']);
    final negative = balance < 0;
    final byCategory = mapList(s['byCategory']);
    final recent = mapList(s['recent']);
    final unpaidEntries = mapList(s['unpaidEntries']);
    final maxCat = byCategory.fold<num>(
      1,
      (m, x) => toNum(x['total']) > m ? toNum(x['total']) : m,
    );
    return [
      HeroCard(
        label: 'Current balance',
        value: birr(balance),
        sub: negative
            ? 'Negative balance — paid expenses and credits are more than paid income'
            : 'Paid income minus paid expenses, credit taken and credit given',
      ),
      StatGrid(
        children: [
          StatCard(
            label: 'Income received',
            value: birr(s['incomePaid']),
            valueColor: c.green,
            sub: 'Total ${birr(s['income'])} · unpaid ${birr(s['incomeUnpaid'])}',
          ),
          StatCard(
            label: 'Expenses paid',
            value: birr(s['expensesPaid']),
            valueColor: c.red,
            sub: 'Total ${birr(s['expenses'])} · unpaid ${birr(s['expensesUnpaid'])}',
          ),
          StatCard(
            label: 'Income not received',
            value: birr(s['incomeUnpaid']),
            valueColor: c.amber,
            sub: 'Still to be collected',
          ),
          StatCard(
            label: 'Expenses not paid',
            value: birr(s['expensesUnpaid']),
            valueColor: c.red,
            sub: 'Remember to pay these',
          ),
          StatCard(
            label: 'Credit taken (unpaid)',
            value: birr(s['creditTakenOutstanding']),
            valueColor: c.amber,
            sub: 'Money we still owe',
          ),
          StatCard(
            label: 'Credit given (unpaid)',
            value: birr(s['creditGivenOutstanding']),
            valueColor: c.blue,
            sub: 'Money still to collect',
          ),
        ],
      ),
      CardBox(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const CardTitle('Balance breakdown'),
            KV('Income received', '+${birr(s['incomePaid'])}', color: c.green),
            KV('Income not received', birr(s['incomeUnpaid']), color: c.amber),
            KV('Expenses paid', '-${birr(s['expensesPaid'])}', color: c.red),
            KV('Expenses not paid', birr(s['expensesUnpaid']), color: c.red),
            KV('Credit taken', '+${birr(s['creditTaken'])}', color: c.amber),
            KV('Credit given', '-${birr(s['creditGiven'])}', color: c.blue),
            KV('Credit repayments paid', '-${birr(s['creditRepaidTaken'])}'),
            KV('Credit repayments received', '+${birr(s['creditRepaidGiven'])}'),
            const Divider(height: 18),
            KV(
              'Balance',
              birr(balance),
              color: negative ? c.red : c.green,
            ),
            const SizedBox(height: 4),
            Text(
              'Only paid / received money changes the balance. Unpaid amounts are reminders.',
              style: TextStyle(fontSize: 10.5, color: c.muted),
            ),
          ],
        ),
      ),
      if (unpaidEntries.isNotEmpty) ...[
        SectionTitle('Unpaid reminders', trailing: '${unpaidEntries.length}'),
        CardBox(
          child: Column(
            children: [
              for (final e in unpaidEntries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: (e['entry_type'] == 'income' ? c.amber : c.red)
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Icon(
                          e['entry_type'] == 'income'
                              ? Icons.call_received_rounded
                              : Icons.call_made_rounded,
                          size: 16,
                          color: e['entry_type'] == 'income' ? c.amber : c.red,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${e['category']} · ${e['entry_type'] == 'income' ? 'Income' : 'Expense'}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: c.text,
                              ),
                            ),
                            Text(
                              '${EthiopianDate.formatLong(e['entry_date'])}'
                              '${(e['note'] ?? '').toString().isEmpty ? '' : ' · ${e['note']}'}',
                              style: TextStyle(fontSize: 9.5, color: c.muted),
                            ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            birr(e['unpaid']),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: c.red,
                            ),
                          ),
                          Text(
                            'unpaid',
                            style: TextStyle(fontSize: 9, color: c.muted),
                          ),
                        ],
                      ),
                      IconButton(
                        tooltip: e['entry_type'] == 'income'
                            ? 'Receive payment'
                            : 'Pay now',
                        onPressed: () => _entryPaymentDialog(e),
                        icon: Icon(Icons.payments_rounded,
                            size: 18, color: c.primary),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
      SectionTitle('Spending by category', trailing: _rangeLabel()),
      if (byCategory.isEmpty)
        CardBox(child: const EmptyBox('No income or expenses in this period'))
      else
        CardBox(
          child: Column(
            children: [
              for (final row in byCategory.take(8))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${row['category']}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: c.text,
                              ),
                            ),
                          ),
                          Text(
                            birr(row['total']),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: row['entry_type'] == 'income'
                                  ? c.green
                                  : c.red,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      BarTrack(
                        value: toNum(row['total']).toDouble() / maxCat.toDouble(),
                        color: row['entry_type'] == 'income' ? c.green : c.red,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      SectionTitle('Recent activity'),
      if (recent.isEmpty)
        CardBox(child: const EmptyBox('No entries yet'))
      else
        CardBox(
          child: DataTableX(
            headers: const ['Date', 'Type', 'Category', 'Note', 'Amount'],
            rows: [
              for (final e in recent)
                [
                  cellText(EthiopianDate.formatLong(e['entry_date'])),
                  cellText(
                    e['entry_type'] == 'income' ? 'Income' : 'Expense',
                    color: e['entry_type'] == 'income' ? c.green : c.red,
                    bold: true,
                  ),
                  cellText(e['category']),
                  cellText(e['note'] ?? '—'),
                  cellText(
                    birr(e['amount']),
                    bold: true,
                    color: e['entry_type'] == 'income' ? c.green : c.red,
                  ),
                ],
            ],
          ),
        ),
    ];
  }

  String _rangeLabel() {
    if (_from == null && _to == null) return 'All time';
    final a = _from == null ? 'Start' : EthiopianDate.formatLong(_from);
    final b = _to == null ? 'Today' : EthiopianDate.formatLong(_to);
    return '$a — $b';
  }

  // ---------------- income / expense ----------------
  List<Widget> _entryView(AppColors c, String kind) {
    final isIncome = kind == 'income';
    final title = isIncome ? 'Income' : 'Expenses';
    final cats = _categories[kind] ?? [];
    final total = _entries.fold<num>(0, (s, e) => s + toNum(e['amount']));
    return [
      Row(
        children: [
          Expanded(
            child: PrimaryButton(
              label: 'Add $title',
              icon: Icons.add_rounded,
              onPressed: () => _entryDialog(kind),
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      CardBox(
        child: Row(
          children: [
            Expanded(
              child: FilterField(
                label: 'From (Ethiopian)',
                child: _dateButton(
                  _from,
                  () => _pickRange(from: true),
                  c,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilterField(
                label: 'To (Ethiopian)',
                child: _dateButton(_to, () => _pickRange(from: false), c),
              ),
            ),
            if (_from != null || _to != null) ...[
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Clear dates',
                onPressed: _clearRange,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ],
        ),
      ),
      if (cats.isNotEmpty)
        CardBox(
          child: FilterField(
            label: 'Category',
            child: DropdownButtonFormField<String>(
              value: cats.contains(_category) ? _category : null,
              isExpanded: true,
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'All categories',
              ),
              items: [
                const DropdownMenuItem(value: '', child: Text('All categories')),
                for (final cat in cats)
                  DropdownMenuItem(value: cat, child: Text(cat)),
              ],
              onChanged: (v) {
                setState(() => _category = v ?? '');
                _load();
              },
            ),
          ),
        ),
      SectionTitle(
        title,
        trailing:
            '${_entries.length} entries · ${birr(total)}',
      ),
      if (_entries.isEmpty)
        CardBox(child: EmptyBox('No $title recorded yet'))
      else
        for (final e in _entries)
          CardBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: (isIncome ? c.green : c.red).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        isIncome
                            ? Icons.south_west_rounded
                            : Icons.north_east_rounded,
                        size: 18,
                        color: isIncome ? c.green : c.red,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  '${e['category'] ?? ''}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: c.text,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Pill(
                                '${e['status'] ?? 'paid'}'.toUpperCase(),
                                fontSize: 8.5,
                                color: e['status'] == 'paid'
                                    ? c.green
                                    : e['status'] == 'partial'
                                        ? c.amber
                                        : c.red,
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${EthiopianDate.formatLong(e['entry_date'])}'
                            '${(e['branch_code'] ?? '').toString().isEmpty ? '' : ' · ${e['branch_code']}'}',
                            style: TextStyle(fontSize: 10.5, color: c.muted),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      birr(e['amount']),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: isIncome ? c.green : c.red,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Delete',
                      onPressed: () => _deleteEntry(e),
                      icon: Icon(Icons.delete_outline_rounded,
                          size: 18, color: c.muted),
                    ),
                  ],
                ),
                if ((e['note'] ?? '').toString().trim().isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '${e['note']}',
                    style: TextStyle(fontSize: 11.5, color: c.muted),
                  ),
                ],
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${isIncome ? 'Received' : 'Paid'} ${birr(e['paid'])}'
                        ' · ${isIncome ? 'Not received' : 'Unpaid'} ${birr(e['unpaid'])}',
                        style: TextStyle(fontSize: 10.5, color: c.muted),
                      ),
                    ),
                    if (toNum(e['unpaid']) > 0)
                      TextButton.icon(
                        onPressed: () => _entryPaymentDialog(e),
                        icon: Icon(
                          isIncome
                              ? Icons.call_received_rounded
                              : Icons.payments_rounded,
                          size: 15,
                        ),
                        label: Text(isIncome ? 'Receive' : 'Pay'),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                BarTrack(
                  value: toNum(e['amount']) <= 0
                      ? 0
                      : (toNum(e['paid']) / toNum(e['amount'])).toDouble(),
                  color: toNum(e['unpaid']) > 0 ? c.amber : c.green,
                  height: 6,
                ),
              ],
            ),
          ),
    ];
  }

  Widget _dateButton(DateTime? value, VoidCallback onTap, AppColors c) {
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: c.input,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: c.line),
        ),
        child: Row(
          children: [
            Icon(Icons.calendar_month_rounded, size: 16, color: c.muted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                value == null ? 'Any date' : EthiopianDate.formatLong(value),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: c.text),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------- credit ----------------
  List<Widget> _creditView(AppColors c) {
    final taken = _credits.where((r) => r['direction'] == 'taken').toList();
    final given = _credits.where((r) => r['direction'] == 'given').toList();
    final takenOut = taken.fold<num>(0, (s, r) => s + toNum(r['remaining']));
    final givenOut = given.fold<num>(0, (s, r) => s + toNum(r['remaining']));
    return [
      Row(
        children: [
          Expanded(
            child: PrimaryButton(
              label: 'Take credit',
              icon: Icons.call_received_rounded,
              onPressed: () => _creditDialog('taken'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: PrimaryButton(
              label: 'Give credit',
              icon: Icons.call_made_rounded,
              onPressed: () => _creditDialog('given'),
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      StatGrid(
        children: [
          StatCard(
            label: 'Credit taken (unpaid)',
            value: birr(takenOut),
            valueColor: c.amber,
            sub: 'We still owe this money',
          ),
          StatCard(
            label: 'Credit given (unpaid)',
            value: birr(givenOut),
            valueColor: c.blue,
            sub: 'Still to be collected',
          ),
        ],
      ),
      SectionTitle('Credits', trailing: '${_credits.length} records'),
      if (_credits.isEmpty)
        CardBox(child: const EmptyBox('No credits recorded yet'))
      else
        for (final r in _credits) _creditCard(c, r),
    ];
  }

  Widget _creditCard(AppColors c, Map<String, dynamic> r) {
    final isTaken = r['direction'] == 'taken';
    final amount = toNum(r['amount']);
    final paid = toNum(r['paid']);
    final remaining = toNum(r['remaining']);
    final status = '${r['status'] ?? 'unpaid'}';
    final statusColor = status == 'paid'
        ? c.green
        : status == 'partial'
            ? c.amber
            : c.red;
    return CardBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${r['counterparty'] ?? ''}',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: c.text,
                  ),
                ),
              ),
              Pill(
                isTaken ? 'TAKEN' : 'GIVEN',
                color: isTaken ? c.amber : c.blue,
                fontSize: 9.5,
              ),
              const SizedBox(width: 6),
              Pill(status.toUpperCase(), color: statusColor, fontSize: 9.5),
            ],
          ),
          if ((r['reason'] ?? '').toString().trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '${r['reason']}',
              style: TextStyle(fontSize: 11.5, color: c.muted),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            '${EthiopianDate.formatLong(r['entry_date'])}',
            style: TextStyle(fontSize: 10.5, color: c.muted),
          ),
          const SizedBox(height: 8),
          KV(isTaken ? 'Total borrowed' : 'Total lent', birr(amount)),
          KV('Paid / collected', birr(paid), color: c.green),
          KV(
            'Remaining unpaid',
            birr(remaining),
            color: remaining > 0 ? c.red : c.green,
          ),
          const SizedBox(height: 8),
          BarTrack(
            value: amount <= 0 ? 0 : (paid / amount).toDouble(),
            color: statusColor,
            height: 7,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (remaining > 0)
                Expanded(
                  child: PrimaryButton(
                    label: 'Add payment',
                    height: 40,
                    icon: Icons.payments_rounded,
                    onPressed: () => _paymentDialog(r),
                  ),
                ),
              if (remaining > 0) const SizedBox(width: 8),
              IconButton(
                tooltip: 'Delete credit',
                onPressed: () => _deleteCredit(r),
                icon: Icon(Icons.delete_outline_rounded, color: c.muted),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------- analysis ----------------
  List<Widget> _analysis(AppColors c) {
    final s = _summary ?? {};
    final rows = mapList(s['byCategory']);
    final months = mapList(s['byMonth']);
    final showIncome = _analysisKind != 'expense';
    final showExpense = _analysisKind != 'income';

    List<Map<String, dynamic>> merged(String kind) {
      final byName = <String, Map<String, dynamic>>{};
      for (final r in rows.where((r) => r['entry_type'] == kind)) {
        byName['${r['category']}'] = Map<String, dynamic>.from(r);
      }
      final list = <Map<String, dynamic>>[];
      for (final cat in _categories[kind] ?? <String>[]) {
        final existing = byName.remove(cat);
        list.add(existing ??
            {
              'category': cat,
              'entry_type': kind,
              'total': 0,
              'paid': 0,
              'unpaid': 0,
            });
      }
      list.addAll(byName.values);
      list.sort((a, b) => toNum(b['total']).compareTo(toNum(a['total'])));
      return list;
    }

    final incomeRows = merged('income');
    final expenseRows = merged('expense');

    return [
      CardBox(
        child: Column(
          children: [
            Segmented(
              options: const ['All', 'Income', 'Expenses'],
              value: _analysisKind == 'income'
                  ? 1
                  : _analysisKind == 'expense'
                      ? 2
                      : 0,
              onChanged: (i) {
                setState(() {
                  _analysisKind = i == 1
                      ? 'income'
                      : i == 2
                          ? 'expense'
                          : 'ALL';
                });
                _load();
              },
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _analysisQuery,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _load(),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Search category or note',
                prefixIcon: const Icon(Icons.search, size: 18),
                suffixIcon: IconButton(
                  tooltip: 'Search',
                  icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                  onPressed: _load,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilterField(
                    label: 'From (Ethiopian)',
                    child: _dateButton(_from, () => _pickRange(from: true), c),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilterField(
                    label: 'To (Ethiopian)',
                    child: _dateButton(_to, () => _pickRange(from: false), c),
                  ),
                ),
                if (_from != null || _to != null) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Clear dates',
                    onPressed: _clearRange,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: KV('Balance for this period', birr(s['balance']),
                      color: toNum(s['balance']) < 0 ? c.red : c.green),
                ),
              ],
            ),
            const SizedBox(height: 6),
            KV('Total income', birr(s['income']), color: c.green),
            KV('Income received', birr(s['incomePaid']), color: c.green),
            KV('Income unpaid', birr(s['incomeUnpaid']), color: c.amber),
            KV('Total expenses', birr(s['expenses']), color: c.red),
            KV('Expenses paid', birr(s['expensesPaid']), color: c.red),
            KV('Expenses unpaid', birr(s['expensesUnpaid']), color: c.amber),
          ],
        ),
      ),
      if (showIncome) ...[
        SectionTitle('Income by category',
            trailing: '${incomeRows.length} categories'),
        CardBox(
          child: DataTableX(
            headers: const ['Category', 'Total', 'Received', 'Unpaid', 'Share'],
            rows: [
              for (final r in incomeRows)
                [
                  cellText(r['category']),
                  cellText(birr(r['total']), bold: true, color: c.green),
                  cellText(birr(r['paid']), color: c.green),
                  cellText(birr(r['unpaid']),
                      color: toNum(r['unpaid']) > 0 ? c.amber : c.muted),
                  cellText(
                    toNum(s['income']) <= 0
                        ? '0%'
                        : '${(toNum(r['total']) / toNum(s['income']) * 100).toStringAsFixed(1)}%',
                  ),
                ],
            ],
          ),
        ),
      ],
      if (showExpense) ...[
        SectionTitle('Expenses by category',
            trailing: '${expenseRows.length} categories'),
        CardBox(
          child: DataTableX(
            headers: const ['Category', 'Total', 'Paid', 'Unpaid', 'Share'],
            rows: [
              for (final r in expenseRows)
                [
                  cellText(r['category']),
                  cellText(birr(r['total']), bold: true, color: c.red),
                  cellText(birr(r['paid']), color: c.red),
                  cellText(birr(r['unpaid']),
                      color: toNum(r['unpaid']) > 0 ? c.amber : c.muted),
                  cellText(
                    toNum(s['expenses']) <= 0
                        ? '0%'
                        : '${(toNum(r['total']) / toNum(s['expenses']) * 100).toStringAsFixed(1)}%',
                  ),
                ],
            ],
          ),
        ),
      ],
      SectionTitle('Monthly trend (Ethiopian)'),
      CardBox(
        child: months.isEmpty
            ? const EmptyBox('No monthly data in this period')
            : DataTableX(
                headers: const ['Month', 'Income', 'Expense', 'Net'],
                rows: [
                  for (final m in months)
                    [
                      cellText(_ethMonthLabel('${m['month'] ?? ''}')),
                      cellText(
                        m['entry_type'] == 'income' ? birr(m['total']) : '—',
                        color: m['entry_type'] == 'income' ? c.green : null,
                      ),
                      cellText(
                        m['entry_type'] == 'expense' ? birr(m['total']) : '—',
                        color: m['entry_type'] == 'expense' ? c.red : null,
                      ),
                      cellText(
                        '${m['entry_type'] == 'income' ? '+' : '-'}${birr(m['total'])}',
                        color: m['entry_type'] == 'income' ? c.green : c.red,
                      ),
                    ],
                ],
              ),
      ),
    ];
  }

  String _ethMonthLabel(String ym) {
    final parts = ym.split('-');
    if (parts.length < 2) return ym;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (y == null || m == null) return ym;
    final eth = EthiopianDate.fromGregorian(DateTime(y, m, 15));
    return '${eth.monthName} ${eth.year}';
  }

  // ---------------- dialogs ----------------
  Future<void> _deleteEntry(Map<String, dynamic> e) async {
    final ok = await _confirm(
      'Delete entry?',
      '${e['category']} · ${birr(e['amount'])} will be removed from the balance.',
    );
    if (!ok) return;
    await Api.deleteJson('/expenses/entries/${e['id']}');
    await _load();
  }

  Future<void> _deleteCredit(Map<String, dynamic> r) async {
    final ok = await _confirm(
      'Delete credit?',
      'All payments linked to ${r['counterparty']} will also be deleted.',
    );
    if (!ok) return;
    await Api.deleteJson('/expenses/credits/${r['id']}');
    await _load();
  }

  Future<bool> _confirm(String title, String body) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _entryDialog(String kind) async {
    final isIncome = kind == 'income';
    final totalCtrl = TextEditingController();
    final paidCtrl = TextEditingController();
    final unpaidCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    var cats = List<String>.from(_categories[kind] ?? []);
    String? category = cats.isNotEmpty ? cats.first : null;
    var date = DateTime.now();
    var saving = false;
    final amountLabel = isIncome ? 'Received now' : 'Paid now';

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            Future<void> save() async {
              final total = num.tryParse(totalCtrl.text.trim());
              final paid = num.tryParse(paidCtrl.text.trim());
              final unpaid = num.tryParse(unpaidCtrl.text.trim());
              if (category == null || category!.trim().isEmpty) {
                _snack(ctx, 'Choose or create a category');
                return;
              }
              if ((total == null || total <= 0) &&
                  (paid == null || paid <= 0) &&
                  (unpaid == null || unpaid <= 0)) {
                _snack(ctx,
                    'Enter a total, a paid amount or an unpaid amount');
                return;
              }
              setLocal(() => saving = true);
              final res = await Api.postJson('/expenses/entries', {
                'branchCode': widget.branch,
                'kind': kind,
                'category': category,
                if (total != null) 'totalAmount': total,
                if (paid != null) 'paidAmount': paid,
                if (unpaid != null) 'unpaidAmount': unpaid,
                'note': noteCtrl.text.trim(),
                'date': date.toIso8601String().substring(0, 10),
              });
              if (!ctx.mounted) return;
              if (!res.ok) {
                setLocal(() => saving = false);
                _snack(ctx, res.errorMessage ?? 'Could not save');
                return;
              }
              Navigator.of(ctx).pop();
            }

            return AlertDialog(
              title: Text(isIncome ? 'Add income' : 'Add expense'),
              content: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: category,
                              isExpanded: true,
                              decoration:
                                  const InputDecoration(labelText: 'Category'),
                              items: [
                                for (final cat in cats)
                                  DropdownMenuItem(value: cat, child: Text(cat)),
                              ],
                              onChanged: (v) => setLocal(() => category = v),
                            ),
                          ),
                          IconButton(
                            tooltip: 'New category',
                            onPressed: () async {
                              final name = await _newCategoryDialog(kind);
                              if (name == null || !ctx.mounted) return;
                              setLocal(() {
                                if (!cats.contains(name)) cats.add(name);
                                category = name;
                              });
                            },
                            icon: const Icon(Icons.add_circle_outline_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: totalCtrl,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Total amount (optional)',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: paidCtrl,
                              keyboardType: const TextInputType.numberWithOptions(
                                  decimal: true),
                              decoration: InputDecoration(
                                labelText: isIncome
                                    ? 'Received now (optional)'
                                    : 'Paid now (optional)',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: unpaidCtrl,
                              keyboardType: const TextInputType.numberWithOptions(
                                  decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'Unpaid (optional)',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Fill total, or $amountLabel, or unpaid — you do not need all three. Only paid / received money changes the balance.',
                          style: TextStyle(
                            fontSize: 9.5,
                            color: AppColors.of(ctx).muted,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      InkWell(
                        onTap: () async {
                          final picked = await showEthiopianDatePicker(
                            ctx,
                            initialDate: date,
                          );
                          if (picked != null) setLocal(() => date = picked);
                        },
                        child: InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Date (Ethiopian)',
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.calendar_month_rounded, size: 18),
                              const SizedBox(width: 8),
                              Text(EthiopianDate.formatLong(date)),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: noteCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'Note (optional)',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: saving ? null : save,
                  child: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
    if (mounted) {
      setState(() => _category = '');
      _load();
    }
  }

  Future<void> _entryPaymentDialog(Map<String, dynamic> entry) async {
    final isIncome = entry['entry_type'] == 'income';
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    var date = DateTime.now();
    var saving = false;
    final unpaid = toNum(entry['unpaid']);

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            Future<void> save() async {
              final amount = num.tryParse(amountCtrl.text.trim());
              if (amount == null || amount <= 0) {
                _snack(ctx, 'Enter an amount greater than zero');
                return;
              }
              setLocal(() => saving = true);
              final res = await Api.postJson(
                '/expenses/entries/${entry['id']}/payments',
                {
                  'amount': amount,
                  'date': date.toIso8601String().substring(0, 10),
                  'note': noteCtrl.text.trim(),
                },
              );
              if (!ctx.mounted) return;
              if (!res.ok) {
                setLocal(() => saving = false);
                _snack(ctx, res.errorMessage ?? 'Could not save payment');
                return;
              }
              Navigator.of(ctx).pop();
            }

            return AlertDialog(
              title: Text(isIncome ? 'Receive payment' : 'Pay expense'),
              content: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      KV('Entry total', birr(entry['amount'])),
                      KV(isIncome ? 'Already received' : 'Already paid',
                          birr(entry['paid']), color: AppColors.of(ctx).green),
                      KV('Remaining unpaid', birr(unpaid),
                          color: AppColors.of(ctx).red),
                      const SizedBox(height: 10),
                      TextField(
                        controller: amountCtrl,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Amount to pay now (Birr)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      InkWell(
                        onTap: () async {
                          final picked = await showEthiopianDatePicker(
                            ctx,
                            initialDate: date,
                          );
                          if (picked != null) setLocal(() => date = picked);
                        },
                        child: InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Payment date (Ethiopian)',
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.calendar_month_rounded, size: 18),
                              const SizedBox(width: 8),
                              Text(EthiopianDate.formatLong(date)),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: noteCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Note (optional)',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: saving ? null : save,
                  child: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Text('Save payment'),
                ),
              ],
            );
          },
        );
      },
    );
    if (mounted) _load();
  }

  Future<String?> _newCategoryDialog(String kind) async {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('New ${kind == 'income' ? 'income' : 'expense'} category'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Category name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final name = ctrl.text.trim();
              if (name.isEmpty) return;
              final res = await Api.postJson('/expenses/categories', {
                'branchCode': widget.branch,
                'kind': kind,
                'name': name,
              });
              if (!ctx.mounted) return;
              if (!res.ok) {
                _snack(ctx, res.errorMessage ?? 'Could not save category');
                return;
              }
              Navigator.of(ctx).pop(name);
            },
            child: const Text('Save category'),
          ),
        ],
      ),
    );
  }

  Future<void> _creditDialog(String direction) async {
    final isTaken = direction == 'taken';
    final whoCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    var date = DateTime.now();
    var saving = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            Future<void> save() async {
              final amount = num.tryParse(amountCtrl.text.trim());
              if (whoCtrl.text.trim().isEmpty) {
                _snack(ctx, 'Enter who the credit is with');
                return;
              }
              if (amount == null || amount <= 0) {
                _snack(ctx, 'Enter an amount greater than zero');
                return;
              }
              setLocal(() => saving = true);
              final res = await Api.postJson('/expenses/credits', {
                'branchCode': widget.branch,
                'direction': direction,
                'counterparty': whoCtrl.text.trim(),
                'reason': reasonCtrl.text.trim(),
                'amount': amount,
                'date': date.toIso8601String().substring(0, 10),
              });
              if (!ctx.mounted) return;
              if (!res.ok) {
                setLocal(() => saving = false);
                _snack(ctx, res.errorMessage ?? 'Could not save credit');
                return;
              }
              Navigator.of(ctx).pop();
            }

            return AlertDialog(
              title: Text(isTaken ? 'Take credit' : 'Give credit'),
              content: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: whoCtrl,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                            labelText: 'Who is it with?'),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: amountCtrl,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        decoration:
                            const InputDecoration(labelText: 'Amount (Birr)'),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: reasonCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                            labelText: 'Why? (optional)'),
                      ),
                      const SizedBox(height: 10),
                      InkWell(
                        onTap: () async {
                          final picked = await showEthiopianDatePicker(
                            ctx,
                            initialDate: date,
                          );
                          if (picked != null) setLocal(() => date = picked);
                        },
                        child: InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Date (Ethiopian)',
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.calendar_month_rounded, size: 18),
                              const SizedBox(width: 8),
                              Text(EthiopianDate.formatLong(date)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: saving ? null : save,
                  child: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
    if (mounted) _load();
  }

  Future<void> _paymentDialog(Map<String, dynamic> credit) async {
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    var date = DateTime.now();
    var saving = false;
    final remaining = toNum(credit['remaining']);

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            Future<void> save() async {
              final amount = num.tryParse(amountCtrl.text.trim());
              if (amount == null || amount <= 0) {
                _snack(ctx, 'Enter an amount greater than zero');
                return;
              }
              setLocal(() => saving = true);
              final res = await Api.postJson(
                '/expenses/credits/${credit['id']}/payments',
                {
                  'amount': amount,
                  'date': date.toIso8601String().substring(0, 10),
                  'note': noteCtrl.text.trim(),
                },
              );
              if (!ctx.mounted) return;
              if (!res.ok) {
                setLocal(() => saving = false);
                _snack(ctx, res.errorMessage ?? 'Could not save payment');
                return;
              }
              Navigator.of(ctx).pop();
            }

            return AlertDialog(
              title: Text('Add payment · ${credit['counterparty']}'),
              content: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      KV('Remaining unpaid', birr(remaining)),
                      const SizedBox(height: 10),
                      TextField(
                        controller: amountCtrl,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        decoration:
                            const InputDecoration(labelText: 'Amount (Birr)'),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: noteCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Note (optional)'),
                      ),
                      const SizedBox(height: 10),
                      InkWell(
                        onTap: () async {
                          final picked = await showEthiopianDatePicker(
                            ctx,
                            initialDate: date,
                          );
                          if (picked != null) setLocal(() => date = picked);
                        },
                        child: InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Date (Ethiopian)',
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.calendar_month_rounded, size: 18),
                              const SizedBox(width: 8),
                              Text(EthiopianDate.formatLong(date)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: saving ? null : save,
                  child: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Text('Save payment'),
                ),
              ],
            );
          },
        );
      },
    );
    if (mounted) _load();
  }

  void _snack(BuildContext ctx, String message) {
    ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(message)));
  }
}
