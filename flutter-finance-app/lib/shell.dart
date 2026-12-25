import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'accounts_page.dart';
import 'account_settings_page.dart';
import 'api.dart';
import 'app_back.dart';
import 'brand.dart';
import 'native_pages.dart';
import 'page_catalog.dart';
import 'theme.dart';
import 'l10n.dart';

class FinanceShell extends StatefulWidget {
  const FinanceShell({super.key, required this.dark, required this.onToggleDark, required this.onLogout});

  final bool dark;
  final VoidCallback onToggleDark;
  final Future<void> Function() onLogout;

  @override
  State<FinanceShell> createState() => _FinanceShellState();
}

class _FinanceShellState extends State<FinanceShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  String? _selectedKey;
  late String _branch;
  int _refreshTick = 0;
  final Set<String> _openSections = {};
  final List<String> _pageHistory = [];
  DateTime? _lastBackAt;
  bool _pageChosenByUser = false;

  String get _lastPagePrefKey =>
      'finance_last_page_${Api.username.toLowerCase()}_${_branch.toLowerCase()}';

  Future<void> _restoreLastPage({bool force = false}) async {
    try {
      final p = await SharedPreferences.getInstance();
      final saved = p.getString(_lastPagePrefKey);
      if (!mounted || saved == null || saved.isEmpty) return;
      if (_pageChosenByUser && !force) return;
      final pages = _allowedPages;
      final match = pages.where((x) => x.key == saved);
      if (match.isEmpty || _selectedKey == saved) return;
      setState(() {
        _selectedKey = saved;
        _openSections.add(match.first.section);
      });
    } catch (_) {}
  }

  Future<void> _saveLastPage(String? key) async {
    try {
      final p = await SharedPreferences.getInstance();
      if (key == null || key.isEmpty) {
        await p.remove(_lastPagePrefKey);
      } else {
        await p.setString(_lastPagePrefKey, key);
      }
    } catch (_) {}
  }

  List<FinancePage> get _allowedPages =>
      financePages.where((p) => Api.canSee(p.key)).toList();

  @override
  void initState() {
    super.initState();
    final branches = Api.branches;
    if (Api.isSuperFinance) {
      _branch = branches.isNotEmpty ? (branches.first['branchCode'] ?? 'ALL').toString().toUpperCase() : 'ALL';
    } else {
      _branch = (Api.branchCode ?? (branches.isNotEmpty ? (branches.first['branchCode'] ?? '') : '')).toString().toUpperCase();
    }
    final pages = _allowedPages;
    if (pages.isNotEmpty) {
      final preferred = pages.where((p) => p.key == 'monthly_payments');
      final first = preferred.isNotEmpty ? preferred.first : pages.first;
      _selectedKey = first.key;
      _openSections.add(first.section);
    }
    _restoreLastPage();
  }

  FinancePage? get _selectedPage {
    final key = _selectedKey;
    if (key == null) return null;
    for (final p in financePages) {
      if (p.key == key) return p;
    }
    return null;
  }

  void _selectPage(FinancePage page) {
    if (_selectedKey == page.key) {
      Navigator.of(context).maybePop();
      return;
    }
    if (_selectedKey != null) _pageHistory.add(_selectedKey!);
    _pageChosenByUser = true;
    setState(() {
      _selectedKey = page.key;
      _openSections.add(page.section);
    });
    _saveLastPage(page.key);
    Navigator.of(context).maybePop();
  }

  Future<void> _handleSystemBack() async {
    // 1) Close the drawer first if it is open.
    if (_scaffoldKey.currentState?.isDrawerOpen == true) {
      _scaffoldKey.currentState?.closeDrawer();
      return;
    }
    // 2) Let the current native page close its own detail view (e.g. Class detail).
    if (await AppBack.invoke()) return;
    if (!mounted) return;
    // 3) Go back to the previously viewed page.
    if (_pageHistory.isNotEmpty) {
      final previous = _pageHistory.removeLast();
      _pageChosenByUser = true;
      setState(() {
        _selectedKey = previous;
        final p = pageByKey(previous);
        if (p != null) _openSections.add(p.section);
      });
      _saveLastPage(previous);
      return;
    }
    // 4) Any other page goes back to Monthly Payments when available.
    if (_selectedKey != null && _selectedKey != 'monthly_payments' && Api.canSee('monthly_payments')) {
      _pageChosenByUser = true;
      setState(() {
        _selectedKey = 'monthly_payments';
        _openSections.add('Finance');
      });
      _saveLastPage('monthly_payments');
      return;
    }
    // 5) On the root page, require a second press to exit so accidental back
    // presses do not close the app.
    final now = DateTime.now();
    if (_lastBackAt != null && now.difference(_lastBackAt!) < const Duration(seconds: 2)) {
      await SystemNavigator.pop();
      return;
    }
    _lastBackAt = now;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: T('Press back again to exit'), duration: Duration(seconds: 2)),
      );
    }
  }

  Future<void> _pickBranch() async {
    if (!Api.isSuperFinance) return;
    final branches = Api.branches;
    final options = <Map<String, String>>[
      {'code': 'ALL', 'name': 'All Branches'},
      ...branches.map((b) => {
            'code': (b['branchCode'] ?? '').toString().toUpperCase(),
            'name': (b['branchName'] ?? b['branchCode'] ?? '').toString(),
          }),
    ];
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.card(widget.dark),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(width: 38, height: 4, decoration: BoxDecoration(color: AppColors.line(widget.dark), borderRadius: BorderRadius.circular(99))),
            const SizedBox(height: 10),
            T('Select branch', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.text(widget.dark))),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: options.map((o) {
                  final selected = o['code'] == _branch;
                  return ListTile(
                    dense: true,
                    onTap: () => Navigator.of(ctx).pop(o['code']),
                    leading: Icon(o['code'] == 'ALL' ? Icons.apartment_rounded : Icons.school_rounded, color: selected ? AppColors.primary : AppColors.muted(widget.dark)),
                    title: T(o['name']!, style: TextStyle(fontWeight: selected ? FontWeight.w800 : FontWeight.w500, color: selected ? AppColors.primary : AppColors.text(widget.dark))),
                    subtitle: o['code'] == 'ALL' ? null : T(o['code']!, style: TextStyle(fontSize: 11, color: AppColors.muted(widget.dark))),
                    trailing: selected ? Icon(Icons.check_circle_rounded, color: AppColors.primary) : null,
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked != null && picked != _branch) {
      setState(() => _branch = picked);
      _restoreLastPage(force: true);
    }
  }

  Future<void> _openAccounts() async {
    Navigator.of(context).maybePop();
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => FinanceAccountsPage(dark: widget.dark)),
    );
  }

  Future<void> _openSettings() async {
    Navigator.of(context).maybePop();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          backgroundColor: AppColors.scaffold(widget.dark),
          appBar: AppBar(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            title: T('Settings', style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          body: const AccountSettingsNative(key: ValueKey('settings-page-pushed')),
        ),
      ),
    );
  }

  Future<void> _confirmLogout() async {
    Navigator.of(context).maybePop();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const T('Logout?'),
        content: const T('Do you want to logout from this account?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const T('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const T('Logout')),
        ],
      ),
    );
    if (ok == true) await widget.onLogout();
  }

  String get _branchLabel {
    if (_branch == 'ALL') return 'All Branches';
    for (final b in Api.branches) {
      if ((b['branchCode'] ?? '').toString().toUpperCase() == _branch) {
        return (b['branchName'] ?? _branch).toString();
      }
    }
    return _branch.isEmpty ? '-' : _branch;
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final card = AppColors.card(dark);
    final line = AppColors.line(dark);
    final pages = _allowedPages;
    final selectedKey = _selectedKey;
    final selected = _selectedPage;
    final canManage = Api.isSuperFinance;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleSystemBack();
      },
      child: Scaffold(
      key: _scaffoldKey,
      backgroundColor: AppColors.scaffold(dark),
      drawer: Drawer(
        backgroundColor: AppColors.scaffold(dark),
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 46, 16, 18),
              decoration: BoxDecoration(gradient: AppColors.gradient),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                        child: Image.asset(logoSchool, fit: BoxFit.contain),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            T(appTitle, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w900)),
                            T('$appSchoolLine · Finance', style: const TextStyle(color: Color(0xFFDDEAF0), fontSize: 11)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  T(Api.fullName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 3),
                  T('@${Api.username} · ${Api.isSuperFinance ? 'Super Finance' : 'Finance'}', style: const TextStyle(color: Color(0xFFDDEAF0), fontSize: 11.5)),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(20)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.account_tree_rounded, size: 13, color: Colors.white),
                        const SizedBox(width: 5),
                        T(Api.isSuperFinance ? 'All pages · $_branchLabel' : '$_branchLabel · ${pages.length} pages', style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: pages.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: T('No pages have been granted to this account yet. Please contact Super Finance.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 13)),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 20),
                      children: [
                        if (canManage) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                            child: T('ADMINISTRATION', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: muted, letterSpacing: 0.8)),
                          ),
                          _drawerTile(
                            icon: Icons.manage_accounts_rounded,
                            label: 'Finance Accounts & Access',
                            selected: false,
                            color: AppColors.accent,
                            textColor: text,
                            onTap: _openAccounts,
                          ),
                          const Divider(height: 16),
                        ],
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextButton.icon(
                                  onPressed: () => setState(() => _openSections.addAll(pages.map((p) => p.section))),
                                  style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4), minimumSize: const Size(0, 30), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                                  icon: const Icon(Icons.unfold_more_rounded, size: 15),
                                  label: const T('Expand all', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700)),
                                ),
                              ),
                              Expanded(
                                child: TextButton.icon(
                                  onPressed: () => setState(_openSections.clear),
                                  style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4), minimumSize: const Size(0, 30), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                                  icon: const Icon(Icons.unfold_less_rounded, size: 15),
                                  label: const T('Collapse all', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700)),
                                ),
                              ),
                            ],
                          ),
                        ),
                        ..._buildDrawerPages(pages, selectedKey, dark),
                      ],
                    ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
              decoration: BoxDecoration(color: card, border: Border(top: BorderSide(color: line))),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: widget.onToggleDark,
                      icon: Icon(dark ? Icons.light_mode_rounded : Icons.dark_mode_rounded, size: 17),
                      label: T(dark ? 'Light' : 'Dark', style: const TextStyle(fontSize: 12)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _confirmLogout,
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB91C1C), foregroundColor: Colors.white),
                      icon: const Icon(Icons.logout_rounded, size: 17),
                      label: const T('Logout', style: TextStyle(fontSize: 12)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Container(
              decoration: BoxDecoration(gradient: AppColors.gradient),
              padding: const EdgeInsets.fromLTRB(4, 4, 8, 8),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                    icon: const Icon(Icons.menu_rounded, color: Colors.white),
                    tooltip: tr('All pages'),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T(appTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
                        T(
                          selected?.label ?? 'Finance',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xFFDDEAF0), fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  if (Api.isSuperFinance)
                    InkWell(
                      onTap: _pickBranch,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(10)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.account_tree_rounded, color: Colors.white, size: 14),
                            const SizedBox(width: 4),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 95),
                              child: T(_branch.isEmpty ? 'Branch' : _branch, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
                            ),
                            const Icon(Icons.expand_more_rounded, color: Colors.white, size: 17),
                          ],
                        ),
                      ),
                    ),
                  IconButton(
                    onPressed: selected == null ? null : () => setState(() => _refreshTick++),
                    icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                    tooltip: tr('Refresh page'),
                  ),
                  IconButton(
                    onPressed: _openSettings,
                    icon: const Icon(Icons.settings_rounded, color: Colors.white),
                    tooltip: tr('Settings'),
                  ),
                  if (Api.isSuperFinance)
                    IconButton(
                      onPressed: _openAccounts,
                      icon: const Icon(Icons.manage_accounts_rounded, color: Colors.white),
                      tooltip: tr('Finance accounts'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: selected == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.lock_outline_rounded, size: 46, color: muted),
                            const SizedBox(height: 10),
                            T('No pages available', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: text)),
                            const SizedBox(height: 6),
                            T('Your finance account does not have page access yet. Please contact Super Finance.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: muted)),
                            const SizedBox(height: 14),
                            FilledButton(onPressed: _confirmLogout, child: const T('Logout')),
                          ],
                        ),
                      ),
                    )
                  : buildNativeFinancePage(selected.key, _branch, dark, _refreshTick, onPickBranch: _pickBranch),
            ),
          ],
        ),
      ),
      ),
    );
  }

  List<Widget> _buildDrawerPages(List<FinancePage> pages, String? selectedKey, bool dark) {
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final children = <Widget>[];
    final sections = <String, List<FinancePage>>{};
    for (final page in pages) {
      sections.putIfAbsent(page.section, () => []).add(page);
    }
    for (final entry in sections.entries) {
      final section = entry.key;
      final sectionPages = entry.value;
      final open = _openSections.contains(section);
      final hasSelected = sectionPages.any((p) => p.key == selectedKey);
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(2, 5, 2, 2),
        child: Material(
          color: open ? AppColors.primary.withValues(alpha: 0.08) : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          child: InkWell(
            borderRadius: BorderRadius.circular(11),
            onTap: () => setState(() {
              if (open) {
                _openSections.remove(section);
              } else {
                _openSections.add(section);
              }
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: T(
                      section.toUpperCase(),
                      style: TextStyle(fontSize: 10.6, fontWeight: FontWeight.w900, color: hasSelected ? AppColors.primary : muted, letterSpacing: 0.7),
                    ),
                  ),
                  if (hasSelected && !open) ...[
                    Container(width: 6, height: 6, margin: const EdgeInsets.only(right: 6), decoration: BoxDecoration(color: AppColors.primary, shape: BoxShape.circle)),
                  ],
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(color: AppColors.line(dark), borderRadius: BorderRadius.circular(9)),
                    child: T('${sectionPages.length}', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: muted)),
                  ),
                  const SizedBox(width: 4),
                  Icon(open ? Icons.expand_more_rounded : Icons.chevron_right_rounded, size: 19, color: hasSelected ? AppColors.primary : muted),
                ],
              ),
            ),
          ),
        ),
      ));
      if (open) {
        children.addAll(sectionPages.map((page) => _drawerTile(
              icon: page.icon,
              label: page.label,
              selected: selectedKey == page.key,
              color: AppColors.primary,
              textColor: text,
              onTap: () => _selectPage(page),
            )));
      }
    }
    return children;
  }

  Widget _drawerTile({
    required IconData icon,
    required String label,
    required bool selected,
    required Color color,
    required Color textColor,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: selected ? color.withValues(alpha: 0.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
            child: Row(
              children: [
                Icon(icon, size: 19, color: selected ? color : textColor.withValues(alpha: 0.72)),
                const SizedBox(width: 11),
                Expanded(
                  child: T(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.2, fontWeight: selected ? FontWeight.w800 : FontWeight.w500, color: selected ? color : textColor),
                  ),
                ),
                if (selected) Icon(Icons.chevron_right_rounded, size: 18, color: color),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
