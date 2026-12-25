import 'package:flutter/material.dart';
import 'api.dart';
import 'native_common.dart';
import 'theme.dart';
import 'l10n.dart';

const _green = Color(0xFF107C41);
const _red = Color(0xFFD64545);
const _orange = Color(0xFFD97706);
const _blue = Color(0xFF2563EB);

// ===========================================================================
// Inventory Dashboard
// ===========================================================================
class InventoryDashboardNative extends StatefulWidget {
  const InventoryDashboardNative({super.key, required this.branch});
  final String branch;
  @override
  State<InventoryDashboardNative> createState() => _InventoryDashboardNativeState();
}

class _InventoryDashboardNativeState extends State<InventoryDashboardNative> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _stats = {};
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    Map<String, dynamic> stats = {};
    bool statsOk = false;
    String? hint;
    for (final ep in ['/inventory/stats', '/reports/inventory/summary']) {
      final res = await Api.getBranchJson(ep, widget.branch, params: {'branchCode': widget.branch});
      if (!mounted) return;
      if (res.status == 200) {
        final d = extractData(res.body);
        stats = d is Map ? Map<String, dynamic>.from(d) : {};
        statsOk = true;
        break;
      } else if (res.status == 404) {
        hint = 'Inventory stats endpoint is not enabled on this server yet.';
      }
    }
    final itemsRes = await Api.getBranchJson('/inventory/items', widget.branch, params: {'branchCode': widget.branch});
    if (!mounted) return;
    final items = itemsRes.status == 200 ? extractList(itemsRes.body, preferKeys: const ['data', 'items']) : <Map<String, dynamic>>[];
    setState(() {
      _stats = stats;
      _items = items;
      _loading = false;
      _error = statsOk ? null : (hint ?? errorText(itemsRes, 'Could not load inventory dashboard'));
    });
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? const LoadingState(message: 'Loading inventory dashboard...')
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
              children: [
                NativePageHeader(title: 'Inventory Dashboard', subtitle: 'Branch: ${widget.branch} · Stock value, items and movements', icon: Icons.inventory_2_rounded),
                if (_error != null) InfoBanner(text: _error!, icon: Icons.info_outline_rounded, color: _orange),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: 1.55,
                  children: [
                    StatPill(label: 'Total Items', value: fmtNum(_stats['totalItems'] ?? _items.length), color: AppColors.primary),
                    StatPill(label: 'Low Stock', value: fmtNum(_stats['lowStock']), color: _orange),
                    StatPill(label: 'Out of Stock', value: fmtNum(_stats['outOfStock']), color: _red),
                    StatPill(label: 'Total Value', value: fmtNum(_stats['totalValue']), color: _green, sub: 'Birr'),
                  ],
                ),
                const SizedBox(height: 12),
                const InfoBanner(text: 'Inventory modules (items, purchase orders, stock movements, suppliers and reports) are available from the Inventory menu. Some inventory models are still being completed on the server, so pages may be empty until stock data is added.'),
                PageCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      T('Recent Items', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text)),
                      const SizedBox(height: 8),
                      if (_items.isEmpty)
                        T('No inventory items found for this branch.', style: TextStyle(fontSize: 12, color: muted))
                      else
                        ..._items.take(8).map((i) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  Expanded(child: T((i['itemName'] ?? i['name'] ?? 'Item').toString(), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: text))),
                                  T('Qty ${fmtNum(i['quantity'] ?? i['currentStock'] ?? 0)}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.primary)),
                                ],
                              ),
                            )),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

// ===========================================================================
// Generic inventory list (handles not-enabled endpoints gracefully)
// ===========================================================================
class InventoryListNative extends StatefulWidget {
  const InventoryListNative({super.key, required this.branch, required this.endpoint, required this.title, required this.subtitle, required this.icon});
  final String branch;
  final String endpoint;
  final String title;
  final String subtitle;
  final IconData icon;
  @override
  State<InventoryListNative> createState() => _InventoryListNativeState();
}

