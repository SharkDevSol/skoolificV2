import 'package:flutter/material.dart';
import 'api.dart';
import 'page_catalog.dart';
import 'theme.dart';
import 'l10n.dart';

class FinanceAccountsPage extends StatefulWidget {
  const FinanceAccountsPage({super.key, required this.dark});
  final bool dark;

  @override
  State<FinanceAccountsPage> createState() => _FinanceAccountsPageState();
}

class _FinanceAccountsPageState extends State<FinanceAccountsPage> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _accounts = [];
  List<Map<String, dynamic>> _staff = [];
  List<Map<String, dynamic>> _branches = [];
  List<Map<String, dynamic>> _superAccounts = [];
  List<String> _availableTabs = allPageKeys;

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
    final res = await Api.getJson('/finance-app/accounts');
    if (!mounted) return;
    final d = res.data;
    if (d == null) {
      setState(() {
        _loading = false;
        _error = res.errorMessage ?? 'Could not load finance accounts';
      });
      return;
    }
    setState(() {
      _accounts = _list(d['accounts']);
      _staff = _list(d['staffCandidates']);
      _branches = _list(d['branches']);
      _superAccounts = _list(d['superAccounts']);
      final rawTabs = d['availableTabs'];
      _availableTabs = rawTabs is List && rawTabs.isNotEmpty
          ? rawTabs.map((e) => e.toString()).toList()
          : allPageKeys;
      _loading = false;
    });
  }

  static List<Map<String, dynamic>> _list(dynamic v) {
    if (v is! List) return [];
    return v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  String _pageLabel(String key) => pageByKey(key)?.label ?? key;

  Future<void> _openEditor({Map<String, dynamic>? account, Map<String, dynamic>? staff}) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AccountEditor(
        dark: widget.dark,
        account: account,
        initialStaff: staff,
        branches: _branches,
        staffList: _staff,
        availableTabs: _availableTabs,
      ),
    );
    if (changed == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final card = AppColors.card(dark);
    final line = AppColors.line(dark);
    final availableStaff = _staff.where((s) => s['hasAccount'] != true).toList();

    return Scaffold(
      backgroundColor: AppColors.scaffold(dark),
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        title: const T('Finance Accounts', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEditor(),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: const T('Create finance account', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 90),
                children: [
                  if (_error != null)
                    Container(
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(color: const Color(0x22D64545), borderRadius: BorderRadius.circular(12)),
                      child: T(_error!, style: const TextStyle(color: Color(0xFFD64545))),
                    ),
                  Container(
                    padding: const EdgeInsets.all(15),
                    decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(16), border: Border.all(color: line)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T('Finance access accounts', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: text)),
                        const SizedBox(height: 5),
                        T(
                          'Create login access for finance staff and choose exactly which pages of the Super Finance app they can see.',
                          style: TextStyle(fontSize: 12.3, color: muted, height: 1.45),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_accounts.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(16), border: Border.all(color: line)),
                      child: T('No finance accounts yet. Tap "Create finance account" to add one.', style: TextStyle(color: muted, fontSize: 12.5)),
                    )
                  else
                    ..._accounts.map((a) => _accountCard(a, dark)),
                  if (availableStaff.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 8),
                      child: T('Finance staff without app access', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: text)),
                    ),
                    ...availableStaff.take(30).map((s) => _staffCard(s, dark)),
                  ],
                  if (_superAccounts.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 8),
                      child: T('Super Finance accounts · all pages · all branches', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: text)),
                    ),
                    ..._superAccounts.map((s) => _superCard(s, dark)),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _accountCard(Map<String, dynamic> a, bool dark) {
    final card = AppColors.card(dark);
    final line = AppColors.line(dark);
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final perms = a['permissions'] is Map ? Map<String, dynamic>.from(a['permissions'] as Map) : <String, dynamic>{};
    final tabs = perms['tabs'] is List ? (perms['tabs'] as List).map((e) => e.toString()).toList() : <String>[];
    final active = a['isActive'] != false;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(16), border: Border.all(color: line)),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _openEditor(account: a),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T((a['fullName'] ?? a['username']).toString(), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: text)),
                        const SizedBox(height: 2),
                        T('@${a['username']} · ${a['branchCode']}', style: TextStyle(fontSize: 11.5, color: muted)),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(color: active ? const Color(0x22107C41) : const Color(0x22D64545), borderRadius: BorderRadius.circular(20)),
                    child: T(active ? 'ACTIVE' : 'DISABLED', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: active ? const Color(0xFF107C41) : const Color(0xFFD64545))),
                  ),
                ],
              ),
              const SizedBox(height: 9),
              if (tabs.isEmpty)
                T('No pages allowed', style: TextStyle(fontSize: 11.5, color: muted))
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: tabs.map((t) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                    child: T(_pageLabel(t), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: dark ? Colors.white : AppColors.primary)),
                  )).toList(),
                ),
              const SizedBox(height: 7),
              Row(
                children: [
                  Expanded(child: T('Tap to change page access, password or status', style: TextStyle(fontSize: 10.5, color: muted))),
                  TextButton.icon(
                    onPressed: () => _openEditor(account: a),
                    style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size(0, 30), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                    icon: const Icon(Icons.edit_rounded, size: 15),
                    label: const T('Edit', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _staffCard(Map<String, dynamic> s, bool dark) {
    final card = AppColors.card(dark);
    final line = AppColors.line(dark);
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(14), border: Border.all(color: line)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                T((s['fullName'] ?? s['staffUsername']).toString(), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: text)),
                const SizedBox(height: 2),
                T('@${s['staffUsername']} · ${s['branchCode']} · ${s['staffType']}', style: TextStyle(fontSize: 11, color: muted)),
              ],
            ),
          ),
          TextButton(onPressed: () => _openEditor(staff: s), child: const T('Give access')),
        ],
      ),
    );
  }

  Widget _superCard(Map<String, dynamic> s, bool dark) {
    final card = AppColors.card(dark);
    final line = AppColors.line(dark);
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(14), border: Border.all(color: line)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                T((s['fullName'] ?? s['username']).toString(), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: text)),
                const SizedBox(height: 2),
                T('@${s['username']} · Full access', style: TextStyle(fontSize: 11, color: muted)),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: AppColors.accent.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(14)),
            child: T('SUPER FINANCE', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: AppColors.accent)),
          ),
        ],
      ),
    );
  }
}

