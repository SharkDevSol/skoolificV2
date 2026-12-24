import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/app_provider.dart';
import '../../widgets/app_widgets.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/services/api_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/ethiopian_date.dart';

/// Class teacher permission review page.
/// Shows only requests for the classes this teacher is assigned to.
class PermissionsTab extends StatefulWidget {
  const PermissionsTab({super.key});

  @override
  State<PermissionsTab> createState() => _PermissionsTabState();
}

class _PermissionsTabState extends State<PermissionsTab> {
  bool _loading = true;
  final Set<int> _busy = {};
  List<Map<String, dynamic>> _requests = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  String get _teacherName {
    final prov = Provider.of<AppProvider>(context, listen: false);
    final name = prov.profile?.name;
    if (name != null && name.isNotEmpty) return name;
    return prov.user?.name ?? '';
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    final list = await ApiService().getPermissionRequests(_teacherName);
    if (!mounted) return;
    setState(() {
      _requests = list;
      _loading = false;
    });
  }

  String _date(String? raw) {
    final d = DateTime.tryParse('${raw ?? ''}');
    if (d == null) return '${raw ?? ''}';
    return EthiopianDate.fromGregorian(d).label;
  }

  Future<void> _call(String phone) async {
    final cleaned = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (cleaned.isEmpty) {
      _snack(tr(context, 'no_phone_number'));
      return;
    }
    try {
      final ok = await launchUrl(Uri.parse('tel:$cleaned'),
          mode: LaunchMode.externalApplication);
      if (!ok) _snack(tr(context, 'call_failed'));
    } catch (_) {
      _snack(tr(context, 'call_failed'));
    }
  }

  Future<void> _decide(Map<String, dynamic> r, bool approve) async {
    final id = int.tryParse('${r['id']}') ?? 0;
    if (id == 0) return;
    setState(() => _busy.add(id));
    final api = ApiService();
    final ok = approve
        ? await api.approvePermission(id, _teacherName)
        : await api.rejectPermission(id, _teacherName);
    if (!mounted) return;
    setState(() => _busy.remove(id));
    if (ok) {
      _snack(tr(context,
          approve ? 'permission_approved_msg' : 'permission_rejected_msg'));
      await _load();
    } else {
      _snack(tr(context, 'permission_action_failed'));
    }
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  List<Widget> _buildChildren(BuildContext context, List pending, List done, Color card, Color text, bool loading) {
    if (loading) {
      return [
        const Padding(
          padding: EdgeInsets.all(30),
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      ];
    }

    final children = <Widget>[];

    if (pending.isEmpty) {
      children.add(_emptyCard(card, tr(context, 'no_pending_permissions')));
    } else {
      for (final r in pending) {
        children.add(_requestCard(r, card, text, true));
      }
    }

    if (done.isNotEmpty) {
      children.add(const SizedBox(height: 12));
      children.add(
        Text(
          tr(context, 'permission_history'),
          style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: text),
        ),
      );
      children.add(const SizedBox(height: 8));
      for (final r in done) {
        children.add(_requestCard(r, card, text, false));
      }
    }

    return children;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final card = isDark ? const Color(0xFF1E1E1E) : Colors.white;
    final text = isDark ? Colors.white : Colors.black87;
    final pending = _requests.where((r) => r['status'] == 'pending').toList();
    final done = _requests.where((r) => r['status'] != 'pending').toList();

    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(tr(context, 'permission_requests')),
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
        ),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 110),
            children: _buildChildren(context, pending, done, card, text, _loading),
          ),
        ),
      ),
    );
  }

  Widget _emptyCard(Color card, String text) {
    return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: card,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12, color: Colors.grey),
        ),
      );
  }

  Widget _requestCard(
      Map<String, dynamic> r, Color card, Color text, bool pending) {
    final days = (r['days'] as List?) ?? const [];
    final status = '${r['status'] ?? 'pending'}';
    final color = status == 'approved'
        ? AppColors.success
        : status == 'rejected'
            ? AppColors.danger
            : AppColors.warning;
    final phone = '${r['guardian_phone'] ?? ''}';
    final busy = _busy.contains(int.tryParse('${r['id']}') ?? 0);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${r['student_name'] ?? ''}',
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: text),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  status.toUpperCase(),
                  style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: color),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '${r['class_name'] ?? ''} · ${r['guardian_username'] ?? ''}',
            style: const TextStyle(fontSize: 10.5, color: Colors.grey),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final d in days)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    _date('${d['request_date'] ?? ''}'),
                    style: const TextStyle(
                        fontSize: 9.5, fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${r['reason'] ?? ''}',
            style: TextStyle(fontSize: 12, color: text),
          ),
          if ((r['reviewed_by'] ?? '').toString().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '${tr(context, 'permission_reviewed_by')}: ${r['reviewed_by']}',
              style: const TextStyle(fontSize: 9.5, color: Colors.grey),
            ),
          ],
          if (pending) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : () => _call(phone),
                    icon: const Icon(Icons.call_rounded, size: 17),
                    label: Text(tr(context, 'call')),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: busy ? null : () => _decide(r, true),
                    style: FilledButton.styleFrom(
                        backgroundColor: AppColors.success),
                    icon: busy
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.check_rounded, size: 17),
                    label: Text(tr(context, 'approve')),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: busy ? null : () => _decide(r, false),
                    style: FilledButton.styleFrom(
                        backgroundColor: AppColors.danger),
                    icon: const Icon(Icons.close_rounded, size: 17),
                    label: Text(tr(context, 'reject')),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}