class _InventoryListNativeState extends State<InventoryListNative> {
  bool _loading = true;
  String? _error;
  bool _notEnabled = false;
  List<Map<String, dynamic>> _items = [];
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; _notEnabled = false; });
    final res = await Api.getBranchJson(widget.endpoint, widget.branch, params: {'branchCode': widget.branch});
    if (!mounted) return;
    if (res.status == 200) {
      setState(() {
        _items = extractList(res.body, preferKeys: const ['data', 'items', 'suppliers', 'movements', 'purchaseOrders']);
        _loading = false;
      });
    } else if (res.status == 404) {
      setState(() { _notEnabled = true; _loading = false; });
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not load ${widget.title}'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final q = _search.trim().toLowerCase();
    final filtered = q.isEmpty ? _items : _items.where((item) => item.values.any((v) => v != null && v is! Map && v is! List && v.toString().toLowerCase().contains(q))).toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: widget.title, subtitle: 'Branch: ${widget.branch} · ${widget.subtitle}', icon: widget.icon),
          if (_loading)
            const PageCard(child: LoadingState())
          else if (_notEnabled)
            const PageCard(child: EmptyState(title: 'Module not enabled yet', subtitle: 'This inventory endpoint is not configured on the server yet. No data is available.', icon: Icons.inventory_2_rounded))
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else ...[
            if (_items.isNotEmpty) ...[
              TextField(onChanged: (v) => setState(() => _search = v), decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('Search ${widget.title.toLowerCase()}...'))),
              const SizedBox(height: 10),
              Row(children: [T('${filtered.length} record${filtered.length == 1 ? '' : 's'}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: muted))]),
              const SizedBox(height: 8),
            ],
            if (filtered.isEmpty)
              PageCard(child: EmptyState(title: 'No ${widget.title.toLowerCase()} found', subtitle: 'No records for this branch yet', icon: widget.icon))
            else
              ...filtered.take(120).map((item) => NativeRecordCard(item: item)),
          ],
        ],
      ),
    );
  }
}

// ===========================================================================
// Inventory Reports
// ===========================================================================
class InventoryReportsNative extends StatefulWidget {
  const InventoryReportsNative({super.key, required this.branch});
  final String branch;
  @override
  State<InventoryReportsNative> createState() => _InventoryReportsNativeState();
}

class _InventoryReportsNativeState extends State<InventoryReportsNative> {
  static const reports = [
    ['stock-summary', 'Stock Summary'],
    ['low-stock', 'Low Stock Report'],
    ['stock-valuation', 'Stock Valuation'],
    ['movement-history', 'Movement History'],
    ['purchase-analysis', 'Purchase Analysis'],
    ['supplier-performance', 'Supplier Performance'],
  ];
  String _selected = 'stock-summary';
  bool _loading = true;
  bool _notEnabled = false;
  String? _error;
  dynamic _data;
  List<Map<String, dynamic>> _rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; _notEnabled = false; _data = null; _rows = []; });
    final now = DateTime.now();
    final res = await Api.getBranchJson('/inventory/reports/$_selected', widget.branch, params: {
      'startDate': '${now.year}-${now.month.toString().padLeft(2, '0')}-01',
      'endDate': '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}',
    });
    if (!mounted) return;
    if (res.status == 200) {
      final d = extractData(res.body);
      setState(() {
        _data = d;
        _rows = extractList(d);
        _loading = false;
      });
    } else if (res.status == 404) {
      setState(() { _notEnabled = true; _loading = false; });
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not generate report'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final rawMap = _data is Map ? Map<String, dynamic>.from(_data as Map) : <String, dynamic>{};
    final mapData = rawMap.entries.any((e) => e.value != null && e.value is! Map && e.value is! List) ? rawMap : <String, dynamic>{};
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Inventory Reports', subtitle: 'Branch: ${widget.branch} · Stock, valuation, movement and supplier reports', icon: Icons.analytics_rounded),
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
          const SizedBox(height: 10),
          if (_loading)
            const PageCard(child: LoadingState(message: 'Generating report...'))
          else if (_notEnabled)
            const PageCard(child: EmptyState(title: 'Inventory reports not enabled yet', subtitle: 'This report endpoint is not configured on the server yet.', icon: Icons.analytics_rounded))
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else ...[
            if (mapData.isNotEmpty) KeyValueCard(data: mapData, title: 'Report summary'),
            const SizedBox(height: 8),
            if (_rows.isEmpty)
              const PageCard(child: EmptyState(title: 'No report data', subtitle: 'No inventory records for this branch yet', icon: Icons.analytics_rounded))
            else
              ..._rows.map((r) => NativeRecordCard(item: r)),
          ],
        ],
      ),
    );
  }
}

