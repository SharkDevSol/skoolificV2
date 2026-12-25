import 'package:flutter/material.dart';
import 'theme.dart';
import 'l10n.dart';

// ---------------------------------------------------------------------------
// Formatting + safe JSON helpers
// ---------------------------------------------------------------------------
String fmtNum(dynamic v) {
  if (v == null) return '0';
  final n = v is num ? v : num.tryParse(v.toString());
  if (n == null) return v.toString();
  final neg = n < 0;
  final parts = n.abs().toStringAsFixed(n == n.roundToDouble() ? 0 : 2).split('.');
  final s = parts[0];
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return '${neg ? '-' : ''}${b.toString()}${parts.length > 1 ? '.${parts[1]}' : ''}';
}

double toNum(dynamic v) {
  if (v is num) return v.toDouble();
  return double.tryParse(v?.toString() ?? '') ?? 0;
}

int toInt(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '') ?? fallback;
}

String prettyKey(String k) {
  final s = k
      .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .replaceAll('_', ' ');
  return s.isEmpty ? k : '${s[0].toUpperCase()}${s.substring(1)}';
}

String dateOnly(dynamic v) => (v ?? '').toString().split('T').first;

Map<String, dynamic> asMap(dynamic v) {
  if (v is Map) return Map<String, dynamic>.from(v);
  return <String, dynamic>{};
}

List<Map<String, dynamic>> asListOfMaps(dynamic v) {
  if (v is List) return v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  return <Map<String, dynamic>>[];
}

dynamic extractData(dynamic body) {
  if (body is Map) {
    final m = Map<String, dynamic>.from(body);
    if (m.containsKey('data')) {
      final d = m['data'];
      if (d != null) return d;
    }
    return m;
  }
  return body;
}

/// Finds the first list of objects inside a response body, even when nested
/// several levels deep (e.g. { success, data: { entries: [...] } }).
List<Map<String, dynamic>> extractList(dynamic body, {List<String>? preferKeys}) {
  if (body is List) return asListOfMaps(body);
  if (body is! Map) return [];
  final map = Map<String, dynamic>.from(body);
  final keys = <String>[...?preferKeys, 'data', 'entries', 'items', 'rows', 'records', 'payments', 'students', 'staff', 'guardians', 'budgets', 'expenses', 'suppliers', 'movements', 'purchaseOrders', 'assets', 'assignments', 'maintenance', 'disposals', 'leaveRecords', 'history', 'accounts', 'feeStructures', 'structures', 'results'];
  for (final k in keys) {
    final v = map[k];
    if (v is List) {
      if (v.isEmpty) return [];
      final list = asListOfMaps(v);
      if (list.isNotEmpty) return list;
    }
  }
  for (final k in keys) {
    final v = map[k];
    if (v is Map) {
      final nested = extractList(v, preferKeys: preferKeys);
      if (nested.isNotEmpty) return nested;
    }
  }
  return [];
}

/// True when a body is a successful envelope with an explicit empty list, i.e.
/// there is genuinely no data (not an error and not a single record).
bool hasExplicitEmptyList(dynamic body) {
  if (body is List) return body.isEmpty;
  if (body is Map) {
    for (final v in body.values) {
      if (v is List && v.isEmpty) return true;
      if (v is Map && hasExplicitEmptyList(v)) return true;
    }
  }
  return false;
}

String errorText(dynamic res, [String fallback = 'Something went wrong']) {
  final status = res.status as int? ?? 0;
  if (status == 0) return 'Connection error. Check your internet connection and try again.';
  final msg = res.errorMessage;
  if (msg != null && msg.trim().isNotEmpty) return msg;
  if (status == 401 || status == 403) return 'Your session expired or you do not have permission. Please login again.';
  if (status == 404) return 'This module is not enabled on the server yet.';
  if (status == 503) return 'Branch database is temporarily unavailable. Please try another branch or retry.';
  return '$fallback (HTTP $status)';
}

// ---------------------------------------------------------------------------
// Shared native widgets
// ---------------------------------------------------------------------------
class PageCard extends StatelessWidget {
  const PageCard({super.key, required this.child, this.padding = const EdgeInsets.all(15), this.margin = const EdgeInsets.only(bottom: 12)});
  final Widget child;
  final EdgeInsets padding;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.card(dark),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.line(dark)),
        boxShadow: [BoxShadow(color: dark ? const Color(0x44000000) : const Color(0x100F172A), blurRadius: 18, offset: const Offset(0, 7))],
      ),
      child: child,
    );
  }
}

class NativePageHeader extends StatelessWidget {
  const NativePageHeader({super.key, required this.title, required this.subtitle, required this.icon, this.trailing});
  final String title;
  final String subtitle;
  final IconData icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(gradient: AppColors.gradient, borderRadius: BorderRadius.circular(20)),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(14)),
            child: Icon(icon, color: Colors.white, size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                T(title, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900)),
                const SizedBox(height: 3),
                T(subtitle, style: TextStyle(color: Colors.white.withValues(alpha: 0.86), fontSize: 12, height: 1.3)),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

class StatPill extends StatelessWidget {
  const StatPill({super.key, required this.label, required this.value, this.color, this.sub, this.onTap});
  final String label;
  final String value;
  final Color? color;
  final String? sub;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final c = color ?? AppColors.primary;
    final card = Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: AppColors.card(dark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line(dark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          T(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: AppColors.muted(dark), fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: T(value, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: c))),
          if (sub != null) ...[
            const SizedBox(height: 2),
            T(sub!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: AppColors.muted(dark))),
          ],
        ],
      ),
    );
    if (onTap == null) return card;
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(16), child: card);
  }
}