class _AccountEditor extends StatefulWidget {
  const _AccountEditor({
    required this.dark,
    required this.branches,
    required this.staffList,
    required this.availableTabs,
    this.account,
    this.initialStaff,
  });

  final bool dark;
  final List<Map<String, dynamic>> branches;
  final List<Map<String, dynamic>> staffList;
  final List<String> availableTabs;
  final Map<String, dynamic>? account;
  final Map<String, dynamic>? initialStaff;

  @override
  State<_AccountEditor> createState() => _AccountEditorState();
}

class _AccountEditorState extends State<_AccountEditor> {
  late final TextEditingController _username;
  late final TextEditingController _fullName;
  final _password = TextEditingController();
  String? _branchCode;
  String? _staffGlobalId;
  String? _staffUsername;
  late Set<String> _tabs;
  late bool _active;
  bool _busy = false;
  String? _error;

  bool get _isEdit => widget.account != null && widget.account!['id'] != null;

  @override
  void initState() {
    super.initState();
    final a = widget.account;
    final staff = widget.initialStaff;
    if (_isEdit) {
      _username = TextEditingController(text: (a!['username'] ?? '').toString());
      _fullName = TextEditingController(text: (a['fullName'] ?? '').toString());
      final fallbackBranch = widget.branches.isNotEmpty ? (widget.branches.first['branchCode'] ?? '') : '';
      _branchCode = (a['branchCode'] ?? fallbackBranch ?? '').toString().toUpperCase();
      final perms = a['permissions'] is Map ? Map<String, dynamic>.from(a['permissions'] as Map) : <String, dynamic>{};
      final tabs = perms['tabs'] is List ? (perms['tabs'] as List).map((e) => e.toString()).toList() : <String>[];
      _tabs = tabs.where(widget.availableTabs.contains).toSet();
      _active = a['isActive'] != false;
    } else if (staff != null) {
      _branchCode = (staff['branchCode'] ?? '').toString().toUpperCase();
      _staffGlobalId = staff['staffGlobalId']?.toString();
      _staffUsername = staff['staffUsername']?.toString();
      _username = TextEditingController(text: (_staffUsername ?? '').toLowerCase());
      _fullName = TextEditingController(text: (staff['fullName'] ?? _staffUsername ?? '').toString());
      _tabs = widget.availableTabs.toSet();
      _active = true;
    } else {
      _branchCode = widget.branches.isNotEmpty ? (widget.branches.first['branchCode'] ?? '').toString().toUpperCase() : null;
      _username = TextEditingController();
      _fullName = TextEditingController();
      _tabs = widget.availableTabs.toSet();
      _active = true;
    }
  }

