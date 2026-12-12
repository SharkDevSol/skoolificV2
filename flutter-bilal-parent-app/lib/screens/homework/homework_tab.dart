import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_provider.dart';
import '../../core/services/api_service.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/app_widgets.dart';

String _date(Object? value) {
  final raw = '${value ?? ''}'.trim();
  if (raw.isEmpty || raw == 'null') return '';
  final d = DateTime.tryParse(raw);
  if (d == null) return raw;
  return '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/${d.year}';
}

class HomeworkTab extends StatefulWidget {
  const HomeworkTab({super.key});

  @override
  State<HomeworkTab> createState() => _HomeworkTabState();
}

class _HomeworkTabState extends State<HomeworkTab> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];
  int? _submitting;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final app = Provider.of<AppProvider>(context, listen: false);
    if (app.user == null || app.user!.username.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiService().guardianHomework(app.user!.username);
      final data = res['data'] is Map ? res['data'] as Map : res;
      final list = (data['homework'] as List?) ?? [];
      if (!mounted) return;
      setState(() {
        _items = list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _submit(Map<String, dynamic> item) async {
    final app = Provider.of<AppProvider>(context, listen: false);
    if (app.user == null) return;
    final id = int.tryParse('${item['id']}');
    final schoolId = '${item['schoolId'] ?? item['school_id'] ?? ''}'.trim();
    if (id == null || schoolId.isEmpty) return;
    final due = DateTime.tryParse('${item['due_date'] ?? ''}');
    final late = due != null && DateTime.now().isAfter(DateTime(due.year, due.month, due.day, 23, 59));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Submit homework?'),
        content: Text(
          late
              ? 'The deadline has passed. Submitting now will be marked late. Continue?'
              : 'Confirm that the student has completed this homework.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Submit')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _submitting = id);
    try {
      await ApiService().submitHomework(
        username: app.user!.username,
        homeworkId: id,
        schoolId: schoolId,
        studentName: '${item['ward'] ?? item['student_name'] ?? ''}',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Homework submitted to the teacher')),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _submitting = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: GradientBackground(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(Icons.menu_book_rounded, color: AppColors.primary),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Homework',
                              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                          Text('Track homework and teacher feedback',
                              style: TextStyle(
                                  fontSize: 11,
                                  color: isDark ? Colors.white60 : AppColors.textMuted)),
                        ],
                      ),
                    ),
                    IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
                  ],
                ),
              ),
              Expanded(
                child: _loading
                    ? const Center(child: AppLoadingIndicator())
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: _error != null
                            ? ListView(
                                padding: const EdgeInsets.all(24),
                                children: [
                                  AppCard(
                                    child: Column(
                                      children: [
                                        const Icon(Icons.error_outline, color: AppColors.danger),
                                        const SizedBox(height: 8),
                                        Text(_error!, textAlign: TextAlign.center),
                                        TextButton(onPressed: _load, child: const Text('Try again')),
                                      ],
                                    ),
                                  ),
                                ],
                              )
                            : _items.isEmpty
                                ? ListView(
                                    padding: const EdgeInsets.all(24),
                                    children: const [
                                      SizedBox(height: 40),
                                      EmptyState(
                                        icon: Icons.menu_book_outlined,
                                        message: 'No homework for your students yet.',
                                      ),
                                    ],
                                  )
                                : ListView.builder(
                                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                                    itemCount: _items.length,
                                    itemBuilder: (_, i) => _card(_items[i], isDark),
                                  ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card(Map<String, dynamic> item, bool isDark) {
    final status = '${item['status'] ?? 'assigned'}'.toLowerCase();
    final graded = status == 'graded';
    final rejected = status == 'rejected';
    final submitted = status != 'assigned' && status != 'rejected' || status == 'rejected';
    final checked = status == 'checked' || graded;
    final approved = status == 'approved' || checked || graded;
    final score = item['score'] == null ? null : double.tryParse('${item['score']}');
    final maxScore = double.tryParse('${item['max_score'] ?? 0}') ?? 0;
    final note = '${item['teacher_note'] ?? ''}'.trim();
    final feedback = '${item['feedback'] ?? ''}'.trim();
    final ward = '${item['ward'] ?? ''}'.trim();
    final subject = '${item['subject_name'] ?? ''}'.trim();
    final start = _date(item['start_date'] ?? item['homework_date']);
    final due = _date(item['due_date']);
    final late = item['is_late'] == true;

    Color statusColor = AppColors.warning;
    String statusLabel = 'Not submitted';
    if (status == 'submitted') { statusColor = AppColors.info; statusLabel = 'Submitted'; }
    if (status == 'approved') { statusColor = AppColors.success; statusLabel = 'Approved'; }
    if (rejected) { statusColor = AppColors.danger; statusLabel = 'Rejected'; }
    if (status == 'checked') { statusColor = AppColors.success; statusLabel = 'Checked'; }
    if (graded) { statusColor = AppColors.success; statusLabel = 'Graded'; }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${item['title'] ?? 'Homework'}',
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 2),
                      Text(
                        [ward, subject, '${item['class_name'] ?? ''}']
                            .where((e) => e.trim().isNotEmpty)
                            .join(' · '),
                        style: const TextStyle(fontSize: 10, color: AppColors.textMuted),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(statusLabel,
                      style: TextStyle(
                          fontSize: 9, fontWeight: FontWeight.w900, color: statusColor)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Teacher: ${item['teacher_name'] ?? ''}',
              style: const TextStyle(fontSize: 10, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 8),
            _steps(submitted: submitted, approved: approved, checked: checked, graded: graded),
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.event_outlined, size: 14, color: AppColors.textMuted),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                      'Start: ${start.isEmpty ? '-' : start} · Due: ${due.isEmpty ? 'No deadline' : due}',
                      style: TextStyle(
                          fontSize: 10,
                          color: late ? AppColors.danger : AppColors.textSecondary,
                          fontWeight: late ? FontWeight.w700 : FontWeight.w500)),
                ),
                if (late) ...[
                  const SizedBox(width: 6),
                  const Text('LATE',
                      style: TextStyle(
                          fontSize: 9, fontWeight: FontWeight.w900, color: AppColors.danger)),
                ],
              ],
            ),
            if (rejected && note.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.dangerSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text('Teacher note: $note',
                    style: const TextStyle(fontSize: 11, color: AppColors.danger)),
              ),
            ],
            if (graded) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.success.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Score: ${score == null ? '-' : score.toStringAsFixed(0)} / ${maxScore.toStringAsFixed(0)}',
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w900, color: AppColors.success),
                    ),
                    if (feedback.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text('Feedback: $feedback',
                            style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                      ),
                  ],
                ),
              ),
            ],
            if (status == 'assigned' || rejected) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _submitting == int.tryParse('${item['id']}')
                      ? null
                      : () => _submit(item),
                  icon: _submitting == int.tryParse('${item['id']}')
                      ? const SizedBox(
                          width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.check_circle_outline, size: 18),
                  label: Text(rejected ? 'Submit again' : 'Mark as completed'),
                  style: FilledButton.styleFrom(backgroundColor: AppColors.success),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _steps({
    required bool submitted,
    required bool approved,
    required bool checked,
    required bool graded,
  }) {
    Widget step(String label, bool done, IconData icon) {
      final color = done ? AppColors.success : AppColors.textMuted;
      return Expanded(
        child: Column(
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: done ? AppColors.success.withValues(alpha: 0.14) : AppColors.textMuted.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(done ? Icons.check : icon, size: 15, color: color),
            ),
            const SizedBox(height: 3),
            Text(label,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 8.5, fontWeight: FontWeight.w700, color: color)),
          ],
        ),
      );
    }

    return Row(
      children: [
        step('Time', true, Icons.schedule),
        step('Submitted', submitted, Icons.upload_file),
        step('Checked', checked && approved, Icons.fact_check_outlined),
        step('Graded', graded, Icons.grade_outlined),
      ],
    );
  }
}
