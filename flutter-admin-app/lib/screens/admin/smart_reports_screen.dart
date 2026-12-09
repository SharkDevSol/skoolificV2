import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/services/smart_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/ethiopian_date.dart';
import '../../widgets/app_widgets.dart';

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime? _parse(Object? value) => DateTime.tryParse('${value ?? ''}');

String _fullDate(Object? value) => EthiopianDate.formatLong(value);

String _shortDate(Object? value) => EthiopianDate.formatShort(value);

String _weekday(Object? value) {
  final d = _parse(value);
  if (d == null) return '';
  const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return names[(d.weekday + 6) % 7];
}

Color _rateColor(double rate) {
  if (rate >= 85) return AppColors.success;
  if (rate >= 70) return AppColors.warning;
  return AppColors.danger;
}

double _asDouble(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse('${value ?? ''}') ?? 0;
}

int _asInt(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse('${value ?? ''}') ?? 0;
}

/// Read-only smart attendance + mark-list + homework reports for admins.
class SmartReportsScreen extends StatefulWidget {
  const SmartReportsScreen({super.key});

  @override
  State<SmartReportsScreen> createState() => _SmartReportsScreenState();
}

class _SmartReportsScreenState extends State<SmartReportsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;

  List<String> _classes = [];
  List<Map<String, dynamic>> _subjectMap = [];
  int _termCount = 2;
  bool _metaLoading = true;
  String? _metaError;

  // Attendance
  String? _attClass;
  int _period = 1;
  DateTime _anchor = DateTime.now();
  bool _attLoading = false;
  String? _attError;
  Map<String, dynamic>? _att;
  Map<String, dynamic>? _ranking;
  int _attFilter = 0;
  String _attSearch = '';

  // Marks
  String? _markClass;
  String? _markSubject;
  int _markTerm = 1;
  bool _marksLoading = false;
  String? _marksError;
  Map<String, dynamic>? _markReport;
  List<Map<String, dynamic>> _markReports = [];
  int _markMode = 0;

  // Homework
  String? _homeworkClass;
  DateTime? _homeworkFrom;
  DateTime? _homeworkTo;
  bool _homeworkLoading = false;
  String? _homeworkError;
  List<Map<String, dynamic>> _homework = [];

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 3, vsync: this);
    _tab.addListener(() {
      if (_tab.indexIsChanging) return;
      if (_tab.index == 0) _loadAttendance();
      if (_tab.index == 1) _loadMarks();
      if (_tab.index == 2) _loadHomework();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadMeta());
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  Future<void> _loadMeta() async {
    setState(() {
      _metaLoading = true;
      _metaError = null;
    });
    try {
      final results = await Future.wait([
        SmartService.classes(),
        SmartService.subjectMappings(),
        SmartService.termCount(),
      ]);
      if (!mounted) return;
      setState(() {
        _classes = results[0] as List<String>;
        _subjectMap = results[1] as List<Map<String, dynamic>>;
        _termCount = results[2] as int;
        _attClass ??= _classes.isNotEmpty ? _classes.first : null;
        _markClass ??= _classes.isNotEmpty ? _classes.first : null;
        _metaLoading = false;
      });
      _syncSubject();
      await _loadAttendance();
      await _loadMarks();
      await _loadHomework();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _metaError = e.toString().replaceFirst('Exception: ', '');
        _metaLoading = false;
      });
    }
  }

  List<String> get _subjectsForClass {
    final selected = (_markClass ?? '').toLowerCase();
    final set = <String>{};
    for (final row in _subjectMap) {
      final className = '${row['class_name'] ?? row['className'] ?? ''}'.toLowerCase();
      final subject = '${row['subject_name'] ?? row['subjectName'] ?? ''}';
      if (className == selected && subject.isNotEmpty) set.add(subject);
    }
    final list = set.toList()..sort();
    return list;
  }

  void _syncSubject() {
    final subjects = _subjectsForClass;
    if (subjects.isEmpty) {
      _markSubject = null;
    } else if (!subjects.contains(_markSubject)) {
      _markSubject = subjects.first;
    }
  }

  (DateTime, DateTime) _range() {
    final d = DateTime(_anchor.year, _anchor.month, _anchor.day);
    if (_period == 0) return (d, d);
    if (_period == 1) {
      final monday = d.subtract(Duration(days: (d.weekday + 6) % 7));
      return (monday, monday.add(const Duration(days: 6)));
    }
    return (DateTime(d.year, d.month, 1), DateTime(d.year, d.month + 1, 0));
  }

  String get _rangeLabel {
    final (from, to) = _range();
    if (_period == 0) return _fullDate(from);
    if (_period == 1) {
      final end = EthiopianDate.fromGregorian(to);
      return '${_shortDate(from)} - ${_shortDate(to)} ${end.year}';
    }
    return EthiopianDate.fromGregorian(from).monthYear;
  }

  void _shiftPeriod(int direction) {
    setState(() {
      if (_period == 0) {
        _anchor = _anchor.add(Duration(days: direction));
      } else if (_period == 1) {
        _anchor = _anchor.add(Duration(days: 7 * direction));
      } else {
        _anchor = DateTime(_anchor.year, _anchor.month + direction, 1);
      }
    });
    _loadAttendance();
  }

  Future<void> _loadAttendance() async {
    if (_attClass == null) return;
    final (from, to) = _range();
    setState(() {
      _attLoading = true;
      _attError = null;
    });
    try {
      final results = await Future.wait([
        SmartService.attendance(
          className: _attClass!,
          from: _ymd(from),
          to: _ymd(to),
        ),
        SmartService.attendanceRanking(from: _ymd(from), to: _ymd(to)),
      ]);
      if (!mounted) return;
      setState(() {
        _att = results[0] as Map<String, dynamic>;
        _ranking = results[1] as Map<String, dynamic>;
        _attLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _attError = e.toString().replaceFirst('Exception: ', '');
        _attLoading = false;
      });
    }
  }

  Future<void> _loadMarks() async {
    if (_markClass == null || _markSubject == null) return;
    setState(() {
      _marksLoading = true;
      _marksError = null;
    });
    try {
      final reports = await SmartService.marks(
        className: _markClass!,
        termNumber: _markTerm,
      );
      if (!mounted) return;
      final existing = reports.where((r) => r['exists'] == true).toList();
      setState(() {
        _markReports = reports;
        _markReport = existing.isNotEmpty ? existing.first : null;
        final names = existing
            .map((r) => '${r['subjectName'] ?? ''}')
            .where((n) => n.isNotEmpty)
            .toList();
        if (_markSubject == null || !names.contains(_markSubject)) {
          _markSubject = names.isNotEmpty ? names.first : null;
        }
        _marksLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _marksError = e.toString().replaceFirst('Exception: ', '');
        _marksLoading = false;
      });
    }
  }

  Future<void> _loadHomework() async {
    setState(() {
      _homeworkLoading = true;
      _homeworkError = null;
    });
    try {
      final items = await SmartService.homeworkReport(
        className: _homeworkClass,
        from: _homeworkFrom == null ? null : _ymd(_homeworkFrom!),
        to: _homeworkTo == null ? null : _ymd(_homeworkTo!),
      );
      if (!mounted) return;
      setState(() {
        _homework = items;
        _homeworkLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _homeworkError = e.toString().replaceFirst('Exception: ', '');
        _homeworkLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text('Smart Reports'),
        bottom: TabBar(
          controller: _tab,
          tabs: const [
            Tab(text: 'Attendance'),
            Tab(text: 'Mark List'),
            Tab(text: 'Homework'),
          ],
        ),
      ),
      body: _metaLoading
          ? const Center(child: AppLoadingIndicator())
          : _metaError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_metaError!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.danger)),
                  ),
                )
              : TabBarView(
                  controller: _tab,
                  children: [
                    _attendanceView(),
                    _marksView(),
                    _homeworkView(),
                  ],
                ),
    );
  }

  // ------------------------------------------------------------- attendance

  Widget _attendanceView() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
      children: [
        AppCard(
          child: Column(
            children: [
              DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: _attClass,
                  items: _classes
                      .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                      .toList(),
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _attClass = value);
                    _loadAttendance();
                  },
                ),
              ),
              if ('${_att?['classTeacher']?['teacher_name'] ?? ''}'.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6, left: 2),
                  child: Row(
                    children: [
                      const Icon(Icons.person_pin_circle_outlined,
                          size: 14, color: AppColors.primary),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          'Class teacher: ${_att?['classTeacher']?['teacher_name']}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                const Padding(
                  padding: EdgeInsets.only(top: 6, left: 2),
                  child: Text(
                    'No class teacher assigned to this class',
                    style: TextStyle(fontSize: 10.5, color: AppColors.textMuted),
                  ),
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  _choice('Day', _period == 0, () {
                    setState(() {
                      _period = 0;
                      _anchor = DateTime.now();
                    });
                    _loadAttendance();
                  }),
                  _choice('Week', _period == 1, () {
                    setState(() {
                      _period = 1;
                      _anchor = DateTime.now();
                    });
                    _loadAttendance();
                  }),
                  _choice('Month', _period == 2, () {
                    setState(() {
                      _period = 2;
                      _anchor = DateTime.now();
                    });
                    _loadAttendance();
                  }),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  IconButton(
                      icon: const Icon(Icons.chevron_left),
                      onPressed: () => _shiftPeriod(-1)),
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        setState(() => _anchor = DateTime.now());
                        _loadAttendance();
                      },
                      child: Text(_rangeLabel,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w800)),
                    ),
                  ),
                  IconButton(
                      icon: const Icon(Icons.chevron_right),
                      onPressed: () => _shiftPeriod(1)),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (_attLoading)
          const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: AppLoadingIndicator()))
        else if (_attError != null)
          _error(_attError!, _loadAttendance)
        else if (_att != null)
          ..._attendanceBody(_att!),
      ],
    );
  }

  List<Widget> _attendanceBody(Map<String, dynamic> report) {
    final totals = Map<String, dynamic>.from(report['totals'] as Map? ?? {});
    final days = ((report['days'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final students = ((report['students'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final flagged = students
        .where((s) => ((s['flags'] as List?) ?? []).isNotEmpty)
        .toList();
    final schoolDays = _asInt(totals['schoolDays']);
    final possible = students.length * schoolDays;
    final rate = totals['attendanceRate'] != null
        ? _asDouble(totals['attendanceRate'])
        : (possible > 0
            ? ((_asInt(totals['present']) / possible) * 100).clamp(0, 100).toDouble()
            : 0.0);
    final filtered = students
        .where((s) => '${s['name'] ?? ''}'
            .toLowerCase()
            .contains(_attSearch.toLowerCase()))
        .where((s) {
      if (_attFilter == 0) return true;
      final key = switch (_attFilter) {
        1 => 'present',
        2 => 'absent',
        3 => 'late',
        _ => 'permission',
      };
      return _asInt(s[key]) > 0;
    }).toList();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    Widget filterChip(String label, int value, int count) {
      final selected = _attFilter == value;
      return GestureDetector(
        onTap: () => setState(() => _attFilter = value),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? AppColors.primary : AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text('$label ($count)',
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: selected ? Colors.white : AppColors.textSecondary)),
        ),
      );
    }

    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _stat('Students', '${students.length}', AppColors.primary),
          _stat('Present', '${totals['present'] ?? 0}', AppColors.success),
          _stat('Absent', '${totals['absent'] ?? 0}', AppColors.danger),
          _stat('Late', '${totals['late'] ?? 0}', AppColors.warning),
          _stat('Permission', '${totals['permission'] ?? 0}', AppColors.info),
          _stat('Rate', '${rate.toStringAsFixed(0)}%', _rateColor(rate)),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        'Attendance rate = present ÷ (students × school days). '
        '$schoolDays school days, ${totals['markedDays'] ?? days.length} marked.',
        style: const TextStyle(fontSize: 10, color: AppColors.textSecondary),
      ),
      if ((_ranking?['classes'] as List?)?.isNotEmpty == true) ...[
        const SizedBox(height: 14),
        const Text('Class attendance ranking',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(
          'Highest present rate first. Compared with ${_ranking?['previousFrom']} to ${_ranking?['previousTo']}.',
          style: const TextStyle(fontSize: 10, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 8),
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            children: ((_ranking?['classes'] as List?) ?? [])
                .map((e) => Map<String, dynamic>.from(e as Map))
                .map((cls) {
              final movement = _asInt(cls['movement']);
              final color = movement > 0
                  ? AppColors.success
                  : movement < 0
                      ? AppColors.danger
                      : AppColors.textMuted;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    SizedBox(
                        width: 32,
                        child: Text('#${cls['rank']}',
                            style: const TextStyle(
                                fontSize: 11, fontWeight: FontWeight.w900))),
                    Expanded(
                        child: Text('${cls['className']}',
                            style: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700))),
                    Text('P ${cls['present']}  A ${cls['absent']}',
                        style: const TextStyle(
                            fontSize: 9, color: AppColors.textSecondary)),
                    const SizedBox(width: 8),
                    Text('${_asDouble(cls['rate']).toStringAsFixed(0)}%',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            color: _rateColor(_asDouble(cls['rate'])))),
                    SizedBox(
                      width: 54,
                      child: Text(
                        movement > 0
                            ? '↑ $movement'
                            : movement < 0
                                ? '↓ ${movement.abs()}'
                                : cls['previousRank'] == null
                                    ? 'New'
                                    : '—',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: color),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
      ],
      if (days.isNotEmpty) ...[
        const SizedBox(height: 14),
        const Text('Daily summary',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
        const SizedBox(height: 3),
        const Text('Each bar is one school day. Counts are below.',
            style: TextStyle(fontSize: 10, color: AppColors.textSecondary)),
        const SizedBox(height: 8),
        AppCard(
          padding: const EdgeInsets.fromLTRB(10, 12, 10, 8),
          child: Column(
            children: [
              _trendLegend(),
              const SizedBox(height: 8),
              _trend(days),
              const Divider(height: 16, color: AppColors.border),
              ...days.map((day) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(
                            child: Text(
                                '${_shortDate(day['date'])} · ${_weekday(day['date'])}',
                                style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700))),
                        _miniCount('${day['present'] ?? 0}', AppColors.success),
                        _miniCount('${day['absent'] ?? 0}', AppColors.danger),
                        _miniCount('${day['late'] ?? 0}', AppColors.warning),
                        _miniCount('${day['permission'] ?? 0}', AppColors.info),
                      ],
                    ),
                  )),
            ],
          ),
        ),
      ],
      if (flagged.isNotEmpty) ...[
        const SizedBox(height: 14),
        Text('Follow-up needed (${flagged.length})',
            style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppColors.danger)),
        const SizedBox(height: 8),
        ...flagged.map((s) => Container(
              margin: const EdgeInsets.only(bottom: 6),
              child: AppCard(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${s['name']}',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${((s['flags'] as List?) ?? []).join(' · ')}',
                      style: const TextStyle(
                          color: AppColors.danger,
                          fontSize: 11,
                          fontWeight: FontWeight.w600)),
                  trailing: const Icon(Icons.chevron_right, size: 18),
                  onTap: () => _showStudent(s),
                ),
              ),
            )),
      ],
      const SizedBox(height: 14),
      if (students.isEmpty)
        const AppCard(
          child: Text('No students in this class',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        )
      else ...[
      Text('Students (${filtered.length} of ${students.length})',
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          filterChip('All', 0, students.length),
          filterChip('Absent', 2,
              students.where((s) => _asInt(s['absent']) > 0).length),
          filterChip('Present', 1,
              students.where((s) => _asInt(s['present']) > 0).length),
          filterChip('Late', 3,
              students.where((s) => _asInt(s['late']) > 0).length),
          filterChip('Permission', 4,
              students.where((s) => _asInt(s['permission']) > 0).length),
        ],
      ),
      const SizedBox(height: 8),
      TextField(
        style: TextStyle(
            fontSize: 13, color: isDark ? Colors.white : AppColors.text),
        decoration: InputDecoration(
          hintText: 'Search student by name...',
          hintStyle: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.white60 : AppColors.textMuted),
          prefixIcon: Icon(Icons.search,
              size: 18, color: isDark ? Colors.white60 : AppColors.textMuted),
          isDense: true,
          filled: true,
          fillColor: isDark ? const Color(0xFF2C2C2C) : AppColors.surfaceAlt,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(30),
            borderSide: BorderSide.none,
          ),
        ),
        onChanged: (value) => setState(() => _attSearch = value),
      ),
      const SizedBox(height: 6),
      ...filtered.map((s) {
        final studentRate = _asDouble(s['attendanceRate']);
        final color = _rateColor(studentRate);
        return Container(
          margin: const EdgeInsets.only(bottom: 5),
          child: AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            onTap: () => _showStudent(s),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${s['name']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w700)),
                      Text(
                        'P ${s['present']} · A ${s['absent']} · L ${s['late']} · E ${s['permission']}',
                        style: const TextStyle(
                            fontSize: 10, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                Text('${studentRate.toStringAsFixed(0)}%',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        color: color)),
                const Icon(Icons.chevron_right,
                    size: 16, color: AppColors.textMuted),
              ],
            ),
          ),
        );
      }),
      ],
    ];
  }

  Widget _miniCount(String value, Color color) => SizedBox(
        width: 28,
        child: Text(value,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 10, fontWeight: FontWeight.w800, color: color)),
      );

  Widget _trendLegend() {
    Widget item(String label, Color color) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                    color: color, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 4),
            Text(label,
                style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary)),
          ],
        );
    return Wrap(
      spacing: 10,
      runSpacing: 4,
      children: [
        item('Present', AppColors.success),
        item('Absent', AppColors.danger),
        item('Late', AppColors.warning),
        item('Permission', AppColors.info),
      ],
    );
  }

  Widget _trend(List<Map<String, dynamic>> days) {
    var maxValue = 1;
    for (final day in days) {
      final total = (day['present'] ?? 0) +
          (day['absent'] ?? 0) +
          (day['late'] ?? 0) +
          (day['permission'] ?? 0);
      if (total > maxValue) maxValue = total as int;
    }
    return SizedBox(
      height: 135,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: days.map((day) {
            final p = (day['present'] as num?)?.toInt() ?? 0;
            final a = (day['absent'] as num?)?.toInt() ?? 0;
            final l = (day['late'] as num?)?.toInt() ?? 0;
            final e = (day['permission'] as num?)?.toInt() ?? 0;
            double h(int value) => maxValue == 0 ? 0 : (value / maxValue) * 100;
            return Container(
              width: 34,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Container(
                    width: 22,
                    height: 104,
                    decoration: BoxDecoration(
                        color: AppColors.surfaceAlt,
                        borderRadius: BorderRadius.circular(6)),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (e > 0) Container(height: h(e), color: AppColors.info),
                        if (l > 0)
                          Container(height: h(l), color: AppColors.warning),
                        if (a > 0)
                          Container(height: h(a), color: AppColors.danger),
                        if (p > 0)
                          Container(height: h(p), color: AppColors.success),
                      ],
                    ),
                  ),
                  Text(_shortDate(day['date']).split(' ').first,
                      style: const TextStyle(
                          fontSize: 8, fontWeight: FontWeight.w700)),
                  Text(_weekday(day['date']),
                      style: const TextStyle(
                          fontSize: 7, color: AppColors.textMuted)),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  void _showStudent(Map<String, dynamic> student) {
    final records = ((student['records'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${student['name']}'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  '${student['totalMarked']} marked · ${((student['attendanceRate'] as num?) ?? 0).toStringAsFixed(1)}%',
                  style: const TextStyle(fontSize: 12)),
              if (((student['flags'] as List?) ?? []).isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('${((student['flags'] as List?) ?? []).join(' · ')}',
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.danger)),
              ],
              const SizedBox(height: 10),
              const Text('Exact dates',
                  style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Flexible(
                child: records.isEmpty
                    ? const Text('No marked days',
                        style: TextStyle(color: AppColors.textSecondary))
                    : ListView(
                        shrinkWrap: true,
                        children: records
                            .map((record) => Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 3),
                                  child: Row(
                                    children: [
                                      Expanded(
                                          child: Text(
                                              _fullDate(record['date']),
                                              style: const TextStyle(
                                                  fontSize: 12))),
                                      _statusPill('${record['status']}'),
                                    ],
                                  ),
                                ))
                            .toList(),
                      ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ marks

  Widget _marksView() {
    final subjects = _markReports
        .map((report) => '${report['subjectName'] ?? ''}')
        .where((name) => name.isNotEmpty)
        .toList();
    final existing = _markReports.where((r) => r['exists'] == true).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
      children: [
        AppCard(
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: _markClass,
                        items: _classes
                            .map((c) =>
                                DropdownMenuItem(value: c, child: Text(c)))
                            .toList(),
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() {
                            _markClass = value;
                            _markReports = [];
                            _markReport = null;
                            _markSubject = null;
                          });
                          _loadMarks();
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      value: _markTerm,
                      items: List.generate(_termCount, (i) => i + 1)
                          .map((term) => DropdownMenuItem(
                              value: term, child: Text('Term $term')))
                          .toList(),
                      onChanged: (value) {
                        if (value == null) return;
                        setState(() {
                          _markTerm = value;
                          _markReports = [];
                          _markReport = null;
                        });
                        _loadMarks();
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                    color: AppColors.surfaceAlt,
                    borderRadius: BorderRadius.circular(14)),
                child: Row(
                  children: [
                    _markModeButton('By Mark List', 0),
                    _markModeButton('By Component', 1),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (_marksLoading)
          const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: AppLoadingIndicator()))
        else if (_marksError != null)
          _error(_marksError!, _loadMarks)
        else if (_markReports.isEmpty)
          const EmptyState(
              icon: Icons.assignment_late_outlined,
              message: 'No mark lists for this class and term')
        else if (_markMode == 0)
          ..._markListBody()
        else if (_markReport == null || _markReport!['exists'] != true)
          const EmptyState(
              icon: Icons.assignment_late_outlined,
              message: 'This subject has no mark list for the selected term')
        else ...[
          Row(
            children: [
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: _markSubject,
                    hint: const Text('Subject'),
                    items: subjects
                        .map((s) =>
                            DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: (value) {
                      setState(() {
                        _markSubject = value;
                        _markReport = _markReports.firstWhere(
                          (r) => r['subjectName'] == value,
                          orElse: () => <String, dynamic>{},
                        );
                      });
                    },
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text('${_markClass ?? ''} · Term $_markTerm',
                  style: const TextStyle(
                      fontSize: 10, color: AppColors.textSecondary)),
            ],
          ),
          const SizedBox(height: 2),
          ..._marksBody(_markReport!),
        ],
      ],
    );
  }

  Widget _markModeButton(String label, int mode) {
    final selected = _markMode == mode;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _markMode = mode),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppColors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: selected ? Colors.white : AppColors.textSecondary)),
        ),
      ),
    );
  }

  List<Widget> _markListBody() {
    final reports = _markReports.where((r) => r['exists'] == true).toList();
    if (reports.isEmpty) {
      return const [
        EmptyState(
            icon: Icons.assignment_late_outlined,
            message: 'No mark lists for this class and term'),
      ];
    }
    return [
      const Text('All mark lists for this class',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      const Text('Tap a mark list to see every component.',
          style: TextStyle(fontSize: 10, color: AppColors.textSecondary)),
      const SizedBox(height: 8),
      ...reports.map((report) {
        final stats = Map<String, dynamic>.from(report['stats'] as Map? ?? {});
        final subject = '${report['subjectName'] ?? ''}';
        final complete = _asInt(stats['complete']);
        final partial = _asInt(stats['partial']);
        final passRate = _asDouble(stats['passRate']);
        return Container(
          margin: const EdgeInsets.only(bottom: 7),
          child: AppCard(
            onTap: () {
              setState(() {
                _markSubject = subject;
                _markReport = report;
                _markMode = 1;
              });
            },
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(subject,
                          style: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w800)),
                      if ('${report['teacherName'] ?? ''}'.trim().isNotEmpty)
                        Text(
                          'Teacher: ${report['teacherName']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        ),
                      Text('$complete complete · $partial incomplete',
                          style: const TextStyle(
                              fontSize: 10, color: AppColors.textSecondary)),
                    ],
                  ),
                ),
                Text('Pass ${passRate.toStringAsFixed(0)}%',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        color: _rateColor(passRate))),
                const Icon(Icons.chevron_right,
                    size: 18, color: AppColors.textMuted),
              ],
            ),
          ),
        );
      }),
    ];
  }

  List<Widget> _marksBody(Map<String, dynamic> report) {
    final stats = Map<String, dynamic>.from(report['stats'] as Map? ?? {});
    final components = ((report['components'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final students = ((report['students'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList()
      ..sort((a, b) {
        final am = a['marked'] == true ? 1 : 0;
        final bm = b['marked'] == true ? 1 : 0;
        if (am != bm) return bm.compareTo(am);
        return ((a['total'] as num?) ?? 0)
            .toDouble()
            .compareTo(((b['total'] as num?) ?? 0).toDouble());
      });
    final passRate = ((stats['passRate'] as num?) ?? 0).toDouble();
    final complete = (stats['complete'] as num?)?.toInt() ?? 0;

    return [
      if ('${report['teacherName'] ?? ''}'.trim().isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              const Icon(Icons.person_pin_circle_outlined,
                  size: 15, color: AppColors.primary),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  'Subject teacher: ${report['teacherName']}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _stat('Average', complete > 0 ? '${stats['average'] ?? 0}' : '-', AppColors.primary),
          _stat('Pass rate', complete > 0 ? '${passRate.toStringAsFixed(0)}%' : '-',
              _rateColor(passRate)),
          _stat('Highest', complete > 0 ? '${stats['highest'] ?? 0}' : '-', AppColors.success),
          _stat('Lowest', complete > 0 ? '${stats['lowest'] ?? 0}' : '-', AppColors.danger),
          _stat('Complete', '$complete', AppColors.success),
          _stat('Incomplete', '${stats['partial'] ?? 0}', AppColors.warning),
        ],
      ),
      if (complete == 0)
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text(
            'No student has all components filled yet. Incomplete students are not graded as Poor.',
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.warning),
          ),
        ),
      const SizedBox(height: 14),
      const Text('Component performance',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
      const SizedBox(height: 3),
      const Text('Only entered scores are counted. Blank cells are not zeros.',
          style: TextStyle(fontSize: 10, color: AppColors.textSecondary)),
      const SizedBox(height: 8),
      ...components.map((component) {
        final rate = ((component['rate'] as num?) ?? 0).toDouble();
        final entered = (component['markedCount'] as num?)?.toInt() ?? 0;
        final low = component['low'] == true && entered > 0;
        final color = low ? AppColors.danger : _rateColor(rate);
        return Container(
          margin: const EdgeInsets.only(bottom: 7),
          child: AppCard(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                        child: Text(
                            '${component['name']}'.replaceAll('_', ' '),
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800))),
                    if (low)
                      Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                            color: AppColors.dangerSoft,
                            borderRadius: BorderRadius.circular(6)),
                        child: const Text('LOW',
                            style: TextStyle(
                                fontSize: 8,
                                fontWeight: FontWeight.w900,
                                color: AppColors.danger)),
                      ),
                    Text(
                        entered > 0
                            ? '${(component['average'] as num?)?.toStringAsFixed(2) ?? 0} out of ${(component['max'] as num?)?.toStringAsFixed(0) ?? 0}'
                            : 'No scores',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: entered > 0 ? color : AppColors.textMuted)),
                  ],
                ),
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: LinearProgressIndicator(
                    value: entered > 0 ? (rate / 100).clamp(0, 1) : 0,
                    minHeight: 7,
                    backgroundColor: AppColors.surfaceAlt,
                    valueColor: AlwaysStoppedAnimation<Color>(color),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                    entered > 0
                        ? '${rate.toStringAsFixed(1)}% of maximum · $entered entered · Highest ${component['highest']} · Lowest ${component['lowest']}'
                        : 'No student entered this component',
                    style: const TextStyle(
                        fontSize: 9, color: AppColors.textSecondary)),
              ],
            ),
          ),
        );
      }),
      const SizedBox(height: 8),
      Text('Students (${students.length})',
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      if (students.isEmpty)
        const AppCard(
          child: Text('No students in this class',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        )
      else
      ...students.map((student) {
        final total = ((student['total'] as num?) ?? 0).toDouble();
        final marked = student['marked'] == true;
        final complete = student['complete'] == true;
        final color = !marked
            ? AppColors.textMuted
            : !complete
                ? AppColors.warning
                : _rateColor(total);
        return Container(
          margin: const EdgeInsets.only(bottom: 5),
          child: AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            onTap: () => _showMarkStudent(student),
            child: Row(
              children: [
                SizedBox(
                    width: 46,
                    child: Text(marked ? total.toStringAsFixed(1) : '-',
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            color: color))),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${student['studentName']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w700)),
                      if (marked && !complete)
                        Text(
                            '${student['componentsEntered'] ?? 0} of ${student['componentsRequired'] ?? 0} components filled',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                                color: AppColors.warning))
                      else if (((student['lowComponents'] as List?) ?? [])
                          .isNotEmpty)
                        Text(
                            'Low: ${((student['lowComponents'] as List?) ?? []).join(', ')}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                                color: AppColors.danger)),
                    ],
                  ),
                ),
                if (marked)
                  Text(complete ? '${student['grade']}' : 'Incomplete',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: color)),
              ],
            ),
          ),
        );
      }),
    ];
  }

  void _showMarkStudent(Map<String, dynamic> student) {
    final scores = ((student['scores'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${student['studentName']}'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  '${student['marked'] == true ? (student['complete'] == true ? 'Total ${student['total']} out of 100 · ${student['grade']}' : 'Incomplete: ${student['componentsEntered'] ?? 0} of ${student['componentsRequired'] ?? 0} components filled') : 'Not marked'}',
                  style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 10),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: scores.map((score) {
                    final value = ((score['value'] as num?) ?? 0).toDouble();
                    final max = ((score['max'] as num?) ?? 0).toDouble();
                    final low = score['low'] == true && student['marked'] == true;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        children: [
                          Expanded(
                              child: Text('${score['name']}',
                                  style: const TextStyle(fontSize: 12))),
                          Text(
                              '${value.toStringAsFixed(1)} / ${max.toStringAsFixed(0)}',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: low
                                      ? AppColors.danger
                                      : AppColors.text)),
                          if (low)
                            const Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: Icon(Icons.flag,
                                  size: 13, color: AppColors.danger),
                            ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  // --------------------------------------------------------------- homework

  Widget _homeworkView() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
      children: [
        AppCard(
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: _homeworkClass,
                        hint: const Text('All classes'),
                        items: [
                          const DropdownMenuItem<String>(
                              value: null, child: Text('All classes')),
                          ..._classes.map((c) =>
                              DropdownMenuItem(value: c, child: Text(c))),
                        ],
                        onChanged: (value) {
                          setState(() => _homeworkClass = value);
                          _loadHomework();
                        },
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                      child: _dateBox('From', _homeworkFrom, (date) {
                    setState(() => _homeworkFrom = date);
                    _loadHomework();
                  })),
                  const SizedBox(width: 8),
                  Expanded(
                      child: _dateBox('To', _homeworkTo, (date) {
                    setState(() => _homeworkTo = date);
                    _loadHomework();
                  })),
                  if (_homeworkFrom != null || _homeworkTo != null)
                    IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        setState(() {
                          _homeworkFrom = null;
                          _homeworkTo = null;
                        });
                        _loadHomework();
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (_homeworkLoading)
          const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: AppLoadingIndicator()))
        else if (_homeworkError != null)
          _error(_homeworkError!, _loadHomework)
        else if (_homework.isEmpty)
          const EmptyState(
              icon: Icons.menu_book_outlined,
              message: 'No homework for these filters')
        else
          ..._homework.map((item) => Container(
                margin: const EdgeInsets.only(bottom: 7),
                child: AppCard(
                  onTap: () => _showHomework(item),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(12)),
                        child: const Icon(Icons.menu_book_rounded,
                            color: AppColors.primary),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${item['title']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800)),
                            Text(
                              '${item['class_name']} · ${item['subject_name']} · ${_fullDate(item['homework_date'])}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 10,
                                  color: AppColors.textSecondary),
                            ),
                            Text(
                              'Max ${item['max_score']} · ${item['score_count']} scored · Avg ${item['average_score']} · ${item['zero_count']} zero · ${item['low_count']} low',
                              style: const TextStyle(
                                  fontSize: 9, color: AppColors.textMuted),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right,
                          size: 18, color: AppColors.textMuted),
                    ],
                  ),
                ),
              )),
      ],
    );
  }

  Widget _dateBox(String label, DateTime? value, ValueChanged<DateTime?> onPick) {
    return GestureDetector(
      onTap: () async {
        final picked = await showEthiopianDatePicker(
          context,
          initialDate: value ?? DateTime.now(),
        );
        if (picked != null) onPick(picked);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(9)),
        child: Row(
          children: [
            const Icon(Icons.event, size: 14, color: AppColors.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                  value == null ? label : EthiopianDate.formatLong(value),
                  style: const TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showHomework(Map<String, dynamic> item) async {
    Map<String, dynamic>? detail;
    String? error;
    try {
      detail = await SmartService.homeworkDetail((item['id'] as num).toInt());
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    }
    if (!mounted) return;
    final scores = ((detail?['scores'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final max = _asDouble(detail?['max_score'] ?? item['max_score']);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Container(
        height: MediaQuery.of(ctx).size.height * 0.75,
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${item['title']}',
                style: const TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            Text(
                '${item['class_name']} · ${item['subject_name']} · ${_fullDate(item['homework_date'])} · Max ${max.toStringAsFixed(0)}',
                style: const TextStyle(
                    fontSize: 11, color: AppColors.textSecondary)),
            if ((detail?['image_data']?.toString() ?? '').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: _homeworkImage('${detail!['image_data']}'),
              ),
            const SizedBox(height: 12),
            if (error != null)
              Text(error, style: const TextStyle(color: AppColors.danger))
            else if (scores.isEmpty)
              const Text('No scores entered yet',
                  style: TextStyle(color: AppColors.textSecondary))
            else
              Expanded(
                child: ListView.separated(
                  itemCount: scores.length,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1, color: AppColors.border),
                  itemBuilder: (_, index) {
                    final score = scores[index];
                    final value = _asDouble(score['score']);
                    final grade = '${score['grade'] ?? ''}';
                    final color = grade == 'Call parent' || grade == 'Poor'
                        ? AppColors.danger
                        : grade == 'Not Bad'
                            ? AppColors.warning
                            : AppColors.success;
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${score['student_name']}',
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w700)),
                      subtitle: Text(_fullDate(score['score_date']),
                          style: const TextStyle(fontSize: 10)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                              '${value.toStringAsFixed(value.truncateToDouble() == value ? 0 : 1)} / ${max.toStringAsFixed(0)}',
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w900)),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                                color: color.withOpacity(0.12),
                                borderRadius: BorderRadius.circular(7)),
                            child: Text(grade,
                                style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    color: color)),
                          ),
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

  // ---------------------------------------------------------------- helpers

  Widget _choice(String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: selected ? Colors.white : AppColors.textSecondary)),
      ),
    );
  }

  Widget _stat(String label, String value, Color color) => Container(
        width: 94,
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withOpacity(0.22)),
        ),
        child: Column(
          children: [
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w900, color: color)),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary)),
          ],
        ),
      );

  Widget _statusPill(String status) {
    final color = status == 'present'
        ? AppColors.success
        : status == 'absent'
            ? AppColors.danger
            : status == 'late'
                ? AppColors.warning
                : AppColors.info;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
          color: color.withOpacity(0.12),
          borderRadius: BorderRadius.circular(7)),
      child: Text(status.toUpperCase(),
          style: TextStyle(
              fontSize: 9, fontWeight: FontWeight.w800, color: color)),
    );
  }

  Widget _homeworkImage(String raw) {
    try {
      final clean = raw.contains(',') ? raw.split(',').last : raw;
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.memory(
          base64Decode(clean),
          width: double.infinity,
          height: 160,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      );
    } catch (_) {
      return const SizedBox.shrink();
    }
  }

  Widget _error(String message, Future<void> Function() retry) => AppCard(
        color: AppColors.dangerSoft,
        child: Column(
          children: [
            Text(message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.danger)),
            TextButton.icon(
                onPressed: retry,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Try again')),
          ],
        ),
      );
}