class LoadingState extends StatelessWidget {
  const LoadingState({super.key, this.message = 'Loading...'});
  final String message;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(34),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: AppColors.primary),
            const SizedBox(height: 12),
            T(message, style: TextStyle(color: AppColors.muted(dark), fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.title, this.subtitle = 'Pull down to refresh', this.icon = Icons.inbox_rounded});
  final String title;
  final String subtitle;
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final muted = AppColors.muted(dark);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 46, color: muted),
            const SizedBox(height: 10),
            T(title, textAlign: TextAlign.center, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: AppColors.text(dark))),
            const SizedBox(height: 5),
            T(subtitle, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: muted)),
          ],
        ),
      ),
    );
  }
}

class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          Icon(Icons.cloud_off_rounded, size: 44, color: AppColors.muted(dark)),
          const SizedBox(height: 8),
          T(message, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: AppColors.muted(dark))),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded, size: 18), label: const T('Retry')),
        ],
      ),
    );
  }
}

class BranchChip extends StatelessWidget {
  const BranchChip({super.key, required this.label, this.color});
  final String label;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final c = color ?? AppColors.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: T(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: dark ? Colors.white : c)),
    );
  }
}

Widget miniStat(String label, String value, Color valueColor, Color muted) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        T(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: muted)),
        const SizedBox(height: 2),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: T(value, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: valueColor))),
      ],
    );

class InfoBanner extends StatelessWidget {
  const InfoBanner({super.key, required this.text, this.icon = Icons.info_outline_rounded, this.color});
  final String text;
  final IconData icon;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final c = color ?? AppColors.primary;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(13), border: Border.all(color: c.withValues(alpha: 0.22))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 19, color: c),
          const SizedBox(width: 9),
          Expanded(child: T(text, style: TextStyle(fontSize: 12, height: 1.4, color: AppColors.text(dark), fontWeight: FontWeight.w500))),
        ],
      ),
    );
  }
}

class KeyValueCard extends StatelessWidget {
  const KeyValueCard({super.key, required this.data, this.title, this.maxRows = 20, this.labels});
  final Map<String, dynamic> data;
  final String? title;
  final int maxRows;
  final Map<String, String>? labels;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final entries = data.entries.where((e) => e.value != null && (e.value is num || e.value is String || e.value is bool)).toList();
    if (entries.isEmpty) return const EmptyState(title: 'No data available', icon: Icons.inbox_rounded);
    return PageCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            T(title!, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: AppColors.text(dark))),
            const SizedBox(height: 6),
          ],
          ...entries.take(maxRows).map((e) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: T(labels?[e.key] ?? prettyKey(e.key), style: TextStyle(fontSize: 12, color: AppColors.muted(dark)))),
                    const SizedBox(width: 10),
                    Flexible(child: T(e.value is num ? fmtNum(e.value) : e.value.toString(), textAlign: TextAlign.right, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.text(dark)))),
                  ],
                ),
              )),
        ],
      ),
    );
  }
}

class NativeRecordCard extends StatelessWidget {
  const NativeRecordCard({super.key, required this.item, this.titleKeys, this.maxFields = 6, this.trailing});
  final Map<String, dynamic> item;
  final List<String>? titleKeys;
  final int maxFields;
  final Widget? trailing;

  static const defaultTitleKeys = [
    'studentName', 'student_name', 'name', 'full_name', 'fullName', 'item_name', 'itemName',
    'asset_name', 'assetName', 'assetTag', 'supplier_name', 'supplierName', 'title', 'description',
    'receiptNumber', 'receipt_number', 'invoiceNumber', 'expenseNumber', 'budgetNumber', 'code',
    'username', 'staff_name', 'teacher_name', 'entry_type', 'type', 'template_key', 'category',
  ];

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    String? title;
    for (final k in (titleKeys ?? defaultTitleKeys)) {
      final v = item[k];
      if (v != null && v.toString().trim().isNotEmpty) {
        title = v.toString();
        break;
      }
    }
    if (title == null) {
      for (final v in item.values) {
        if (v != null && v is! Map && v is! List && v.toString().trim().isNotEmpty && v.toString() != 'null') {
          title = v.toString();
          break;
        }
      }
    }
    title ??= 'Record';
    final entries = item.entries
        .where((e) => e.value != null && e.value is! Map && e.value is! List && e.value.toString() != 'null' && e.value.toString() != title && !e.key.startsWith('__'))
        .take(maxFields)
        .toList();
    return PageCard(
      padding: const EdgeInsets.all(13),
      margin: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                T(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: text)),
                if (entries.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 7,
                    runSpacing: 6,
                    children: entries.map((e) {
                      final v = e.value is num ? fmtNum(e.value) : e.value.toString();
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(9)),
                        child: T('${prettyKey(e.key)}: $v', style: TextStyle(fontSize: 10.5, color: muted, fontWeight: FontWeight.w600)),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

void showSnack(BuildContext context, String message, {bool error = false}) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: T(message),
    backgroundColor: error ? const Color(0xFFB91C1C) : const Color(0xFF107C41),
    behavior: SnackBarBehavior.floating,
  ));
}