// ===========================================================================
// Assets Dashboard
// ===========================================================================
class AssetsDashboardNative extends StatefulWidget {
  const AssetsDashboardNative({super.key, required this.branch});
  final String branch;
  @override
  State<AssetsDashboardNative> createState() => _AssetsDashboardNativeState();
}

class _AssetsDashboardNativeState extends State<AssetsDashboardNative> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _stats = {};
  List<Map<String, dynamic>> _assets = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final results = await Future.wait([
      Api.getBranchJson('/assets/stats', widget.branch),
      Api.getBranchJson('/assets', widget.branch),
    ]);
    if (!mounted) return;
    if (results[0].status == 200) {
      final d = extractData(results[0].body);
      setState(() {
        _stats = d is Map ? Map<String, dynamic>.from(d) : {};
        _assets = results[1].status == 200 ? extractList(results[1].body) : [];
        _loading = false;
      });
    } else {
      setState(() { _loading = false; _error = errorText(results[0], 'Could not load asset dashboard'); });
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
          ? const LoadingState(message: 'Loading asset dashboard...')
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
              children: [
                NativePageHeader(title: 'Asset Dashboard', subtitle: 'Branch: ${widget.branch} · Fixed asset portfolio overview', icon: Icons.apartment_rounded),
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
                      StatPill(label: 'Total Assets', value: fmtNum(_stats['totalAssets']), color: AppColors.primary, sub: 'Not disposed'),
                      StatPill(label: 'Active Assets', value: fmtNum(_stats['activeAssets']), color: _green),
                      StatPill(label: 'Maintenance Due', value: fmtNum(_stats['maintenanceDue']), color: _orange, sub: 'Scheduled / in progress'),
                      StatPill(label: 'Total Value', value: fmtNum(_stats['totalValue']), color: _blue, sub: 'Birr'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  PageCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        T('Registered Assets', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text)),
                        const SizedBox(height: 8),
                        if (_assets.isEmpty)
                          T('No assets registered for this branch yet. Add assets from the web Asset Registry page.', style: TextStyle(fontSize: 12, color: muted))
                        else
                          ..._assets.take(10).map((a) => Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  children: [
                                    Expanded(child: T('${a['name'] ?? 'Asset'}${(a['assetTag'] ?? '').toString().isNotEmpty ? ' · ${a['assetTag']}' : ''}', style: TextStyle(fontSize: 12.3, fontWeight: FontWeight.w700, color: text))),
                                    T('${fmtNum(a['currentValue'] ?? a['purchaseCost'])} Birr', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppColors.primary)),
                                  ],
                                ),
                              )),
                      ],
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

// ===========================================================================
// Generic asset list page (registry, assignments, maintenance, depreciation, disposal)
// ===========================================================================
class AssetsListNative extends StatefulWidget {
  const AssetsListNative({super.key, required this.branch, required this.endpoint, required this.title, required this.subtitle, required this.icon, this.emptyTitle = 'No records yet', this.emptySubtitle = 'No data for this branch yet'});
  final String branch;
  final String endpoint;
  final String title;
  final String subtitle;
  final IconData icon;
  final String emptyTitle;
  final String emptySubtitle;
  @override
  State<AssetsListNative> createState() => _AssetsListNativeState();
}

