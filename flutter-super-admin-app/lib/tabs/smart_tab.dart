import 'dart:convert';

import 'package:flutter/material.dart';

import '../api.dart';
import '../brand.dart';
import '../ethiopian_date.dart';
import '../tab_handle.dart';
import '../theme.dart';
import '../ui.dart';

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _fullDate(Object? value) => EthiopianDate.formatLong(value);

String _shortDate(Object? value) => EthiopianDate.formatShort(value);

Color _rateColor(double rate) {
  if (rate >= 85) return const Color(0xFF2E7D32);
  if (rate >= 70) return const Color(0xFFB26A00);
  return const Color(0xFFC62828);
}

double _asDouble(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse('${value ?? ''}') ?? 0;
}

int _asInt(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse('${value ?? ''}') ?? 0;
}

class SmartTab extends StatefulWidget {
  const SmartTab({
    super.key,
    required this.branch,
    required this.active,
    required this.handle,
  });

  final String branch;
  final bool active;
  final TabHandle handle;

  @override
  State<SmartTab> createState() => _SmartTabState();
}

class _SmartTabState extends State<SmartTab> {
  int _view = 0;
  bool _loading = false;
  String? _error;

  List<String> _classes = [];
  List<Map<String, dynamic>> _subjectMap = [];
  int _termCount = 2;

  String? _attClass;
  int _period = 1;
  DateTime _anchor = DateTime.now();
  Map<String, dynamic>? _attendance;
  Map<String, dynamic>? _ranking;
  int _attFilter = 0;
  String _attSearch = '';

  String? _markClass;
  String? _markSubject;
  int _markTerm = 1;
  Map<String, dynamic>? _markReport;
  List<Map<String, dynamic>> _markReports = [];
  int _markMode = 0;

  String? _homeworkClass;
  DateTime? _homeworkFrom;
  DateTime? _homeworkTo;
  List<Map<String, dynamic>> _homework = [];

  List<Map<String, dynamic>> _evaluations = [];
  bool _evalLoading = false;
  String _evalSearch = '';

  String get _branch =>
      widget.branch == 'ALL' ? (kNoble ? 'NOBLE' : 'IQRA1') : widget.branch;

  @override
  void initState() {
    super.initState();
    widget.handle.refresh = _loadAll;
    if (widget.active) _loadAll();
  }