  @override
  void dispose() {
    _username.dispose();
    _fullName.dispose();
    _password.dispose();
    super.dispose();
  }

  String _label(String key) => pageByKey(key)?.label ?? key;

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final perms = {'tabs': _tabs.toList()};
      if (_isEdit) {
        final id = widget.account!['id'];
        final body = <String, dynamic>{
          'fullName': _fullName.text.trim(),
          'username': _username.text.trim().toLowerCase(),
          'isActive': _active,
          'permissions': perms,
        };
        if (_password.text.trim().isNotEmpty) body['password'] = _password.text.trim();
        final r = await Api.putJson('/finance-app/accounts/$id', body);
        if (!r.ok) throw Exception(r.errorMessage ?? 'Could not save the account');
      } else {
        final staff = widget.staffList.where((s) =>
            s['hasAccount'] != true &&
            (s['branchCode'] ?? '').toString().toUpperCase() == (_branchCode ?? '') &&
            (s['staffUsername'] ?? '').toString() == (_staffUsername ?? '')).cast<Map<String, dynamic>?>().firstOrNull;
        if ((_branchCode ?? '').isEmpty) throw Exception('Select a branch');
        if (staff == null) throw Exception('Select a Finance staff member');
        final body = <String, dynamic>{
          'branchCode': _branchCode,
          'username': _username.text.trim().toLowerCase(),
          'fullName': (staff['fullName'] ?? _username.text.trim()).toString(),
          'staffGlobalId': _staffGlobalId,
          'staffUsername': _staffUsername,
          'permissions': perms,
        };
        final r = await Api.postJson('/finance-app/accounts', body);
        if (!r.ok) throw Exception(r.errorMessage ?? 'Could not create the account');
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _delete() async {
    final id = widget.account!['id'];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const T('Delete account?'),
        content: T('Remove @${widget.account!['username']} access permanently?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const T('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), style: FilledButton.styleFrom(backgroundColor: Colors.red), child: const T('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    final r = await Api.deleteJson('/finance-app/accounts/$id');
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error = r.errorMessage ?? 'Could not delete the account';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final card = AppColors.card(dark);
    final line = AppColors.line(dark);
    final branchCode = _branchCode;
    final branchStaff = widget.staffList.where((s) {
      if (_isEdit) return false;
      if (s['hasAccount'] == true) return false;
      return branchCode != null && (s['branchCode'] ?? '').toString().toUpperCase() == branchCode;
    }).toList();
    final staffSelected = branchStaff.any((s) =>
        (s['staffUsername'] ?? '').toString() == (_staffUsername ?? '') &&
        (s['staffGlobalId'] ?? '').toString() == (_staffGlobalId ?? ''));

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        margin: const EdgeInsets.all(10),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
        decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(22), border: Border.all(color: line)),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(width: 38, height: 4, margin: const EdgeInsets.only(bottom: 12), decoration: BoxDecoration(color: line, borderRadius: BorderRadius.circular(99))),
                ),
                T(_isEdit ? 'Edit finance account' : 'Create finance account', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: text)),
                const SizedBox(height: 12),
                if (!_isEdit) ...[
                  DropdownButtonFormField<String>(
                    value: widget.branches.any((b) => (b['branchCode'] ?? '').toString().toUpperCase() == _branchCode) ? _branchCode : null,
                    decoration: InputDecoration(labelText: tr('Branch')),
                    items: widget.branches.map((b) {
                      final code = (b['branchCode'] ?? '').toString().toUpperCase();
                      return DropdownMenuItem<String>(value: code, child: T('$code — ${b['branchName'] ?? code}', style: const TextStyle(fontSize: 13)));
                    }).toList(),
                    onChanged: (v) => setState(() {
                      _branchCode = v;
                      _staffGlobalId = null;
                      _staffUsername = null;
                      _username.clear();
                      _fullName.clear();
                    }),
                  ),
                  const SizedBox(height: 10),
                  if (branchStaff.isNotEmpty)
                    DropdownButtonFormField<String>(
                      value: staffSelected ? _staffUsername : null,
                      decoration: InputDecoration(labelText: tr('Finance staff *'), prefixIcon: const Icon(Icons.badge_rounded)),
                      items: branchStaff.map((s) {
                        final u = (s['staffUsername'] ?? '').toString();
                        return DropdownMenuItem<String>(value: u, child: Text('${s['fullName'] ?? u} (@$u) - ${s['staffType'] ?? ''}', style: const TextStyle(fontSize: 12.5), overflow: TextOverflow.ellipsis));
                      }).toList(),
                      onChanged: (v) {
                        final s = branchStaff.firstWhere((x) => x['staffUsername'] == v, orElse: () => <String, dynamic>{});
                        setState(() {
                          _staffUsername = v;
                          _staffGlobalId = s['staffGlobalId']?.toString();
                          if (v != null) {
                            _username.text = v.toLowerCase();
                            _fullName.text = (s['fullName'] ?? v).toString();
                          } else {
                            _username.clear();
                            _fullName.clear();
                          }
                        });
                      },
                    )
                  else
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: AppColors.accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                      child: T('No Finance staff without an app account in this branch.', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  const SizedBox(height: 10),
                  if (staffSelected)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(11), border: Border.all(color: AppColors.primary.withValues(alpha: 0.25))),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Icon(Icons.key_rounded, size: 17, color: AppColors.primary),
                            const SizedBox(width: 6),
                            Expanded(child: T('Uses staff registration login', style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: text))),
                          ]),
                          const SizedBox(height: 4),
                          T('Username: ${_username.text}', style: TextStyle(fontSize: 12, color: text, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          T('Password: same password generated for this staff in Register Staff.', style: TextStyle(fontSize: 11.5, color: muted, height: 1.35)),
                        ],
                      ),
                    ),
                ] else ...[
                  TextField(controller: _username, decoration: InputDecoration(labelText: tr('Login username'))),
                  const SizedBox(height: 10),
                  TextField(controller: _fullName, decoration: InputDecoration(labelText: tr('Full name'))),
                  const SizedBox(height: 10),
                  TextField(controller: _password, obscureText: true, decoration: InputDecoration(labelText: tr('New password (leave empty to keep)'))),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(child: T('Pages this account can see', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: text))),
                    TextButton(
                      onPressed: () => setState(() => _tabs = widget.availableTabs.toSet()),
                      child: const T('Select all'),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _tabs = {}),
                      child: const T('Clear'),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: widget.availableTabs.map((t) {
                    final on = _tabs.contains(t);
                    return FilterChip(
                      label: T(_label(t), style: const TextStyle(fontSize: 11)),
                      selected: on,
                      onSelected: (v) => setState(() {
                        if (v) {
                          _tabs.add(t);
                        } else {
                          _tabs.remove(t);
                        }
                      }),
                    );
                  }).toList(),
                ),
                if (_isEdit)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: _active,
                    onChanged: (v) => setState(() => _active = v),
                    title: T('Account active', style: TextStyle(fontSize: 12.5, color: text)),
                  ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: const Color(0x22D64545), borderRadius: BorderRadius.circular(10)),
                    child: T(_error!, style: const TextStyle(color: Color(0xFFD64545), fontSize: 12)),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 46,
                        child: FilledButton(
                          onPressed: _busy ? null : _save,
                          style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                          child: T(_busy ? 'Saving...' : (_isEdit ? 'Save changes' : 'Create finance account')),
                        ),
                      ),
                    ),
                    if (_isEdit) ...[
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 46,
                        child: OutlinedButton(
                          onPressed: _busy ? null : _delete,
                          style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.red), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                          child: const T('Delete'),
                        ),
                      ),
                    ],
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