class _AssetsListNativeState extends State<AssetsListNative> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final res = await Api.getBranchJson(widget.endpoint, widget.branch);
    if (!mounted) return;
    if (res.status == 200) {
      setState(() {
        _items = extractList(res.body, preferKeys: const ['data', 'assets', 'assignments', 'maintenance', 'disposals']);
        _loading = false;
      });
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not load ${widget.title}'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final q = _search.trim().toLowerCase();
    final filtered = q.isEmpty ? _items : _items.where((item) => item.values.any((v) => v != null && v is! Map && v is! List && v.toString().toLowerCase().contains(q))).toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: widget.title, subtitle: 'Branch: ${widget.branch} · ${widget.subtitle}', icon: widget.icon),
          if (_loading)
            const PageCard(child: LoadingState())
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else ...[
            if (_items.isNotEmpty) ...[
              TextField(onChanged: (v) => setState(() => _search = v), decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('Search ${widget.title.toLowerCase()}...'))),
              const SizedBox(height: 10),
              T('${filtered.length} record${filtered.length == 1 ? '' : 's'}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: muted)),
              const SizedBox(height: 8),
            ],
            if (filtered.isEmpty)
              PageCard(child: EmptyState(title: widget.emptyTitle, subtitle: widget.emptySubtitle, icon: widget.icon))
            else
              ...filtered.map((item) => NativeRecordCard(item: item)),
          ],
        ],
      ),
    );
  }
}

// ===========================================================================
// Asset Reports
// ===========================================================================
class AssetsReportsNative extends StatefulWidget {
  const AssetsReportsNative({super.key, required this.branch});
  final String branch;
  @override
  State<AssetsReportsNative> createState() => _AssetsReportsNativeState();
}

class _AssetsReportsNativeState extends State<AssetsReportsNative> {
  static const reports = [
    ['asset-summary', 'Asset Summary'],
    ['depreciation-schedule', 'Depreciation Schedule'],
    ['maintenance-history', 'Maintenance History'],
    ['asset-utilization', 'Asset Utilization'],
    ['disposal-report', 'Disposal Report'],
    ['warranty-expiry', 'Warranty Expiry'],
  ];
  String _selected = 'asset-summary';
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _summary = {};
  List<Map<String, dynamic>> _rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; _rows = []; _summary = {}; });
    final now = DateTime.now();
    final res = await Api.getBranchJson('/assets/reports/$_selected', widget.branch, params: {
      'startDate': '${now.year}-01-01',
      'endDate': '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}',
    });
    if (!mounted) return;
    if (res.status == 200) {
      final d = extractData(res.body);
      final map = d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
      final list = extractList(d);
      final hasScalar = map.entries.any((e) => e.value != null && e.value is! Map && e.value is! List);
      setState(() {
        _summary = hasScalar ? map : <String, dynamic>{};
        _rows = list;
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
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Asset Reports', subtitle: 'Branch: ${widget.branch} · Asset valuation, depreciation, maintenance and disposal reports', icon: Icons.insert_chart_rounded),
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
          const SizedBox(height: 10),
          if (_loading)
            const PageCard(child: LoadingState(message: 'Generating report...'))
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else ...[
            if (_summary.isNotEmpty) KeyValueCard(data: _summary, title: 'Summary'),
            const SizedBox(height: 8),
            if (_rows.isEmpty)
              const PageCard(child: EmptyState(title: 'No report data', subtitle: 'No assets registered for this branch yet', icon: Icons.insert_chart_rounded))
            else
              ..._rows.map((r) => NativeRecordCard(item: r)),
          ],
        ],
      ),
    );
  }
}
