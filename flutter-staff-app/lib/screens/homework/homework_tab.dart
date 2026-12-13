import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../app/app_provider.dart';
import '../../core/services/api_service.dart';
import '../../core/services/smart_service.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/page_header.dart';

String _dateOnly(Object? value) {
  final raw = '${value ?? ''}'.trim();
  if (raw.isEmpty || raw == 'null') return '';
  final date = DateTime.tryParse(raw);
  if (date == null) return raw;
  return '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

String _initial(Object? value) {
  final text = '${value ?? ''}'.trim();
  return text.isEmpty ? '?' : text.substring(0, 1).toUpperCase();
}

double _asDouble(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse('${value ?? ''}') ?? 0;
}

int _asInt(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse('${value ?? ''}') ?? 0;
}

/// Homework module: create a homework for a class/subject, then play it to
/// enter each student's score, with full history and grade bands.
class HomeworkTab extends StatefulWidget {
  const HomeworkTab({super.key});

  @override
  State<HomeworkTab> createState() => _HomeworkTabState();
}

class _HomeworkTabState extends State<HomeworkTab> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;

  String get _teacherName {
    final prov = Provider.of<AppProvider>(context, listen: false);
    return (prov.profile?.name.isNotEmpty == true ? prov.profile!.name : null) ??
        prov.user?.name ??
        '';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await SmartService.homeworkList(_teacherName);
      if (!mounted) return;
      setState(() {
        _items = items;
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

  Future<void> _openCreate() async {
    final prov = Provider.of<AppProvider>(context, listen: false);
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => HomeworkCreateScreen(
          teacherName: _teacherName,
          assignments: prov.markAssignments,
        ),
      ),
    );
    if (created == true) _load();
  }

  Future<void> _openHomework(Map<String, dynamic> item) async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => HomeworkPlayScreen(
          homework: item,
          teacherName: _teacherName,
        ),
      ),
    );
    // Always refresh: scores may have changed even when the page is closed
    // with the header back button (which does not send a result).
    _load();
  }

  Future<void> _delete(Map<String, dynamic> item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete homework?'),
        content: Text(
            'Remove "${item['title']}" and every score saved for it? This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style:
                ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await SmartService.deleteHomework((item['id'] as num).toInt());
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            const PageHeader(title: 'Homework', icon: Icons.menu_book_rounded),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Create, play and track homework scores',
                      style: TextStyle(
                          fontSize: 11,
                          color: isDark
                              ? AppColors.textMuted
                              : AppColors.textSecondary),
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: _openCreate,
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('New'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: AppLoadingIndicator())
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: _body(),
                    ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _openCreate,
        backgroundColor: AppColors.primary,
        child: const Icon(Icons.add, color: Colors.white),
      ),
    );
  }

  Widget _body() {
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 60),
          AppCard(
            color: AppColors.dangerSoft,
            child: Column(
              children: [
                const Icon(Icons.error_outline, color: AppColors.danger),
                const SizedBox(height: 8),
                Text(_error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.danger)),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: _load,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Try again'),
                ),
              ],
            ),
          ),
        ],
      );
    }
    if (_items.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: const [
          SizedBox(height: 60),
          EmptyState(
            icon: Icons.menu_book_outlined,
            message:
                'No homework yet.\nTap New to create the first homework for your class.',
          ),
        ],
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
      itemCount: _items.length,
      itemBuilder: (context, index) => _card(_items[index]),
    );
  }

  Widget _card(Map<String, dynamic> item) {
    final maxScore = _asDouble(item['max_score']);
    final count = _asInt(item['score_count']);
    final date = _dateOnly(item['homework_date']);
    final due = _dateOnly(item['due_date']);
    final submitted = _asInt(item['submitted_count']);
    final rejected = _asInt(item['rejected_count']);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        onTap: () => _openHomework(item),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: AppColors.primarySoft,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.assignment_outlined,
                  color: AppColors.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${item['title']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 3),
                  Text(
                    '${item['class_name']} · ${item['subject_name']} · $date'
                    '${due.isEmpty ? '' : ' · Due $due'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 10, color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      _pill('Max ${maxScore.toStringAsFixed(0)}',
                          AppColors.primary),
                      _pill('$count graded',
                          count > 0 ? AppColors.success : AppColors.textMuted),
                      if (submitted > 0)
                        _pill('$submitted submitted', AppColors.info),
                      if (rejected > 0)
                        _pill('$rejected rejected', AppColors.danger),
                    ],
                  ),
                ],
              ),
            ),
            Column(
              children: [
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline,
                      size: 18, color: AppColors.textMuted),
                  onPressed: () => _delete(item),
                ),
                const Icon(Icons.play_circle_fill,
                    color: AppColors.primary, size: 26),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 9, fontWeight: FontWeight.w800, color: color)),
      );
}