  @override
  void didUpdateWidget(covariant SmartTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branch != widget.branch) {
      _attClass = null;
      _markClass = null;
      _attendance = null;
      _markReport = null;
      _homework = [];
      if (widget.active) _loadAll();
    } else if (!oldWidget.active && widget.active && _classes.isEmpty) {
      _loadAll();
    }
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final classesRes = await Api.getBranchJson('/mark-list/classes', _branch);
      final mapRes =
          await Api.getBranchJson('/mark-list/subjects-classes', _branch);
      final configRes = await Api.getBranchJson('/mark-list/config', _branch);
      if (!mounted) return;
      List<String> classes = [];
      final raw = classesRes.body;
      final list = raw is List ? raw : (raw is Map ? raw['classes'] : null);
      if (list is List) {
        classes = list
            .map((e) => e is Map
                ? (e['class_name'] ?? e['name'] ?? e['id'])?.toString() ?? ''
                : e.toString())
            .where((e) => e.isNotEmpty)
            .toList();
      }
      final rawMap = mapRes.body;
      final mappings = rawMap is List
          ? rawMap
          : (rawMap is Map ? (rawMap['mappings'] ?? rawMap['data']) : null);
      final subjects = <Map<String, dynamic>>[];
      if (mappings is List) {
        for (final row in mappings.whereType<Map>()) {
          subjects.add(Map<String, dynamic>.from(row));
        }
      }
      final cfg = configRes.body;
      final termCount =
          int.tryParse('${cfg is Map ? (cfg['term_count'] ?? cfg['terms']) : ''}') ??
              2;
      setState(() {
        _classes = classes;
        _subjectMap = subjects;
        _termCount = termCount > 0 ? termCount : 2;
        _attClass ??= classes.isNotEmpty ? classes.first : null;
        _markClass ??= classes.isNotEmpty ? classes.first : null;
        _syncSubject();
        _loading = false;
      });
      await Future.wait([
        _loadAttendance(),
        _loadMarks(),
        _loadHomework(),
        _loadEvaluations(),
      ]);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  List<String> get _subjectsForClass {
    final selected = (_markClass ?? '').toLowerCase();
    final set = <String>{};
    for (final row in _subjectMap) {
      final cls = '${row['class_name'] ?? row['className'] ?? ''}'.toLowerCase();
      final subject = '${row['subject_name'] ?? row['subjectName'] ?? ''}';
      if (cls == selected && subject.isNotEmpty) set.add(subject);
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
    final results = await Future.wait([
      Api.getBranchJsonCached('/staff-smart/attendance', _branch, params: {
        'className': _attClass!,
        'from': _ymd(from),
        'to': _ymd(to),
      }, onCached: (d) {
        if (mounted && d is Map) {
          setState(() => _attendance = Map<String, dynamic>.from(d));
        }
      }),
      Api.getBranchJsonCached('/staff-smart/attendance-ranking', _branch, params: {
        'from': _ymd(from),
        'to': _ymd(to),
      }, onCached: (d) {
        if (mounted && d is Map) {
          setState(() => _ranking = Map<String, dynamic>.from(d));
        }
      }),
    ]);
    if (!mounted) return;
    final att = results[0];
    final rank = results[1];
    setState(() {
      _attendance = att.data ??
          (att.body is Map ? Map<String, dynamic>.from(att.body as Map) : null);
      _ranking = rank.body is Map
          ? Map<String, dynamic>.from(rank.body as Map)
          : null;
    });
  }

  Future<void> _loadMarks() async {
    if (_markClass == null) return;
    final res = await Api.getBranchJsonCached('/staff-smart/marks', _branch, params: {
      'className': _markClass!,
      'termNumber': '$_markTerm',
    }, onCached: (root) {
      if (!mounted || root is! Map) return;
      final list = root['assignments'];
      if (list is! List) return;
      setState(() {
        _markReports = list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      });
    });
    if (!mounted) return;
    final root = res.body;
    final list = root is Map ? root['assignments'] : null;
    final reports = list is List
        ? list.map((e) => Map<String, dynamic>.from(e as Map)).toList()
        : <Map<String, dynamic>>[];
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
    });
  }

  Future<void> _loadHomework() async {
    final params = <String, String>{
      if (_homeworkClass != null && _homeworkClass!.isNotEmpty)
        'className': _homeworkClass!,
      if (_homeworkFrom != null) 'from': _ymd(_homeworkFrom!),
      if (_homeworkTo != null) 'to': _ymd(_homeworkTo!),
    };
    final res = await Api.getBranchJsonCached('/staff-smart/homework', _branch, params: params, onCached: (root) {
      if (!mounted || root is! Map) return;
      final list = root['data'];
      if (list is! List) return;
      setState(() {
        _homework = list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      });
    });
    if (!mounted) return;
    final root = res.body;
    final list = root is Map ? root['data'] : null;
    setState(() {
      _homework = list is List
          ? list.map((e) => Map<String, dynamic>.from(e as Map)).toList()
          : [];
    });
  }

  Future<void> _loadEvaluations() async {
    setState(() => _evalLoading = true);
    try {
      final res = await Api.getBranchJsonCached(
        '/teacher-evaluations/submissions',
        _branch,
        onCached: (root) {
          if (!mounted || root is! Map) return;
          final list = root['data'];
          if (list is! List) return;
          setState(() {
            _evaluations = list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
          });
        },
      );
      if (!mounted) return;
      final root = res.body;
      final list = root is Map ? root['data'] : null;
      setState(() {
        _evaluations = list is List
            ? list.map((e) => Map<String, dynamic>.from(e as Map)).toList()
            : [];
        _evalLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _evalLoading = false);
    }
  }

  Future<void> _refreshCurrent() async {
    if (_view == 0) return _loadAttendance();
    if (_view == 1) return _loadMarks();
    if (_view == 2) return _loadHomework();
    return _loadEvaluations();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    if (_loading && _classes.isEmpty) return const LoadingBox(text: 'Loading reports...');
    if (_error != null && _classes.isEmpty) {
      return TabScroll(
        onRefresh: _loadAll,
        children: [EmptyBox(_error!)],
      );
    }
    return TabScroll(
      onRefresh: _refreshCurrent,
      children: [
        Segmented(
          options: const ['Attendance', 'Marks', 'Homework', 'Evaluations'],
          value: _view,
          onChanged: (value) {
            setState(() => _view = value);
            if (value == 0) _loadAttendance();
            if (value == 1) _loadMarks();
            if (value == 2) _loadHomework();
            if (value == 3) _loadEvaluations();
          },
        ),
        const SizedBox(height: 10),
        if (widget.branch == 'ALL')
          CardBox(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Icon(Icons.info_outline, size: 16, color: c.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Showing $_branch. Pick a branch at the top to switch.',
                    style: TextStyle(fontSize: 11, color: c.muted),
                  ),
                ),
              ],
            ),
          ),
        if (_view == 0) ..._attendanceView(c),
        if (_view == 1) ..._marksView(c),
        if (_view == 2) ..._homeworkView(c),
        if (_view == 3) ..._evaluationsView(c),
      ],
    );
  }

  // ------------------------------------------------------------- attendance

  List<Widget> _attendanceView(AppColors c) {
    final report = _attendance;
    final totals = report == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(report['totals'] as Map? ?? {});
    final days = report == null
        ? <Map<String, dynamic>>[]
        : ((report['days'] as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
    final students = report == null
        ? <Map<String, dynamic>>[]
        : ((report['students'] as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
    final flagged = students
        .where((s) => ((s['flags'] as List?) ?? []).isNotEmpty)
        .toList();
    final possible = students.length * _asInt(totals['schoolDays']);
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

    return [
      CardBox(
        child: Column(
          children: [
            _dropdown(_classes, _attClass, (value) {
              setState(() => _attClass = value);
              _loadAttendance();
            }),
            if ('${report?['classTeacher']?['teacher_name'] ?? ''}'.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 2),
                child: Row(
                  children: [
                    Icon(Icons.person_pin_circle_outlined, size: 14, color: c.primary),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        'Class teacher: ${report?['classTeacher']?['teacher_name']}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: c.text,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 2),
                child: Text(
                  'No class teacher assigned to this class',
                  style: TextStyle(fontSize: 10.5, color: c.muted),
                ),
              ),
            const SizedBox(height: 8),
            Segmented(
              options: const ['Day', 'Week', 'Month'],
              value: _period,
              onChanged: (value) {
                setState(() {
                  _period = value;
                  _anchor = DateTime.now();
                });
                _loadAttendance();
              },
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                IconButton(
                  icon: Icon(Icons.chevron_left, color: c.text),
                  onPressed: () => _shiftPeriod(-1),
                ),
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      setState(() => _anchor = DateTime.now());
                      _loadAttendance();
                    },
                    child: Text(
                      _rangeLabel,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: c.text),
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.chevron_right, color: c.text),
                  onPressed: () => _shiftPeriod(1),
                ),
              ],
            ),
          ],
        ),
      ),
      StatGrid(
        children: [
          StatCard(label: 'Students', value: '${totals['students'] ?? students.length}'),
          StatCard(
              label: 'Present',
              value: '${totals['present'] ?? 0}',
              valueColor: const Color(0xFF2E7D32)),
          StatCard(
              label: 'Absent',
              value: '${totals['absent'] ?? 0}',
              valueColor: const Color(0xFFC62828)),
          StatCard(
              label: 'Late',
              value: '${totals['late'] ?? 0}',
              valueColor: const Color(0xFFB26A00)),
          StatCard(
              label: 'Permission',
              value: '${totals['permission'] ?? 0}',
              valueColor: const Color(0xFF1565C0)),
          StatCard(
              label: 'Rate',
              value: '${rate.toStringAsFixed(0)}%',
              valueColor: _rateColor(rate)),
        ],
      ),
      if (report == null)
        const LoadingBox(text: 'Loading attendance...')
      else ...[
        if ((_ranking?['classes'] as List?)?.isNotEmpty == true) ...[
          const SectionTitle('Class attendance ranking'),
          CardBox(
            child: Column(
              children: ((_ranking?['classes'] as List?) ?? [])
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .map((cls) {
                final movement = _asInt(cls['movement']);
                final color = movement > 0
                    ? const Color(0xFF2E7D32)
                    : movement < 0
                        ? const Color(0xFFC62828)
                        : c.muted;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      SizedBox(
                          width: 28,
                          child: Text('#${cls['rank']}',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w900,
                                  color: c.text))),
                      Expanded(
                          child: Text('${cls['className']}',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: c.text))),
                      Text('P ${cls['present']}  A ${cls['absent']}',
                          style: TextStyle(fontSize: 9, color: c.muted)),
                      const SizedBox(width: 8),
                      Text('${_asDouble(cls['rate']).toStringAsFixed(0)}%',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                              color: _rateColor(_asDouble(cls['rate'])))),
                      SizedBox(
                        width: 50,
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
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
            child: Text(
              'Highest present rate first, compared with the previous period '
              '(${_ranking?['previousFrom']} to ${_ranking?['previousTo']}).',
              style: TextStyle(fontSize: 9.5, color: c.muted),
            ),
          ),
        ],
        if (days.isNotEmpty) ...[
          const SectionTitle('Class trend'),
          CardBox(
            child: Column(
              children: [
                _legend(c),
                const SizedBox(height: 8),
                _trend(days, c),
              ],
            ),
          ),
        ],
        if (flagged.isNotEmpty) ...[
          SectionTitle('Follow-up needed', trailing: '${flagged.length}'),
          ...flagged.map((s) => CardBox(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${s['name']}',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: c.text)),
                  subtitle: Text('${((s['flags'] as List?) ?? []).join(' · ')}',
                      style: const TextStyle(
                          fontSize: 10.5,
                          color: Color(0xFFC62828),
                          fontWeight: FontWeight.w600)),
                  trailing: Icon(Icons.chevron_right, size: 18, color: c.muted),
                  onTap: () => _showStudent(s, c),
                ),
              )),
        ],
        if (students.isEmpty)
          const EmptyBox('No students in this class')
        else ...[
        SectionTitle('Students', trailing: '${filtered.length} of ${students.length}'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _filterPill(c, 'All', 0, students.length),
            _filterPill(c, 'Absent', 2,
                students.where((s) => _asInt(s['absent']) > 0).length),
            _filterPill(c, 'Present', 1,
                students.where((s) => _asInt(s['present']) > 0).length),
            _filterPill(c, 'Late', 3,
                students.where((s) => _asInt(s['late']) > 0).length),
            _filterPill(c, 'Permission', 4,
                students.where((s) => _asInt(s['permission']) > 0).length),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: c.input,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c.line),
          ),
          child: TextField(
            style: TextStyle(fontSize: 12, color: c.text),
            decoration: InputDecoration(
              hintText: 'Search student by name...',
              hintStyle: TextStyle(fontSize: 11, color: c.muted),
              border: InputBorder.none,
              icon: Icon(Icons.search, size: 16, color: c.muted),
            ),
            onChanged: (value) => setState(() => _attSearch = value),
          ),
        ),
        const SizedBox(height: 8),
        ...filtered.map((s) {
          final studentRate = _asDouble(s['attendanceRate']);
          final color = _rateColor(studentRate);
          return CardBox(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: InkWell(
              onTap: () => _showStudent(s, c),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${s['name']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: c.text)),
                        Text(
                          'P ${s['present']} · A ${s['absent']} · L ${s['late']} · E ${s['permission']}',
                          style: TextStyle(fontSize: 10, color: c.muted),
                        ),
                      ],
                    ),
                  ),
                  Text('${studentRate.toStringAsFixed(0)}%',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          color: color)),
                  Icon(Icons.chevron_right, size: 16, color: c.muted),
                ],
              ),
            ),
          );
        }),
        ],
      ],
    ];
  }

  Widget _legend(AppColors c) {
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
                style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: c.muted)),
          ],
        );
    return Wrap(
      spacing: 10,
      runSpacing: 4,
      children: [
        item('Present', const Color(0xFF2E7D32)),
        item('Absent', const Color(0xFFD32F2F)),
        item('Late', const Color(0xFFE8872B)),
        item('Permission', const Color(0xFF1565C0)),
      ],
    );
  }

  Widget _filterPill(AppColors c, String label, int value, int count) {
    final selected = _attFilter == value;
    return GestureDetector(
      onTap: () => setState(() => _attFilter = value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? c.primary : c.input,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.line),
        ),
        child: Text('$label ($count)',
            style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                color: selected ? Colors.white : c.muted)),
      ),
    );
  }

  Widget _trend(List<Map<String, dynamic>> days, AppColors c) {
    var maxValue = 1;
    for (final day in days) {
      final total = (day['present'] ?? 0) +
          (day['absent'] ?? 0) +
          (day['late'] ?? 0) +
          (day['permission'] ?? 0);
      if (total > maxValue) maxValue = total as int;
    }
    return SizedBox(
      height: 145,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: days.map((day) {
            final p = (day['present'] as num?)?.toInt() ?? 0;
            final a = (day['absent'] as num?)?.toInt() ?? 0;
            final l = (day['late'] as num?)?.toInt() ?? 0;
            final e = (day['permission'] as num?)?.toInt() ?? 0;
            double h(int value) => maxValue == 0 ? 0 : (value / maxValue) * 96;
            return Container(
              width: 32,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Container(
                    width: 21,
                    height: 100,
                    decoration: BoxDecoration(
                        color: c.track,
                        borderRadius: BorderRadius.circular(6)),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (e > 0)
                          Container(height: h(e), color: const Color(0xFF1565C0)),
                        if (l > 0)
                          Container(height: h(l), color: const Color(0xFFE8872B)),
                        if (a > 0)
                          Container(height: h(a), color: const Color(0xFFD32F2F)),
                        if (p > 0)
                          Container(height: h(p), color: const Color(0xFF2E7D32)),
                      ],
                    ),
                  ),
                  Text(_shortDate(day['date']).split(' ').first,
                      style: TextStyle(
                          fontSize: 8,
                          fontWeight: FontWeight.w700,
                          color: c.text)),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ marks

  Widget _modeButton(AppColors c, String label, int mode) {
    final selected = _markMode == mode;
    return GestureDetector(
      onTap: () => setState(() => _markMode = mode),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: selected ? c.primary : c.track,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(label,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: selected ? Colors.white : c.muted)),
      ),
    );
  }

  List<Widget> _marksView(AppColors c) {
    final report = _markReport;
    final stats = report == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(report['stats'] as Map? ?? {});
    final components = report == null
        ? <Map<String, dynamic>>[]
        : ((report['components'] as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
    final students = report == null
        ? <Map<String, dynamic>>[]
        : ((report['students'] as List?) ?? [])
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

    return [
      CardBox(
        child: Column(
          children: [
            _dropdown(_classes, _markClass, (value) {
              setState(() {
                _markClass = value;
                _markReports = [];
                _markReport = null;
                _markSubject = null;
                _markMode = 0;
              });
              _loadMarks();
            }),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _modeButton(c, 'By Mark List', 0)),
                Expanded(child: _modeButton(c, 'By Component', 1)),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 6,
                children: List.generate(_termCount, (i) {
                  final term = i + 1;
                  return GestureDetector(
                    onTap: () {
                      setState(() => _markTerm = term);
                      _loadMarks();
                    },
                    child: Pill(
                      'Term $term',
                      color: _markTerm == term ? c.primary : c.muted,
                      bg: _markTerm == term
                          ? c.primary.withValues(alpha: 0.12)
                          : c.track,
                    ),
                  );
                }),
              ),
            ),
          ],
        ),
      ),
      if (_markReports.isEmpty && report == null)
        const LoadingBox(text: 'Loading mark report...')
      else if (_markMode == 0) ...[
        const SectionTitle('All mark lists for this class'),
        ..._markReports.map((r) {
          final s = Map<String, dynamic>.from(r['stats'] as Map? ?? {});
          final pass = _asDouble(s['passRate']);
          final complete = _asInt(s['complete']);
          final partial = _asInt(s['partial']);
          final subject = '${r['subjectName'] ?? ''}';
          return CardBox(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: InkWell(
              onTap: () {
                if (r['exists'] != true) return;
                setState(() {
                  _markSubject = subject;
                  _markReport = r;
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
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: c.text)),
                        if ('${r['teacherName'] ?? ''}'.trim().isNotEmpty)
                          Text(
                            'Teacher: ${r['teacherName']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: c.primary),
                          ),
                        Text(
                          r['exists'] == true
                              ? '$complete complete · $partial incomplete'
                              : 'No mark list yet',
                          style: TextStyle(fontSize: 9.5, color: c.muted),
                        ),
                      ],
                    ),
                  ),
                  if (r['exists'] == true)
                    Text('Pass ${pass.toStringAsFixed(0)}%',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            color: _rateColor(pass))),
                  Icon(Icons.chevron_right, size: 16, color: c.muted),
                ],
              ),
            ),
          );
        }),
      ] else if (report == null || report['exists'] != true)
        const EmptyBox('No mark list for this class, subject and term')
      else ...[
        _dropdown(
          _markReports
              .where((r) => r['exists'] == true)
              .map((r) => '${r['subjectName'] ?? ''}')
              .toList(),
          _markSubject,
          (value) {
            setState(() {
              _markSubject = value;
              _markReport = _markReports.firstWhere(
                (r) => r['subjectName'] == value,
                orElse: () => <String, dynamic>{},
              );
            });
          },
          hint: 'Subject',
        ),
        if ('${report?['teacherName'] ?? ''}'.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 2),
            child: Row(
              children: [
                Icon(Icons.person_pin_circle_outlined, size: 14, color: c.primary),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    'Subject teacher: ${report?['teacherName']}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: c.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        StatGrid(
          children: [
            StatCard(
                label: 'Average',
                value: _asInt(stats['complete']) > 0
                    ? '${stats['average'] ?? 0}'
                    : '-'),
            StatCard(
                label: 'Pass rate',
                value: _asInt(stats['complete']) > 0
                    ? '${passRate.toStringAsFixed(0)}%'
                    : '-',
                valueColor: _rateColor(passRate)),
            StatCard(
                label: 'Highest',
                value: _asInt(stats['complete']) > 0
                    ? '${stats['highest'] ?? 0}'
                    : '-',
                valueColor: const Color(0xFF2E7D32)),
            StatCard(
                label: 'Lowest',
                value: _asInt(stats['complete']) > 0
                    ? '${stats['lowest'] ?? 0}'
                    : '-',
                valueColor: const Color(0xFFC62828)),
            StatCard(
                label: 'Complete',
                value: '${stats['complete'] ?? 0}',
                valueColor: const Color(0xFF2E7D32)),
            StatCard(
                label: 'Incomplete',
                value: '${stats['partial'] ?? 0}',
                valueColor: const Color(0xFFB26A00)),
          ],
        ),
        if (_asInt(stats['complete']) == 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'No student has all components filled yet. Incomplete students are not graded as Poor.',
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFFB26A00)),
            ),
          ),
        const SectionTitle('Component performance'),
        ...components.map((component) {
          final rate = ((component['rate'] as num?) ?? 0).toDouble();
          final entered = _asInt(component['markedCount']);
          final low = component['low'] == true && entered > 0;
          final color = low
              ? const Color(0xFFC62828)
              : _rateColor(rate);
          return CardBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                        child: Text(
                            '${component['name']}'.replaceAll('_', ' '),
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: c.text))),
                    if (low)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Pill('LOW',
                            color: const Color(0xFFC62828),
                            bg: const Color(0xFFFDECEC)),
                      ),
                    Text(
                        entered > 0
                            ? '${_asDouble(component['average']).toStringAsFixed(2)} out of ${_asDouble(component['max']).toStringAsFixed(0)}'
                            : 'No scores',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: entered > 0 ? color : c.muted)),
                  ],
                ),
                const SizedBox(height: 5),
                BarTrack(value: entered > 0 ? rate / 100 : 0, color: color, height: 8),
                const SizedBox(height: 3),
                Text(
                  entered > 0
                      ? '${rate.toStringAsFixed(1)}% of maximum · $entered entered · Highest ${component['highest']} · Lowest ${component['lowest']}'
                      : 'No student entered this component',
                  style: TextStyle(fontSize: 9, color: c.muted),
                ),
              ],
            ),
          );
        }),
        SectionTitle('Students', trailing: '${students.length}'),
        if (students.isEmpty)
          const EmptyBox('No students in this class')
        else
        ...students.map((student) {
          final total = ((student['total'] as num?) ?? 0).toDouble();
          final marked = student['marked'] == true;
          final complete = student['complete'] == true;
          final color = !marked
              ? c.muted
              : !complete
                  ? const Color(0xFFB26A00)
                  : _rateColor(total);
          return CardBox(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: InkWell(
              onTap: () => _showMarkStudent(student, c),
              child: Row(
                children: [
                  SizedBox(
                    width: 46,
                    child: Text(marked ? total.toStringAsFixed(1) : '-',
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            color: color)),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${student['studentName']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: c.text)),
                        if (marked && !complete)
                          Text(
                            '${student['componentsEntered'] ?? 0} of ${student['componentsRequired'] ?? 0} components filled',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFB26A00)),
                          )
                        else if (((student['lowComponents'] as List?) ?? [])
                            .isNotEmpty)
                          Text(
                            'Low: ${((student['lowComponents'] as List?) ?? []).join(', ')}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFC62828)),
                          ),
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
      ],
    ];
  }

  // --------------------------------------------------------------- homework

  List<Widget> _homeworkView(AppColors c) {
    return [
      CardBox(
        child: Column(
          children: [
            Row(
              children: [
                Icon(Icons.assignment_outlined, size: 16, color: c.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Homework report',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: c.text)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _dropdown(
              ['All classes', ..._classes],
              _homeworkClass ?? 'All classes',
              (value) {
                setState(() => _homeworkClass = value == 'All classes' ? null : value);
                _loadHomework();
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _dateBox('From', _homeworkFrom, c, (date) {
                  setState(() => _homeworkFrom = date);
                  _loadHomework();
                })),
                const SizedBox(width: 8),
                Expanded(child: _dateBox('To', _homeworkTo, c, (date) {
                  setState(() => _homeworkTo = date);
                  _loadHomework();
                })),
              ],
            ),
          ],
        ),
      ),
      if (_homework.isNotEmpty)
        StatGrid(
          children: [
            StatCard(label: 'Homework', value: '${_homework.length}'),
            StatCard(
              label: 'Students scored',
              value: '${_homework.fold<int>(0, (s, e) => s + _asInt(e['score_count']))}',
            ),
            StatCard(
              label: 'Average',
              value: () {
                final scored = _homework.where((e) => _asInt(e['score_count']) > 0).toList();
                if (scored.isEmpty) return '-';
                final avg = scored.fold<double>(
                      0,
                      (s, e) => s + _asDouble(e['average_score']),
                    ) /
                    scored.length;
                return avg.toStringAsFixed(1);
              }(),
              valueColor: const Color(0xFF2E7D32),
            ),
            StatCard(
              label: 'Zero scores',
              value: '${_homework.fold<int>(0, (s, e) => s + _asInt(e['zero_count']))}',
              valueColor: const Color(0xFFC62828),
            ),
          ],
        ),
      if (_homework.isEmpty)
        const EmptyBox('No homework for these filters')
      else
        ..._homework.map((item) => CardBox(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: InkWell(
                onTap: () => _showHomework(item, c),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                          color: c.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10)),
                      child: Icon(Icons.menu_book_rounded,
                          size: 20, color: c.primary),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${item['title']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: c.text)),
                          Text(
                            '${item['class_name']} · ${item['subject_name']} · ${_fullDate(item['homework_date'])}',
                            style: TextStyle(fontSize: 10, color: c.muted),
                          ),
                          Text(
                            'Max ${item['max_score']} · ${item['score_count']} scored · Avg ${item['average_score']} · ${item['zero_count']} zero',
                            style: TextStyle(fontSize: 9, color: c.muted),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, size: 18, color: c.muted),
                  ],
                ),
              ),
            )),
    ];
  }

  List<Widget> _evaluationsView(AppColors c) {
    final q = _evalSearch.trim().toLowerCase();
    final rows = _evaluations.where((e) {
      if (q.isEmpty) return true;
      final hay = '${e['teacher_name']} ${e['form_name']} ${e['subject']} ${e['subject_class']}'
          .toLowerCase();
      return hay.contains(q);
    }).toList();
    final teachers = _evaluations
        .map((e) => '${e['teacher_name'] ?? ''}'.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    final percentages = _evaluations
        .map((e) => _asDouble(e['percentage']))
        .where((p) => p > 0)
        .toList();
    final average = percentages.isEmpty
        ? 0.0
        : percentages.reduce((a, b) => a + b) / percentages.length;

    return [
      StatGrid(
        children: [
          StatCard(label: 'Evaluations', value: '${_evaluations.length}'),
          StatCard(label: 'Teachers', value: '${teachers.length}'),
          StatCard(
            label: 'Average score',
            value: percentages.isEmpty ? '-' : '${average.toStringAsFixed(1)}%',
            valueColor: _rateColor(average),
          ),
        ],
      ),
      CardBox(
        child: Column(
          children: [
            Row(
              children: [
                Icon(Icons.rate_review_outlined, size: 16, color: c.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Teacher evaluation report',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: c.text,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: c.input,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.line),
              ),
              child: TextField(
                style: TextStyle(fontSize: 12, color: c.text),
                decoration: InputDecoration(
                  hintText: 'Search teacher or form...',
                  hintStyle: TextStyle(fontSize: 11, color: c.muted),
                  border: InputBorder.none,
                  icon: Icon(Icons.search, size: 16, color: c.muted),
                ),
                onChanged: (v) => setState(() => _evalSearch = v),
              ),
            ),
          ],
        ),
      ),
      if (_evalLoading && _evaluations.isEmpty)
        const LoadingBox(text: 'Loading evaluations...')
      else if (rows.isEmpty)
        const EmptyBox('No teacher evaluations saved yet')
      else
        ...rows.map((e) {
          final percentage = _asDouble(e['percentage']);
          final color = _rateColor(percentage);
          final grade = '${e['rating_label'] ?? e['grade'] ?? ''}'.trim();
          final subject = '${e['subject'] ?? ''}'.trim();
          final subjectClass = '${e['subject_class'] ?? ''}'.trim();
          return CardBox(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${e['teacher_name'] ?? 'Teacher'}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: c.text,
                        ),
                      ),
                    ),
                    Pill(
                      grade.isEmpty ? '${percentage.toStringAsFixed(1)}%' : grade,
                      color: color,
                      bg: color.withValues(alpha: 0.12),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${percentage.toStringAsFixed(1)}%',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        color: color,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '${e['form_name'] ?? 'Evaluation'}',
                  style: TextStyle(fontSize: 10.5, color: c.muted),
                ),
                if (subject.isNotEmpty || subjectClass.isNotEmpty)
                  Text(
                    [subject, subjectClass].where((x) => x.isNotEmpty).join(' · '),
                    style: TextStyle(fontSize: 9.5, color: c.muted),
                  ),
                const SizedBox(height: 4),
                Text(
                  '${_fullDate(e['evaluation_date'] ?? e['date'] ?? e['created_at'])}'
                  '${e['total_score'] != null && e['max_score'] != null ? ' · ${e['total_score']} / ${e['max_score']}' : ''}',
                  style: TextStyle(fontSize: 9.5, color: c.muted),
                ),
                if ('${e['note'] ?? ''}'.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '${e['note']}',
                    style: TextStyle(
                      fontSize: 10,
                      fontStyle: FontStyle.italic,
                      color: c.text,
                    ),
                  ),
                ],
              ],
            ),
          );
        }),
    ];
  }

  Widget _dateBox(
      String label, DateTime? value, AppColors c, ValueChanged<DateTime?> onPick) {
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
            color: c.input,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: c.line)),
        child: Row(
          children: [
            Icon(Icons.event, size: 14, color: c.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(value == null ? label : EthiopianDate.formatLong(value),
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: c.text)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dropdown(
    List<String> items,
    String? value,
    ValueChanged<String?> onChanged, {
    String? hint,
  }) {
    final c = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(
          color: c.input,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.line)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          value: value,
          hint: Text(hint ?? 'Select',
              style: TextStyle(fontSize: 12, color: c.muted)),
          items: items
              .map((item) => DropdownMenuItem(
                  value: item,
                  child: Text(item,
                      style: TextStyle(fontSize: 12, color: c.text))))
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  void _showStudent(Map<String, dynamic> student, AppColors c) {
    final records = ((student['records'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.card,
      builder: (ctx) => Container(
        height: MediaQuery.of(ctx).size.height * 0.72,
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${student['name']}',
                style: TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w900, color: c.text)),
            Text(
              '${student['totalMarked']} marked · ${((student['attendanceRate'] as num?) ?? 0).toStringAsFixed(1)}%',
              style: TextStyle(fontSize: 11, color: c.muted),
            ),
            if (((student['flags'] as List?) ?? []).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('${((student['flags'] as List?) ?? []).join(' · ')}',
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFC62828))),
              ),
            const SizedBox(height: 10),
            const Text('Exact dates',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
            Expanded(
              child: records.isEmpty
                  ? const EmptyBox('No marked days')
                  : ListView.separated(
                      itemCount: records.length,
                      separatorBuilder: (_, __) =>
                          Divider(height: 1, color: c.line),
                      itemBuilder: (_, index) {
                        final record = records[index];
                        final status = '${record['status']}';
                        final color = status == 'present'
                            ? const Color(0xFF2E7D32)
                            : status == 'absent'
                                ? const Color(0xFFC62828)
                                : status == 'late'
                                    ? const Color(0xFFB26A00)
                                    : const Color(0xFF1565C0);
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(_fullDate(record['date']),
                              style: TextStyle(fontSize: 12, color: c.text)),
                          trailing: Pill(status.toUpperCase(), color: color),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _showMarkStudent(Map<String, dynamic> student, AppColors c) {
    final scores = ((student['scores'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.card,
      builder: (ctx) => Container(
        height: MediaQuery.of(ctx).size.height * 0.7,
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${student['studentName']}',
                style: TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w900, color: c.text)),
            Text(
              student['marked'] == true
                  ? 'Total ${student['total']} / 100 · ${student['grade']}'
                  : 'Not marked',
              style: TextStyle(fontSize: 11, color: c.muted),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: ListView.separated(
                itemCount: scores.length,
                separatorBuilder: (_, __) => Divider(height: 1, color: c.line),
                itemBuilder: (_, index) {
                  final score = scores[index];
                  final value = ((score['value'] as num?) ?? 0).toDouble();
                  final max = ((score['max'] as num?) ?? 0).toDouble();
                  final low = score['low'] == true && student['marked'] == true;
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${score['name']}',
                        style: TextStyle(fontSize: 12, color: c.text)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${value.toStringAsFixed(1)} / ${max.toStringAsFixed(0)}',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: low
                                  ? const Color(0xFFC62828)
                                  : c.text),
                        ),
                        if (low)
                          const Padding(
                            padding: EdgeInsets.only(left: 6),
                            child: Icon(Icons.flag,
                                size: 13, color: Color(0xFFC62828)),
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

  Future<void> _showHomework(Map<String, dynamic> item, AppColors c) async {
    Map<String, dynamic>? detail;
    String? error;
    final res = await Api.getBranchJson(
      '/staff-smart/homework/${item['id']}',
      _branch,
    );
    if (res.ok) {
      final body = res.body;
      if (body is Map && body['data'] is Map) {
        detail = Map<String, dynamic>.from(body['data'] as Map);
      }
    } else {
      error = res.errorMessage ?? 'Could not load scores';
    }
    if (!mounted) return;
    final scores = ((detail?['scores'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final max = _asDouble(detail?['max_score'] ?? item['max_score']);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.card,
      builder: (ctx) => Container(
        height: MediaQuery.of(ctx).size.height * 0.75,
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${item['title']}',
                style: TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w900, color: c.text)),
            Text(
              '${item['class_name']} · ${item['subject_name']} · ${_fullDate(item['homework_date'])} · Max ${max.toStringAsFixed(0)}',
              style: TextStyle(fontSize: 11, color: c.muted),
            ),
            if ((detail?['image_data']?.toString() ?? '').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: _homeworkImage('${detail!['image_data']}'),
              ),
            const SizedBox(height: 10),
            if (error != null)
              Text(error,
                  style: const TextStyle(color: Color(0xFFC62828)))
            else if (scores.isEmpty)
              const EmptyBox('No scores entered yet')
            else
              Expanded(
                child: ListView.separated(
                  itemCount: scores.length,
                  separatorBuilder: (_, __) => Divider(height: 1, color: c.line),
                  itemBuilder: (_, index) {
                    final score = scores[index];
                    final value = _asDouble(score['score']);
                    final grade = '${score['grade'] ?? ''}';
                    final color = grade == 'Call parent' || grade == 'Poor'
                        ? const Color(0xFFC62828)
                        : grade == 'Not Bad'
                            ? const Color(0xFFB26A00)
                            : const Color(0xFF2E7D32);
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${score['student_name']}',
                          style: TextStyle(fontSize: 12, color: c.text)),
                      subtitle: Text(_fullDate(score['score_date']),
                          style: TextStyle(fontSize: 9.5, color: c.muted)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${value.toStringAsFixed(value.truncateToDouble() == value ? 0 : 1)} / ${max.toStringAsFixed(0)}',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w900,
                                color: c.text),
                          ),
                          const SizedBox(width: 7),
                          Pill(grade, color: color),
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
}
