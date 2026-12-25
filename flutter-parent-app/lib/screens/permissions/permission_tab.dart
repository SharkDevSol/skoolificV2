import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_provider.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/services/api_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/ethiopian_picker.dart';
import '../../widgets/app_widgets.dart';

/// Parent permission request page: choose ward, one or more Ethiopian dates
/// (past, today or future), write a reason and send it to the class teacher.
class PermissionRequestTab extends StatefulWidget {
  const PermissionRequestTab({super.key});

  @override
  State<PermissionRequestTab> createState() => _PermissionRequestTabState();
}

class _PermissionRequestTabState extends State<PermissionRequestTab> {
  final _reason = TextEditingController();
  final Set<String> _days = {};
  String? _student;
  bool _sending = false;
  bool _loadingHistory = true;
  List<Map<String, dynamic>> _history = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  Future<void> _init() async {
    final prov = Provider.of<AppProvider>(context, listen: false);
    _student = prov.selectedWard?.studentName ??
        (prov.wards.isNotEmpty ? prov.wards.first.studentName : null);
    await _loadHistory();
  }

  Future<void> _loadHistory() async {
    final prov = Provider.of<AppProvider>(context, listen: false);
    final username = prov.user?.username ?? '';
    if (username.isEmpty) {
      if (mounted) setState(() => _loadingHistory = false);
      return;
    }
    final list = await ApiService().myPermissionRequests(username);
    if (!mounted) return;
    setState(() {
      _history = list;
      _loadingHistory = false;
    });
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _addDay() async {
    final picked = await showEthiopianDatePicker(context, initialDate: DateTime.now());
    if (picked == null) return;
    final key = picked.toIso8601String().substring(0, 10);
    setState(() => _days.add(key));
  }

  Future<void> _send() async {
    final prov = Provider.of<AppProvider>(context, listen: false);
    final username = prov.user?.username ?? '';
    final ward = prov.wards.firstWhere(
      (w) => w.studentName == _student,
      orElse: () => prov.wards.first,
    );
    if (username.isEmpty) {
      _snack(tr(context, 'permission_need_login'));
      return;
    }
    if (prov.wards.isEmpty) {
      _snack(tr(context, 'no_students'));
      return;
    }
    if (_days.isEmpty) {
      _snack(tr(context, 'permission_select_day'));
      return;
    }
    if (_reason.text.trim().isEmpty) {
      _snack(tr(context, 'permission_reason_required'));
      return;
    }
    setState(() => _sending = true);
    try {
      await ApiService().sendPermissionRequest(
        guardianUsername: username,
        studentName: ward.studentName,
        className: ward.className ?? '',
        schoolId: ward.schoolId,
        days: _days.toList()..sort(),
        reason: _reason.text.trim(),
        phone: prov.user?.phone,
      );
      if (!mounted) return;
      _snack(tr(context, 'permission_sent'));
      setState(() {
        _days.clear();
        _reason.clear();
      });
      await _loadHistory();
    } catch (e) {
      if (mounted) _snack(e.toString().replaceFirst('ApiException: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prov = Provider.of<AppProvider>(context);
    final wards = prov.wards;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final card = isDark ? const Color(0xFF1E1E1E) : Colors.white;
    final text = isDark ? Colors.white : Colors.black87;

    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
        title: Text(tr(context, 'permission_request')),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
      ),
      body: RefreshIndicator(
        onRefresh: _loadHistory,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 110),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: card,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(context, 'permission_new_request'),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: text,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    tr(context, 'student'),
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 4),
                  if (wards.isEmpty)
                    Text(
                      tr(context, 'no_students'),
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    )
                  else
                    DropdownButtonFormField<String>(
                      value: _student,
                      isExpanded: true,
                      decoration: const InputDecoration(isDense: true),
                      items: wards
                          .map((w) => DropdownMenuItem(
                                value: w.studentName,
                                child: Text(
                                  '${w.studentName}${w.className == null ? '' : ' · ${w.className}'}',
                                ),
                              ))
                          .toList(),
                      onChanged: (v) => setState(() => _student = v),
                    ),
                  const SizedBox(height: 14),
                  Text(
                    tr(context, 'permission_days'),
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final d in (_days.toList()..sort()))
                        Chip(
                          label: Text(ethFormatLong(DateTime.parse(d))),
                          onDeleted: () => setState(() => _days.remove(d)),
                          deleteIcon: const Icon(Icons.close, size: 16),
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.add, size: 16),
                        label: Text(tr(context, 'permission_add_day')),
                        onPressed: _addDay,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tr(context, 'permission_past_note'),
                    style: const TextStyle(fontSize: 10, color: Colors.grey),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _reason,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: tr(context, 'permission_reason'),
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton.icon(
                      onPressed: _sending ? null : _send,
                      icon: _sending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.send_rounded, size: 18),
                      label: Text(
                        _sending
                            ? tr(context, 'permission_sending')
                            : tr(context, 'permission_send'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Text(
              tr(context, 'permission_history'),
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: text),
            ),
            const SizedBox(height: 8),
            if (_loadingHistory)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else if (_history.isEmpty)
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: card,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  tr(context, 'permission_no_history'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              )
            else
              for (final r in _history) _historyCard(r, card, text),
          ],
        ),
      ),
    ),
    );
  }

  Widget _historyCard(Map<String, dynamic> r, Color card, Color text) {
    final status = '${r['status'] ?? 'pending'}';
    final color = status == 'approved'
        ? AppColors.success
        : status == 'rejected'
            ? AppColors.danger
            : AppColors.warning;
    final days = (r['days'] as List?) ?? const [];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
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
                  '${r['student_name'] ?? ''} · ${r['class_name'] ?? ''}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: text,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  status.toUpperCase(),
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            days
                .map((d) => ethFormatLong(
                    DateTime.tryParse('${d['request_date'] ?? ''}')))
                .join(', '),
            style: const TextStyle(fontSize: 10.5, color: Colors.grey),
          ),
          if ('${r['reason'] ?? ''}'.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('${r['reason']}', style: TextStyle(fontSize: 12, color: text)),
          ],
        ],
      ),
    );
  }
}