/// ---------------------------------------------------------------- create form

class HomeworkCreateScreen extends StatefulWidget {
  final String teacherName;
  final List<TeacherAssignment> assignments;
  const HomeworkCreateScreen({
    super.key,
    required this.teacherName,
    required this.assignments,
  });

  @override
  State<HomeworkCreateScreen> createState() => _HomeworkCreateScreenState();
}

class _HomeworkCreateScreenState extends State<HomeworkCreateScreen> {
  final _title = TextEditingController();
  final _maxScore = TextEditingController(text: '10');
  String? _className;
  String? _subjectName;
  DateTime _date = DateTime.now();
  DateTime _startDate = DateTime.now();
  DateTime _dueDate = DateTime.now().add(const Duration(days: 7));
  bool _startNow = true;
  bool _saveToMarkList = false;
  int _markTerm = 1;
  String? _markComponent;
  List<Map<String, dynamic>> _markComponents = [];
  bool _markLoading = false;
  String? _imageBase64;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final classes = _classes;
    if (classes.isNotEmpty) _className = classes.first;
    _fixSubject();
  }

  @override
  void dispose() {
    _title.dispose();
    _maxScore.dispose();
    super.dispose();
  }

  List<String> get _classes {
    final set = <String>{};
    for (final a in widget.assignments) {
      if (a.className.trim().isNotEmpty) set.add(a.className);
    }
    final list = set.toList()..sort();
    return list;
  }

  List<String> get _subjects {
    final set = <String>{};
    for (final a in widget.assignments) {
      if (a.className == _className && a.subjectName.trim().isNotEmpty) {
        set.add(a.subjectName);
      }
    }
    final list = set.toList()..sort();
    return list;
  }

  void _fixSubject() {
    final subjects = _subjects;
    if (subjects.isEmpty) {
      _subjectName = null;
    } else if (!subjects.contains(_subjectName)) {
      _subjectName = subjects.first;
    }
  }

  String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _pickStartDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => _startDate = picked);
  }

  Future<void> _pickDueDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueDate.isBefore(_startDate) ? _startDate : _dueDate,
      firstDate: _startDate,
      lastDate: DateTime.now().add(const Duration(days: 730)),
    );
    if (picked != null) setState(() => _dueDate = picked);
  }

  Future<void> _loadMarkComponents() async {
    if (_className == null || _subjectName == null) return;
    setState(() => _markLoading = true);
    try {
      final list = await SmartService.markComponents(
        className: _className!,
        subjectName: _subjectName!,
        termNumber: _markTerm,
      );
      if (!mounted) return;
      setState(() {
        _markComponents = list;
        final names = list.map((c) => '${c['name'] ?? ''}').toList();
        if (_markComponent == null || !names.contains(_markComponent)) {
          _markComponent = names.isNotEmpty ? names.first : null;
        }
        _markLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _markLoading = false);
    }
  }

  Future<void> _pickImage() async {
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1400,
        imageQuality: 60,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > 2500 * 1024) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Image is too large. Choose a smaller image.')));
        return;
      }
      setState(() => _imageBase64 = base64Encode(bytes));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not pick image: $e')));
    }
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    final max = int.tryParse(_maxScore.text.trim());
    if (widget.assignments.isEmpty) {
      _snack('You have no subject assignments yet.');
      return;
    }
    if (_className == null || _subjectName == null) {
      _snack('Select a class and subject.');
      return;
    }
    if (title.isEmpty) {
      _snack('Enter a short title.');
      return;
    }
    if (max == null || max < 1 || max > 50) {
      _snack('Max score must be between 1 and 50.');
      return;
    }
    if (_saveToMarkList && _markComponent == null) {
      _snack('Select the mark-list component to save this homework to.');
      return;
    }
    setState(() => _saving = true);
    try {
      await SmartService.createHomework(
        teacherName: widget.teacherName,
        className: _className!,
        subjectName: _subjectName!,
        title: title,
        maxScore: max,
        image: _imageBase64,
        date: _ymd(_date),
        startDate: _ymd(_startNow ? DateTime.now() : _startDate),
        dueDate: _ymd(_dueDate),
        startMode: _startNow ? 'auto' : 'fixed',
        saveToMarkList: _saveToMarkList,
        markListTerm: _saveToMarkList ? _markTerm : null,
        markListComponent: _saveToMarkList ? _markComponent : null,
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _snack(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _dateField({
    required String label,
    required DateTime date,
    required VoidCallback? onTap,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.textSecondary)),
        const SizedBox(height: 6),
        GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(8),
              color: onTap == null ? AppColors.primarySoft : null,
            ),
            child: Row(
              children: [
                const Icon(Icons.event, size: 16, color: AppColors.primary),
                const SizedBox(width: 8),
                Text(_ymd(date),
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final subjects = _subjects;
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            const PageHeader(title: 'New Homework', icon: Icons.add_task),
            Expanded(
              child: widget.assignments.isEmpty
                  ? const EmptyState(
                      icon: Icons.assignment_outlined,
                      message:
                          'No subject assignments yet.\nAsk the admin to assign you a subject and class first.',
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      children: [
                        AppCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Class',
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textSecondary)),
                              const SizedBox(height: 6),
                              DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  isExpanded: true,
                                  value: _className,
                                  items: _classes
                                      .map((c) => DropdownMenuItem(
                                          value: c, child: Text(c)))
                                      .toList(),
                                  onChanged: (value) {
                                    setState(() {
                                      _className = value;
                                      _markComponent = null;
                                      _markComponents = [];
                                      _fixSubject();
                                    });
                                    if (_saveToMarkList) _loadMarkComponents();
                                  },
                                ),
                              ),
                              const SizedBox(height: 12),
                              const Text('Subject',
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textSecondary)),
                              const SizedBox(height: 6),
                              DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  isExpanded: true,
                                  value: _subjectName,
                                  hint: const Text('Select subject'),
                                  items: subjects
                                      .map((s) => DropdownMenuItem(
                                          value: s, child: Text(s)))
                                      .toList(),
                                  onChanged: (value) {
                                    setState(() {
                                      _subjectName = value;
                                      _markComponent = null;
                                      _markComponents = [];
                                    });
                                    if (_saveToMarkList) _loadMarkComponents();
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        AppCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Short title',
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textSecondary)),
                              const SizedBox(height: 6),
                              TextField(
                                controller: _title,
                                textCapitalization:
                                    TextCapitalization.sentences,
                                decoration: const InputDecoration(
                                  hintText: 'e.g. Page 24 exercise',
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text('Max score (1 - 50)',
                                            style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color:
                                                    AppColors.textSecondary)),
                                        const SizedBox(height: 6),
                                        TextField(
                                          controller: _maxScore,
                                          keyboardType: TextInputType.number,
                                          decoration: const InputDecoration(
                                              isDense: true),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Start immediately',
                                    style: TextStyle(
                                        fontSize: 12, fontWeight: FontWeight.w700)),
                                subtitle: const Text(
                                    'Turn off to choose a fixed start date',
                                    style: TextStyle(fontSize: 9.5)),
                                value: _startNow,
                                onChanged: (v) => setState(() => _startNow = v),
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    child: _dateField(
                                      label: 'Start date',
                                      date: _startNow ? DateTime.now() : _startDate,
                                      onTap: _startNow ? null : _pickStartDate,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _dateField(
                                      label: 'Due date',
                                      date: _dueDate,
                                      onTap: _pickDueDate,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              CheckboxListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                value: _saveToMarkList,
                                onChanged: (v) {
                                  setState(() => _saveToMarkList = v == true);
                                  if (_saveToMarkList) _loadMarkComponents();
                                },
                                title: const Text('Save to mark list',
                                    style: TextStyle(
                                        fontSize: 12, fontWeight: FontWeight.w700)),
                                subtitle: const Text(
                                    'Add this homework score to a mark-list component',
                                    style: TextStyle(fontSize: 9.5)),
                              ),
                              if (_saveToMarkList) ...[
                                Row(
                                  children: [
                                    Expanded(
                                      child: DropdownButtonFormField<int>(
                                        value: _markTerm,
                                        isExpanded: true,
                                        decoration: const InputDecoration(
                                            labelText: 'Term', isDense: true),
                                        items: List<int>.generate(4, (i) => i + 1)
                                            .map((t) => DropdownMenuItem(
                                                value: t, child: Text('Term $t')))
                                            .toList(),
                                        onChanged: (v) {
                                          setState(() {
                                            _markTerm = v ?? _markTerm;
                                            _markComponent = null;
                                          });
                                          _loadMarkComponents();
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: _markLoading
                                          ? const Center(
                                              child: SizedBox(
                                                  width: 18,
                                                  height: 18,
                                                  child: CircularProgressIndicator(
                                                      strokeWidth: 2)))
                                          : DropdownButtonFormField<String>(
                                              value: _markComponent,
                                              isExpanded: true,
                                              decoration: const InputDecoration(
                                                  labelText: 'Component',
                                                  isDense: true),
                                              items: _markComponents
                                                  .map((c) => DropdownMenuItem(
                                                      value: '${c['name'] ?? ''}',
                                                      child: Text(
                                                          '${c['name'] ?? ''} (${c['percentage'] ?? 0}%)')))
                                                  .toList(),
                                              onChanged: (v) =>
                                                  setState(() => _markComponent = v),
                                            ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        AppCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Homework image (optional)',
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textSecondary)),
                              const SizedBox(height: 8),
                              if (_imageBase64 != null)
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: Image.memory(
                                    base64Decode(_imageBase64!),
                                    height: 160,
                                    width: double.infinity,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: _pickImage,
                                    icon: const Icon(Icons.photo_library,
                                        size: 16),
                                    label: Text(_imageBase64 == null
                                        ? 'Choose image'
                                        : 'Change image'),
                                  ),
                                  if (_imageBase64 != null) ...[
                                    const SizedBox(width: 8),
                                    TextButton(
                                      onPressed: () =>
                                          setState(() => _imageBase64 = null),
                                      child: const Text('Remove'),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        PrimaryButton(
                          label: 'Save homework',
                          loading: _saving,
                          onPressed: _save,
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

/// ------------------------------------------------------------------ play view

class HomeworkPlayScreen extends StatefulWidget {
  final Map<String, dynamic> homework;
  final String teacherName;
  const HomeworkPlayScreen({
    super.key,
    required this.homework,
    required this.teacherName,
  });

  @override
  State<HomeworkPlayScreen> createState() => _HomeworkPlayScreenState();
}

class _HomeworkPlayScreenState extends State<HomeworkPlayScreen> {
  Map<String, dynamic>? _detail;
  List<Map<String, dynamic>> _students = [];
  bool _loading = true;
  String? _error;
  bool _changed = false;

  int get _homeworkId => (widget.homework['id'] as num).toInt();
  String get _className => '${widget.homework['class_name'] ?? ''}';
  double get _maxScore =>
      _asDouble(_detail?['max_score'] ?? widget.homework['max_score']);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        SmartService.homeworkDetail(_homeworkId),
        ApiService().getClassStudents(_className),
      ]);
      if (!mounted) return;
      setState(() {
        _detail = results[0] as Map<String, dynamic>;
        _students = (results[1] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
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

  Map<String, Map<String, dynamic>> get _scoresByStudent {
    final map = <String, Map<String, dynamic>>{};
    final scores = (_detail?['scores'] as List?) ?? [];
    for (final raw in scores) {
      final score = Map<String, dynamic>.from(raw as Map);
      map['id:${score['school_id']}'] = score;
      map['name:${'${score['student_name']}'.trim().toLowerCase()}'] = score;
    }
    return map;
  }

  Map<String, dynamic>? _scoreFor(Map<String, dynamic> student) {
    final id = '${student['school_id'] ?? student['student_id'] ?? ''}';
    final name = '${student['student_name'] ?? student['name'] ?? ''}'.trim().toLowerCase();
    final byStudent = _scoresByStudent;
    return byStudent['id:$id'] ?? byStudent['name:$name'];
  }

  Map<String, dynamic>? _submissionFor(Map<String, dynamic> student) {
    final id = '${student['school_id'] ?? student['student_id'] ?? ''}'.trim();
    final name = '${student['student_name'] ?? student['name'] ?? ''}'.trim().toLowerCase();
    final list = (_detail?['submissions'] as List?) ?? [];
    for (final raw in list) {
      final s = Map<String, dynamic>.from(raw as Map);
      if ('${s['school_id'] ?? ''}'.trim() == id) return s;
      if ('${s['student_name'] ?? ''}'.trim().toLowerCase() == name) return s;
    }
    return null;
  }

  Future<void> _submissionAction(
    Map<String, dynamic> student,
    String action, {
    String? note,
    num? score,
    String? feedback,
  }) async {
    final schoolId = '${student['school_id'] ?? student['student_id'] ?? ''}'.trim();
    try {
      if (action == 'complete') {
        await SmartService.completeSubmissionByTeacher(_homeworkId, schoolId);
      } else if (action == 'approve') {
        await SmartService.approveSubmission(_homeworkId, schoolId, note: note);
      } else if (action == 'reject') {
        await SmartService.rejectSubmission(_homeworkId, schoolId, note ?? '');
      } else if (action == 'check') {
        await SmartService.checkSubmission(_homeworkId, schoolId);
      } else if (action == 'grade') {
        await SmartService.gradeSubmission(
          _homeworkId,
          schoolId,
          score: score ?? 0,
          feedback: feedback,
        );
      }
      if (!mounted) return;
      _changed = true;
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  Future<void> _approve(Map<String, dynamic> student) async {
    await _submissionAction(student, 'approve');
  }

  Future<void> _reject(Map<String, dynamic> student) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reject ${student['student_name'] ?? student['name']}'),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'Write a note for the parent (required)',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () {
              if (ctrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Reject'),
          ),
        ],
      ),
    );
    if (ok == true) await _submissionAction(student, 'reject', note: ctrl.text.trim());
  }

  Future<void> _grade(Map<String, dynamic> student) async {
    final score = TextEditingController();
    final feedback = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Grade ${student['student_name'] ?? student['name']}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: score,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(hintText: 'Score out of ${_maxScore.toStringAsFixed(0)}'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: feedback,
              maxLines: 3,
              decoration: const InputDecoration(hintText: 'Feedback for the parent'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final value = double.tryParse(score.text.trim());
              if (value == null || value < 0 || value > _maxScore) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Save grade'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _submissionAction(
        student,
        'grade',
        score: double.tryParse(score.text.trim()),
        feedback: feedback.text.trim(),
      );
    }
  }

  String _gradeFor(double score) {
    if (_maxScore <= 0) return '';
    final percentage = (score / _maxScore) * 100;
    if (percentage >= 85) return 'Very Good';
    if (percentage >= 75) return 'Good';
    if (percentage >= 60) return 'Not Bad';
    if (percentage > 0) return 'Poor';
    return 'Call parent';
  }

  Color _gradeColor(String grade, double score) {
    switch (grade) {
      case 'Very Good':
        return AppColors.success;
      case 'Good':
        return const Color(0xFF2E9E5B);
      case 'Not Bad':
        return AppColors.warning;
      case 'Poor':
        return AppColors.danger;
      case 'Call parent':
        return const Color(0xFFB00020);
      default:
        return AppColors.textMuted;
    }
  }

  Future<void> _openScore(Map<String, dynamic> student) async {
    final existing = _scoreFor(student);
    final controller = TextEditingController(
        text: existing != null
            ? '${_asDouble(existing['score'])}'
            : '');
    DateTime date = existing != null
        ? (DateTime.tryParse('${existing['score_date']}') ?? DateTime.now())
        : DateTime.now();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          String _ymd(DateTime d) =>
              '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
          return AlertDialog(
            title: Text('${student['student_name'] ?? student['name']}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Score out of ${_maxScore.toStringAsFixed(0)}',
                    style: const TextStyle(
                        fontSize: 11, color: AppColors.textSecondary)),
                const SizedBox(height: 8),
                TextField(
                  controller: controller,
                  keyboardType: const TextInputType.numberWithOptions(
                      decimal: true),
                  autofocus: true,
                  decoration: const InputDecoration(hintText: '0'),
                ),
                const SizedBox(height: 12),
                GestureDetector(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: date,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (picked != null) {
                      setDialogState(() => date = picked);
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 11),
                    decoration: BoxDecoration(
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.event,
                            size: 16, color: AppColors.primary),
                        const SizedBox(width: 8),
                        Text(_ymd(date),
                            style: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700)),
                        const Spacer(),
                        const Text('Tap to change',
                            style: TextStyle(
                                fontSize: 9, color: AppColors.textMuted)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  final value = double.tryParse(controller.text.trim());
                  if (value == null || value < 0 || value > _maxScore) {
                    ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                        content: Text(
                            'Enter a score between 0 and ${_maxScore.toStringAsFixed(0)}')));
                    return;
                  }
                  try {
                    await SmartService.saveScore(
                      homeworkId: _homeworkId,
                      schoolId:
                          '${student['school_id'] ?? student['student_id'] ?? student['student_name']}',
                      studentName:
                          '${student['student_name'] ?? student['name'] ?? ''}',
                      score: value,
                      date: _ymd(date),
                    );
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  } catch (e) {
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                          content: Text(e
                              .toString()
                              .replaceFirst('Exception: ', ''))));
                    }
                  }
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );

    if (saved == true) {
      _changed = true;
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        Navigator.pop(context, _changed);
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
          child: Column(
            children: [
              PageHeader(
                title: '${widget.homework['title'] ?? 'Homework'}',
                icon: Icons.assignment_turned_in,
              ),
              Expanded(
                child: _loading
                    ? const Center(child: AppLoadingIndicator())
                    : _error != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(_error!,
                                  textAlign: TextAlign.center,
                                  style:
                                      const TextStyle(color: AppColors.danger)),
                            ),
                          )
                        : _content(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content() {
    final detail = _detail ?? widget.homework;
    final scores = ((detail['scores'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final scored = scores.length;
    final image = detail['image_data']?.toString();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 30),
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${detail['title']}',
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              Text(
                '${detail['class_name']} · ${detail['subject_name']} · ${_dateOnly(detail['homework_date'])}',
                style: const TextStyle(
                    fontSize: 11, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  _chip('Max ${_maxScore.toStringAsFixed(0)}',
                      AppColors.primary),
                  _chip('$scored scored', AppColors.success),
                  _chip('${_students.length} students', AppColors.info),
                  if (detail['teacher_name'] != null)
                    _chip('${detail['teacher_name']}', AppColors.textSecondary),
                ],
              ),
              if (image != null && image.isNotEmpty) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: _imageFromBase64(image),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Text('Submissions',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        const Text('Approve, reject, check and grade the parent submissions.',
            style: TextStyle(fontSize: 10, color: AppColors.textSecondary)),
        const SizedBox(height: 8),
        if (_students.isEmpty)
          const EmptyState(
              icon: Icons.people_outline, message: 'No students in this class')
        else
          ..._students.map(_submissionRow),
        const SizedBox(height: 16),
        const Text('Enter scores',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        const Text('Tap a student to enter or edit the score.',
            style: TextStyle(fontSize: 10, color: AppColors.textSecondary)),
        const SizedBox(height: 8),
        if (_students.isEmpty)
          const EmptyState(
              icon: Icons.people_outline, message: 'No students in this class')
        else
          ..._students.map(_studentRow),
        const SizedBox(height: 16),
        const Text('History',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        if (scores.isEmpty)
          const AppCard(
            child: Text('No scores saved yet.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          )
        else
          ...scores.map((score) {
            final value = _asDouble(score['score']);
            final grade = '${score['grade'] ?? _gradeFor(value)}';
            final color = _gradeColor(grade, value);
            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              child: AppCard(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${score['student_name']}',
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w700)),
                          Text(_dateOnly(score['score_date']),
                              style: const TextStyle(
                                  fontSize: 9, color: AppColors.textMuted)),
                        ],
                      ),
                    ),
                    Text(
                        '${value.toStringAsFixed(value.truncateToDouble() == value ? 0 : 1)} / ${_maxScore.toStringAsFixed(0)}',
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w900)),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: color.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(grade,
                          style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: color)),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _submissionRow(Map<String, dynamic> student) {
    final sub = _submissionFor(student);
    final status = '${sub?['status'] ?? 'assigned'}'.toLowerCase();
    final note = '${sub?['teacher_note'] ?? ''}'.trim();
    final feedback = '${sub?['feedback'] ?? ''}'.trim();
    final late = sub?['is_late'] == true;
    Color color = AppColors.textMuted;
    String label = 'Waiting for parent';
    if (status == 'submitted') { color = AppColors.info; label = 'Submitted'; }
    if (status == 'approved') { color = AppColors.success; label = 'Approved'; }
    if (status == 'rejected') { color = AppColors.danger; label = 'Rejected'; }
    if (status == 'checked') { color = AppColors.success; label = 'Checked'; }
    if (status == 'graded') { color = AppColors.success; label = 'Graded'; }
    final score = sub?['score'] == null ? null : _asDouble(sub!['score']);

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      child: AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('${student['student_name'] ?? student['name']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700)),
                ),
                if (late)
                  const Padding(
                    padding: EdgeInsets.only(right: 6),
                    child: Text('LATE',
                        style: TextStyle(
                            fontSize: 8,
                            fontWeight: FontWeight.w900,
                            color: AppColors.danger)),
                  ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(label,
                      style: TextStyle(
                          fontSize: 8.5, fontWeight: FontWeight.w800, color: color)),
                ),
              ],
            ),
            if (status == 'rejected' && note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Note: $note',
                    style: const TextStyle(fontSize: 9.5, color: AppColors.danger)),
              ),
            if (status == 'graded')
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${score == null ? '-' : score.toStringAsFixed(0)} / ${_maxScore.toStringAsFixed(0)}'
                  '${feedback.isEmpty ? '' : ' · $feedback'}',
                  style: const TextStyle(fontSize: 10, color: AppColors.success),
                ),
              ),
            if (status == 'assigned' || status == 'submitted' || status == 'approved' || status == 'checked')
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 6,
                  children: [
                    if (status == 'assigned')
                      _actionButton('Mark complete', AppColors.primary,
                          () => _submissionAction(student, 'complete')),
                    if (status == 'submitted') ...[
                      _actionButton('Approve', AppColors.success, () => _approve(student)),
                      _actionButton('Reject', AppColors.danger, () => _reject(student)),
                    ],
                    if (status == 'approved')
                      _actionButton('Mark checked', AppColors.success,
                          () => _submissionAction(student, 'check')),
                    if (status == 'checked')
                      _actionButton('Add grade', AppColors.primary,
                          () => _grade(student)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _actionButton(String label, Color color, VoidCallback onTap) {
    return SizedBox(
      height: 30,
      child: ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          textStyle: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800),
        ),
        child: Text(label),
      ),
    );
  }

  Widget _studentRow(Map<String, dynamic> student) {
    final score = _scoreFor(student);
    final value = score == null ? null : _asDouble(score['score']);
    final grade =
        value == null ? '' : '${score?['grade'] ?? _gradeFor(value)}';
    final color = value == null
        ? AppColors.textMuted
        : _gradeColor(grade, value);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      child: AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        onTap: () => _openScore(student),
        child: Row(
          children: [
            CircleAvatar(
              radius: 15,
              backgroundColor: color.withOpacity(0.12),
              child: Text(
                _initial(student['student_name'] ?? student['name']),
                style: TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w900, color: color),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text('${student['student_name'] ?? student['name']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w700)),
            ),
            if (value == null)
              const Text('Not scored',
                  style: TextStyle(
                      fontSize: 10, color: AppColors.textMuted))
            else ...[
              Text('${value.toStringAsFixed(0)}/${_maxScore.toStringAsFixed(0)}',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: color)),
              const SizedBox(width: 6),
              Text(grade,
                  style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: color)),
            ],
            const SizedBox(width: 4),
            const Icon(Icons.edit_outlined, size: 15, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 9, fontWeight: FontWeight.w800, color: color)),
      );

  Widget _imageFromBase64(String raw) {
    try {
      final clean = raw.contains(',') ? raw.split(',').last : raw;
      final bytes = base64Decode(clean);
      return Image.memory(
        Uint8List.fromList(bytes),
        width: double.infinity,
        height: 180,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
      );
    } catch (_) {
      return const SizedBox.shrink();
    }
  }
}
