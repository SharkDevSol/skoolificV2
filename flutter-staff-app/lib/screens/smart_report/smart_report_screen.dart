import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_provider.dart';
import '../../core/services/smart_service.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/page_header.dart';

/// Smart attendance + mark-list reports for teachers.
class SmartReportScreen extends StatefulWidget {
  const SmartReportScreen({super.key});

  @override
  State<SmartReportScreen> createState() => _SmartReportScreenState();
}

class _SmartReportScreenState extends State<SmartReportScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;

  // Attendance
  int _period = 1; // 0 day, 1 week, 2 month
  DateTime _anchor = DateTime.now();
  String? _className;
  bool _attLoading = false;
  String? _attError;
  Map<String, dynamic>? _att;
  String _search = '';
  int _attFilter = 0; // 0 all, 1 present, 2 absent, 3 late, 4 permission

  // Marks
  int _markMode = 0; // 0 = By Mark List, 1 = By Component
  String? _markClass;
  int _markTerm = 1;
  String? _markSubject;
  bool _marksLoading = false;
  bool _marksLoadedOnce = false;
  String? _marksError;
  int _markTermCount = 2;
  List<Map<String, dynamic>> _markReports = [];

  static const List<String> _monthNames = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
    final prov = Provider.of<AppProvider>(context, listen: false);
    _className = prov.selectedClass ??
        (prov.assignedClasses.isNotEmpty ? prov.assignedClasses.first : null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadAttendance();
      _loadMarkTermCount();
      _loadMarksIfReady();
    });
  }

  Future<void> _loadMarkTermCount() async {
    final n = await SmartService.termCount();
    if (!mounted) return;
    setState(() => _markTermCount = n > 0 ? n : 1);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final prov = Provider.of<AppProvider>(context);
    if (prov.assignedClasses.isNotEmpty &&
        (_className == null || !prov.assignedClasses.contains(_className))) {
      _className = prov.assignedClasses.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadAttendance();
      });
    }
    _loadMarksIfReady();
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  List<TeacherAssignment> get _assignments =>
      Provider.of<AppProvider>(context, listen: false).markAssignments;

  String get _teacherName {
    final prov = Provider.of<AppProvider>(context, listen: false);
    final profileName = prov.profile?.name.trim() ?? '';
    if (profileName.isNotEmpty) return profileName;
    return prov.user?.name.trim() ?? '';
  }

  bool _isClassTeacherFor(String? className) {
    if (className == null || className.trim().isEmpty) return false;
    final prov = Provider.of<AppProvider>(context, listen: false);
    if (!prov.isClassTeacher) return false;
    final target = className.trim().toLowerCase();
    return prov.assignedClasses.any((c) => c.trim().toLowerCase() == target);
  }

  List<String> get _markClasses {
    final prov = Provider.of<AppProvider>(context, listen: false);
    final set = <String>{};
    for (final assignment in _assignments) {
      if (assignment.className.trim().isNotEmpty) set.add(assignment.className);
    }
    // A class teacher (attendance/homeroom teacher) can open every mark list
    // of the class even without a subject assignment in that class.
    if (prov.isClassTeacher) {
      for (final c in prov.assignedClasses) {
        if (c.trim().isNotEmpty) set.add(c);
      }
    }
    final list = set.toList()..sort();
    return list;
  }

  List<int> get _markTerms {
    final set = <int>{};
    for (final assignment in _assignments) {
      if (assignment.className == _markClass) set.add(assignment.termNumber);
    }
    if (_markClass == null) {
      for (final assignment in _assignments) set.add(assignment.termNumber);
    }
    if (_isClassTeacherFor(_markClass)) {
      for (var t = 1; t <= _markTermCount; t++) set.add(t);
    }
    final list = set.toList()..sort();
    return list.isEmpty ? [1] : list;
  }

  List<String> get _markSubjects {
    final set = <String>{};
    for (final report in _markReports) {
      final name = '${report['subjectName'] ?? ''}'.trim();
      if (name.isNotEmpty) set.add(name);
    }
    final list = set.toList()..sort();
    return list;
  }

  Map<String, dynamic>? get _selectedMarkReport {
    for (final report in _markReports) {
      if ('${report['subjectName'] ?? ''}' == _markSubject) return report;
    }
    return _markReports.isNotEmpty ? _markReports.first : null;
  }

  void _loadMarksIfReady() {
    final prov = Provider.of<AppProvider>(context, listen: false);
    final hasClassTeacherClasses = prov.isClassTeacher && prov.assignedClasses.isNotEmpty;
    if ((_assignments.isEmpty && !hasClassTeacherClasses) || _marksLoadedOnce || _marksLoading) {
      return;
    }
    final classes = _markClasses;
    if (classes.isEmpty) return;
    _marksLoadedOnce = true;
    final preferred = prov.selectedClass;
    _markClass ??= (preferred != null && classes.contains(preferred)) ? preferred : classes.first;
    final terms = _markTerms;
    if (!terms.contains(_markTerm)) _markTerm = terms.first;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadMarks();
    });
  }

  String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _shortDate(String value) {
    final d = DateTime.tryParse(value);
    if (d == null) return value;
    return '${d.day.toString().padLeft(2, '0')} ${_monthNames[d.month - 1].substring(0, 3)}';
  }

  String _fullDate(String value) {
    final d = DateTime.tryParse(value);
    if (d == null) return value;
    return '${d.day.toString().padLeft(2, '0')} ${_monthNames[d.month - 1]} ${d.year}';
  }

  String _weekday(String value) {
    final d = DateTime.tryParse(value);
    if (d == null) return '';
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return names[(d.weekday + 6) % 7];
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
    if (_period == 0) return _fullDate(_ymd(from));
    if (_period == 1) {
      return '${_shortDate(_ymd(from))} - ${_shortDate(_ymd(to))} ${to.year}';
    }
    return '${_monthNames[from.month - 1]} ${from.year}';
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

  void _setPeriod(int period) {
    if (_period == period) return;
    setState(() {
      _period = period;
      _anchor = DateTime.now();
    });
    _loadAttendance();
  }

  Future<void> _loadAttendance() async {
    if (_className == null) return;
    final (from, to) = _range();
    setState(() {
      _attLoading = true;
      _attError = null;
    });
    try {
      final report = await SmartService.attendance(
        className: _className!,
        from: _ymd(from),
        to: _ymd(to),
      );
      if (!mounted) return;
      setState(() {
        _att = report;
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
    final className = _markClass;
    if (className == null) return;
    final classTeacher = _isClassTeacherFor(className);
    final teacherName = _teacherName;
    setState(() {
      _marksLoading = true;
      _marksError = null;
    });
    try {
      final reports = await SmartService.marks(
        className: className,
        termNumber: _markTerm,
        teacherName: teacherName.isEmpty ? null : teacherName,
      );
      if (!mounted) return;
      // Extra client-side guard: a subject teacher only sees the mark lists
      // assigned to them; a class teacher sees every mark list of the class.
      final visible = classTeacher
          ? reports
          : reports.where((report) {
              final subject = '${report['subjectName'] ?? ''}'.trim();
              if (subject.isEmpty) return false;
              return _assignments.any((a) =>
                  a.className.trim().toLowerCase() == className.trim().toLowerCase() &&
                  a.subjectName.trim().toLowerCase() == subject.toLowerCase());
            }).toList();
      final subjects = visible
          .map((report) => '${report['subjectName'] ?? ''}')
          .where((name) => name.isNotEmpty)
          .toList();
      setState(() {
        _markReports = visible;
        if (_markSubject == null || !subjects.contains(_markSubject)) {
          _markSubject = subjects.isNotEmpty ? subjects.first : null;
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            const PageHeader(
              title: 'Analysis',
              icon: Icons.insights,
            ),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              decoration: BoxDecoration(
                color: theme.brightness == Brightness.dark
                    ? const Color(0xFF1E1E1E)
                    : AppColors.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppColors.border),
              ),
              child: TabBar(
                controller: _tab,
                indicator: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(14),
                ),
                indicatorSize: TabBarIndicatorSize.tab,
                labelColor: Colors.white,
                unselectedLabelColor: AppColors.textSecondary,
                labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                tabs: const [
                  Tab(text: 'Attendance'),
                  Tab(text: 'Mark List'),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                controller: _tab,
                children: [
                  _attendanceView(),
                  _marksView(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --------------------------------------------------------------- attendance

  Widget _attendanceView() {
    final prov = Provider.of<AppProvider>(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 30),
      children: [
        AppCard(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: _className,
                        hint: const Text('Select class', style: TextStyle(fontSize: 13)),
                        items: prov.assignedClasses
                            .map((c) => DropdownMenuItem(
                                  value: c,
                                  child: Text(c,
                                      style: const TextStyle(
                                          fontSize: 13, fontWeight: FontWeight.w800)),
                                ))
                            .toList(),
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() => _className = value);
                          _loadAttendance();
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${prov.assignedClasses.length} class${prov.assignedClasses.length == 1 ? '' : 'es'}',
                      style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  _periodChip('Day', 0),
                  _periodChip('Week', 1),
                  _periodChip('Month', 2),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left, size: 20),
                    onPressed: () => _shiftPeriod(-1),
                  ),
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        setState(() => _anchor = DateTime.now());
                        _loadAttendance();
                      },
                      child: Column(
                        children: [
                          Text(_rangeLabel,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w800)),
                          const Text('Tap for current period',
                              style: TextStyle(
                                  fontSize: 9, color: AppColors.textSecondary)),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right, size: 20),
                    onPressed: () => _shiftPeriod(1),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (_attLoading)
          const Padding(
            padding: EdgeInsets.all(40),
            child: Center(child: AppLoadingIndicator()),
          )
        else if (_attError != null)
          _errorCard(_attError!, _loadAttendance)
        else if (_att == null)
          const EmptyState(
              icon: Icons.how_to_reg_outlined, message: 'No attendance data yet')
        else
          ..._attendanceBody(_att!),
      ],
    );
  }

  Widget _periodChip(String label, int period) {
    final selected = _period == period;
    return GestureDetector(
      onTap: () => _setPeriod(period),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: selected ? Colors.white : AppColors.textSecondary,
          ),
        ),
      ),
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
    final schoolDayCount = (totals['schoolDays'] as num?)?.toInt() ??
        (report['schoolDays'] as List?)?.length ??
        0;
    final markedDays = (totals['markedDays'] as num?)?.toInt() ?? days.length;
    final present = (totals['present'] as num?)?.toInt() ?? 0;
    final possible = students.length * schoolDayCount;
    final rate = (totals['attendanceRate'] as num?)?.toDouble() ??
        (possible > 0
            ? ((present / possible) * 100).clamp(0, 100).toDouble()
            : 0.0);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    bool matchesFilter(Map<String, dynamic> student) {
      final value = switch (_attFilter) {
        1 => (student['present'] as num?)?.toInt() ?? 0,
        2 => (student['absent'] as num?)?.toInt() ?? 0,
        3 => (student['late'] as num?)?.toInt() ?? 0,
        4 => (student['permission'] as num?)?.toInt() ?? 0,
        _ => 1,
      };
      return _attFilter == 0 || value > 0;
    }

    final filtered = students
        .where((s) => (s['name'] ?? '')
            .toString()
            .toLowerCase()
            .contains(_search.toLowerCase()))
        .where(matchesFilter)
        .toList();
    final flagged = students
        .where((s) => ((s['flags'] as List?) ?? []).isNotEmpty)
        .toList();

    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _stat('Students', '${totals['students'] ?? students.length}',
              AppColors.primary),
          _stat('Present', '$present', AppColors.success),
          _stat('Absent', '${totals['absent'] ?? 0}', AppColors.danger),
          _stat('Late', '${totals['late'] ?? 0}', AppColors.warning),
          _stat('Permission', '${totals['permission'] ?? 0}', AppColors.info),
        ],
      ),
      const SizedBox(height: 8),
      AppCard(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Row(
          children: [
            Icon(Icons.calculate_outlined, size: 18, color: _rateColor(rate)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Attendance rate: ${rate.toStringAsFixed(0)}%',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          color: _rateColor(rate))),
                  Text(
                    '$present present out of $possible expected '
                    '($schoolDayCount school days · $markedDays marked)',
                    style: const TextStyle(
                        fontSize: 10, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      if (days.isNotEmpty) ...[
        const SizedBox(height: 14),
        const Text('Daily summary',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
        const SizedBox(height: 3),
        const Text('Each bar is one school day. The table shows the exact counts.',
            style: TextStyle(fontSize: 10, color: AppColors.textSecondary)),
        const SizedBox(height: 8),
        AppCard(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
          child: Column(
            children: [
              _trendLegend(),
              const SizedBox(height: 10),
              _dayTrend(days),
              const Divider(height: 18, color: AppColors.border),
              _dailyHeader(),
              ...days.map(_dailyRow),
            ],
          ),
        ),
      ],
      if (flagged.isNotEmpty) ...[
        const SizedBox(height: 14),
        Row(
          children: [
            const Icon(Icons.warning_amber_rounded,
                size: 18, color: AppColors.danger),
            const SizedBox(width: 6),
            Text('Follow-up needed (${flagged.length})',
                style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppColors.danger)),
          ],
        ),
        const SizedBox(height: 8),
        ...flagged.map((s) => AppCard(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              onTap: () => _showStudentDetail(s),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${s['name']}',
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 3),
                        Text(
                          ((s['flags'] as List?) ?? []).join(' · '),
                          style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppColors.danger),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right,
                      size: 18, color: AppColors.textMuted),
                ],
              ),
            )),
      ],
      const SizedBox(height: 14),
      Row(
        children: [
          const Text('Students',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
          const Spacer(),
          Text('${filtered.length} of ${students.length}',
              style: const TextStyle(
                  fontSize: 10, color: AppColors.textSecondary)),
        ],
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          _attFilterChip('All', 0, students.length),
          _attFilterChip(
              'Absent',
              2,
              students
                  .where((s) => ((s['absent'] as num?)?.toInt() ?? 0) > 0)
                  .length),
          _attFilterChip(
              'Present',
              1,
              students
                  .where((s) => ((s['present'] as num?)?.toInt() ?? 0) > 0)
                  .length),
          _attFilterChip(
              'Late',
              3,
              students
                  .where((s) => ((s['late'] as num?)?.toInt() ?? 0) > 0)
                  .length),
          _attFilterChip(
              'Permission',
              4,
              students
                  .where(
                      (s) => ((s['permission'] as num?)?.toInt() ?? 0) > 0)
                  .length),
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
        onChanged: (value) => setState(() => _search = value),
      ),
      const SizedBox(height: 8),
      if (filtered.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(
              child: Text('No student matches this filter',
                  style: TextStyle(color: AppColors.textSecondary))),
        )
      else
        ...filtered.map((s) => _studentRow(s)),
    ];
  }

  Widget _attFilterChip(String label, int value, int count) {
    final selected = _attFilter == value;
    return GestureDetector(
      onTap: () => setState(() => _attFilter = value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text('$label ($count)',
            style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: selected ? Colors.white : AppColors.textSecondary)),
      ),
    );
  }

  Widget _trendLegend() {
    Widget item(String label, Color color) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 9,
              height: 9,
              decoration:
                  BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
            ),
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

  Widget _dailyHeader() => const Padding(
        padding: EdgeInsets.only(bottom: 4),
        child: Row(
          children: [
            Expanded(
                child: Text('Date',
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textSecondary))),
            SizedBox(
                width: 28,
                child: Text('P',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: AppColors.success))),
            SizedBox(
                width: 28,
                child: Text('A',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: AppColors.danger))),
            SizedBox(
                width: 28,
                child: Text('L',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: AppColors.warning))),
            SizedBox(
                width: 28,
                child: Text('E',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: AppColors.info))),
          ],
        ),
      );

  Widget _dailyRow(Map<String, dynamic> day) {
    final date = '${day['date'] ?? ''}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text('${_shortDate(date)} · ${_weekday(date)}',
                style: const TextStyle(
                    fontSize: 10, fontWeight: FontWeight.w700)),
          ),
          SizedBox(
              width: 28,
              child: Text('${day['present'] ?? 0}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: AppColors.success))),
          SizedBox(
              width: 28,
              child: Text('${day['absent'] ?? 0}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: AppColors.danger))),
          SizedBox(
              width: 28,
              child: Text('${day['late'] ?? 0}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: AppColors.warning))),
          SizedBox(
              width: 28,
              child: Text('${day['permission'] ?? 0}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: AppColors.info))),
        ],
      ),
    );
  }

  Widget _dayTrend(List<Map<String, dynamic>> days) {
    int maxValue = 1;
    for (final day in days) {
      final total = ['present', 'absent', 'late', 'permission']
          .fold<int>(0, (sum, k) => sum + ((day[k] as num?)?.toInt() ?? 0));
      if (total > maxValue) maxValue = total;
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
            double h(int value) => maxValue == 0 ? 0 : (value / maxValue) * 100;
            final date = (day['date'] ?? '').toString();

            return Container(
              width: 34,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Container(
                    width: 22,
                    height: 110,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceAlt,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (e > 0)
                          Container(height: h(e), color: AppColors.info),
                        if (l > 0)
                          Container(height: h(l), color: AppColors.warning),
                        if (a > 0)
                          Container(height: h(a), color: AppColors.danger),
                        if (p > 0)
                          Container(
                            height: h(p),
                            decoration: BoxDecoration(
                              color: AppColors.success,
                              borderRadius: const BorderRadius.only(
                                bottomLeft: Radius.circular(6),
                                bottomRight: Radius.circular(6),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(_shortDate(date).split(' ').first,
                      style: const TextStyle(
                          fontSize: 8, fontWeight: FontWeight.w700)),
                  Text(_weekday(date),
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

  Widget _studentComparison(List<Map<String, dynamic>> students) {
    final sorted = [...students]
      ..sort((a, b) => ((a['attendanceRate'] as num?) ?? 0)
          .toDouble()
          .compareTo(((b['attendanceRate'] as num?) ?? 0).toDouble()));
    final lowest = sorted.take(10).toList();
    if (lowest.isEmpty) {
      return const Text('No marked attendance in this period',
          style: TextStyle(fontSize: 12, color: AppColors.textSecondary));
    }
    return Column(
      children: lowest.map((s) {
        final rate = ((s['attendanceRate'] as num?) ?? 0).toDouble();
        final color = rate >= 85
            ? AppColors.success
            : rate >= 70
                ? AppColors.warning
                : AppColors.danger;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              SizedBox(
                width: 98,
                child: Text('${s['name']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 10, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: (rate / 100).clamp(0, 1),
                    minHeight: 8,
                    backgroundColor: AppColors.surfaceAlt,
                    valueColor: AlwaysStoppedAnimation<Color>(color),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 38,
                child: Text('${rate.toStringAsFixed(0)}%',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: color)),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _studentRow(Map<String, dynamic> student) {
    final rate = ((student['attendanceRate'] as num?) ?? 0).toDouble();
    final color = rate >= 85
        ? AppColors.success
        : rate >= 70
            ? AppColors.warning
            : AppColors.danger;
    final flags = (student['flags'] as List?) ?? [];

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      child: AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        onTap: () => _showStudentDetail(student),
        child: Row(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: color.withOpacity(0.12),
              child: Text(
                '${student['name']}'.isNotEmpty
                    ? '${student['name']}'.substring(0, 1).toUpperCase()
                    : '?',
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w900, color: color),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${student['name']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      _tinyPill('P ${student['present'] ?? 0}', AppColors.success),
                      const SizedBox(width: 5),
                      _tinyPill('A ${student['absent'] ?? 0}', AppColors.danger),
                      const SizedBox(width: 5),
                      _tinyPill('L ${student['late'] ?? 0}', AppColors.warning),
                      const SizedBox(width: 5),
                      _tinyPill('E ${student['permission'] ?? 0}', AppColors.info),
                      if (flags.isNotEmpty) ...[
                        const SizedBox(width: 5),
                        const Icon(Icons.flag, size: 12, color: AppColors.danger),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('${rate.toStringAsFixed(0)}%',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        color: color)),
                Text('${student['present'] ?? 0} present',
                    style: const TextStyle(
                        fontSize: 8, color: AppColors.textMuted)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showStudentDetail(Map<String, dynamic> student) {
    final records = ((student['records'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final flags = (student['flags'] as List?) ?? [];
    final rate = ((student['attendanceRate'] as num?) ?? 0).toDouble();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(ctx).size.height * 0.82,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1A1A1A) : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(4)),
              ),
            ),
            const SizedBox(height: 14),
            Text('${student['name']}',
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            Text(
                '${student['present'] ?? 0} present · ${rate.toStringAsFixed(1)}% attendance',
                style: const TextStyle(
                    fontSize: 12, color: AppColors.textSecondary)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _stat('Present', '${student['present'] ?? 0}', AppColors.success),
                _stat('Absent', '${student['absent'] ?? 0}', AppColors.danger),
                _stat('Late', '${student['late'] ?? 0}', AppColors.warning),
                _stat('Permission', '${student['permission'] ?? 0}', AppColors.info),
              ],
            ),
            if (flags.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.dangerSoft,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: flags
                      .map((f) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text('• $f',
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.danger)),
                          ))
                      .toList(),
                ),
              ),
            ],
            const SizedBox(height: 12),
            const Text('Exact dates',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Expanded(
              child: records.isEmpty
                  ? const Center(
                      child: Text('No marked days in this period',
                          style: TextStyle(color: AppColors.textSecondary)))
                  : ListView.separated(
                      itemCount: records.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, color: AppColors.border),
                      itemBuilder: (_, index) {
                        final record = records[index];
                        final status = '${record['status']}';
                        final color = _statusColor(status);
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(
                            radius: 14,
                            backgroundColor: color.withOpacity(0.14),
                            child: Icon(_statusIcon(status),
                                size: 14, color: color),
                          ),
                          title: Text(_fullDate('${record['date']}'),
                              style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700)),
                          subtitle: Text(_weekday('${record['date']}'),
                              style: const TextStyle(fontSize: 10)),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: color.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(status.toUpperCase(),
                                style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w900,
                                    color: color)),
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

  Color _statusColor(String status) {
    switch (status) {
      case 'present':
        return AppColors.success;
      case 'absent':
        return AppColors.danger;
      case 'late':
        return AppColors.warning;
      default:
        return AppColors.info;
    }
  }

  IconData _statusIcon(String status) {
    switch (status) {
      case 'present':
        return Icons.check;
      case 'absent':
        return Icons.close;
      case 'late':
        return Icons.schedule;
      default:
        return Icons.event_busy;
    }
  }

  // -------------------------------------------------------------------- marks

  Widget _marksView() {
    if (_markClasses.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          SizedBox(height: 60),
          EmptyState(
            icon: Icons.assignment_outlined,
            message:
                'No mark-list assignments yet.\nAsk the admin to assign you a subject and class.',
          ),
        ],
      );
    }

    final classes = _markClasses;
    final terms = _markTerms;
    final report = _selectedMarkReport;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 30),
      children: [
        AppCard(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: _markClass,
                    hint: const Text('Select class'),
                    items: classes
                        .map((c) => DropdownMenuItem(
                              value: c,
                              child: Text(c,
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800)),
                            ))
                        .toList(),
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        _markClass = value;
                        final nextTerms = _markTerms;
                        if (!nextTerms.contains(_markTerm)) {
                          _markTerm = nextTerms.first;
                        }
                        _markReports = [];
                        _markSubject = null;
                      });
                      _loadMarks();
                    },
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Wrap(
                spacing: 5,
                children: terms.map((term) {
                  final selected = _markTerm == term;
                  return GestureDetector(
                    onTap: () {
                      if (selected) return;
                      setState(() {
                        _markTerm = term;
                        _markReports = [];
                        _markSubject = null;
                      });
                      _loadMarks();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: selected
                            ? AppColors.primary
                            : AppColors.surfaceAlt,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text('Term $term',
                          style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: selected
                                  ? Colors.white
                                  : AppColors.textSecondary)),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (_marksLoading)
          const Padding(
            padding: EdgeInsets.all(40),
            child: Center(child: AppLoadingIndicator()),
          )
        else if (_marksError != null)
          _errorCard(_marksError!, _loadMarks)
        else if (_markReports.isEmpty)
          const EmptyState(
            icon: Icons.assignment_late_outlined,
            message: 'No mark lists for this class and term yet.',
          )
        else ...[
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.surfaceAlt,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                _markModeButton('By Mark List', 0),
                _markModeButton('By Component', 1),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (_markMode == 0)
            ..._markListBody()
          else if (report != null && report['exists'] == true)
            ..._marksBody(report)
          else
            const EmptyState(
              icon: Icons.assignment_late_outlined,
              message: 'This subject has no mark list for the selected term.',
            ),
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
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: selected ? AppColors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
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
    final reports =
        _markReports.where((report) => report['exists'] == true).toList();
    if (reports.isEmpty) {
      return const [
        EmptyState(
          icon: Icons.assignment_late_outlined,
          message: 'No mark lists have been created for this class and term.',
        ),
      ];
    }
    return [
      const Text('All mark lists for this class',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      const Text('Tap a mark list to see every component.',
          style: TextStyle(fontSize: 10, color: AppColors.textSecondary)),
      const SizedBox(height: 8),
      ...reports.map((report) {
        final stats = Map<String, dynamic>.from(report['stats'] as Map? ?? {});
        final subject = '${report['subjectName'] ?? ''}';
        final average = ((stats['average'] as num?) ?? 0).toDouble();
        final passRate = ((stats['passRate'] as num?) ?? 0).toDouble();
        final complete = (stats['complete'] as num?)?.toInt() ?? 0;
        final partial = (stats['partial'] as num?)?.toInt() ?? 0;
        final low = (stats['lowComponents'] as List?) ?? [];
        return Container(
          margin: const EdgeInsets.only(bottom: 7),
          child: AppCard(
            padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
            onTap: () {
              setState(() {
                _markSubject = subject;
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
                      const SizedBox(height: 3),
                      Text(
                        '$complete complete · $partial incomplete · '
                        '${low.length} weak component(s)',
                        style: const TextStyle(
                            fontSize: 10, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('Average ${average.toStringAsFixed(1)}',
                        style: const TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w800)),
                    Text('Pass ${passRate.toStringAsFixed(0)}%',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: _rateColor(passRate))),
                  ],
                ),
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
        .toList();
    final lowFirst = [...students]..sort((a, b) {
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
      Row(
        children: [
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                isExpanded: true,
                value: _markSubject,
                hint: const Text('Subject'),
                items: _markSubjects
                    .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                    .toList(),
                onChanged: (value) {
                  setState(() => _markSubject = value);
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
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _stat('Average', complete > 0 ? '${stats['average'] ?? 0}' : '-',
              AppColors.primary),
          _stat('Pass rate',
              complete > 0 ? '${passRate.toStringAsFixed(0)}%' : '-',
              _rateColor(passRate)),
          _stat('Highest', complete > 0 ? '${stats['highest'] ?? 0}' : '-',
              AppColors.success),
          _stat('Lowest', complete > 0 ? '${stats['lowest'] ?? 0}' : '-',
              AppColors.danger),
          _stat('Complete', '$complete', AppColors.success),
          _stat('Incomplete', '${stats['partial'] ?? 0}', AppColors.warning),
        ],
      ),
      if (complete == 0)
        const Padding(
          padding: EdgeInsets.only(top: 4, bottom: 4),
          child: Text(
            'No student has all components filled yet. Incomplete students are not graded as Poor.',
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.warning),
          ),
        ),
      const SizedBox(height: 12),
      const Text('Component performance',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
      const SizedBox(height: 3),
      const Text('Only entered scores are counted. Blank cells are not zeros.',
          style: TextStyle(fontSize: 10, color: AppColors.textSecondary)),
      const SizedBox(height: 8),
      ...components.map((component) => _componentCard(component)),
      const SizedBox(height: 8),
      Row(
        children: [
          const Icon(Icons.flag_outlined, size: 16, color: AppColors.warning),
          const SizedBox(width: 6),
          Text(
              'Flagged: ${(stats['lowStudents'] ?? 0)} below pass, '
              '${(stats['lowComponents'] as List?)?.length ?? 0} weak component(s)',
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary)),
        ],
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          const Text('Students (lowest first)',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
          const Spacer(),
          Text('${students.length} students',
              style: const TextStyle(
                  fontSize: 10, color: AppColors.textSecondary)),
        ],
      ),
      const SizedBox(height: 8),
      ...lowFirst.map((student) => _markStudentRow(student)),
    ];
  }

  Widget _componentCard(Map<String, dynamic> component) {
    final rate = ((component['rate'] as num?) ?? 0).toDouble();
    final markedCount = (component['markedCount'] as num?)?.toInt() ?? 0;
    final low = component['low'] == true && markedCount > 0;
    final name = _prettyName('${component['name']}');
    final max = ((component['max'] as num?) ?? 0).toDouble();
    final average = ((component['average'] as num?) ?? 0).toDouble();
    final color = low
        ? AppColors.danger
        : rate >= 85
            ? AppColors.success
            : rate >= 60
                ? AppColors.warning
                : AppColors.primary;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(name,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w800)),
                ),
                if (low)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.dangerSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text('LOW',
                        style: TextStyle(
                            fontSize: 8,
                            fontWeight: FontWeight.w900,
                            color: AppColors.danger)),
                  ),
                Text(
                    markedCount > 0
                        ? '${average.toStringAsFixed(2)} out of ${max.toStringAsFixed(0)}'
                        : 'No scores',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        color: markedCount > 0 ? color : AppColors.textMuted)),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: markedCount > 0 ? (rate / 100).clamp(0, 1) : 0,
                minHeight: 8,
                backgroundColor: AppColors.surfaceAlt,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                Text(
                    markedCount > 0
                        ? '${rate.toStringAsFixed(1)}% of maximum · $markedCount entered'
                        : 'No student entered this component',
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary)),
                const Spacer(),
                if (markedCount > 0)
                  Text(
                      'Highest ${component['highest']} · Lowest ${component['lowest']}',
                      style: const TextStyle(
                          fontSize: 9, color: AppColors.textSecondary)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _prettyName(String value) {
    final text = value.replaceAll('_', ' ').trim();
    if (text.isEmpty) return value;
    return text
        .split(RegExp(r'\s+'))
        .map((word) => word.isEmpty
            ? word
            : '${word[0].toUpperCase()}${word.substring(1)}')
        .join(' ');
  }

  Widget _markStudentRow(Map<String, dynamic> student) {
    final total = ((student['total'] as num?) ?? 0).toDouble();
    final marked = student['marked'] == true;
    final complete = student['complete'] == true;
    final grade = complete ? '${student['grade'] ?? ''}' : (marked ? 'Incomplete' : '');
    final lowComponents = (student['lowComponents'] as List?) ?? [];
    final entered = (student['componentsEntered'] as num?)?.toInt() ?? 0;
    final required = (student['componentsRequired'] as num?)?.toInt() ?? 0;
    final color = !marked
        ? AppColors.textMuted
        : !complete
            ? AppColors.warning
            : total >= 85
                ? AppColors.success
                : total >= 60
                    ? AppColors.warning
                    : AppColors.danger;

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      child: AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        onTap: () => _showMarkStudentDetail(student),
        child: Row(
          children: [
            SizedBox(
              width: 42,
              child: Text(marked ? total.toStringAsFixed(1) : '-',
                  style: TextStyle(
                      fontSize: 15,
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
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700)),
                  if (marked && !complete)
                    Text('$entered of $required components filled',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w600,
                            color: AppColors.warning))
                  else if (lowComponents.isNotEmpty)
                    Text('Low: ${lowComponents.take(2).join(', ')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w600,
                            color: AppColors.danger))
                  else if (marked && student['weakestComponent'] != null)
                    Text('Weakest: ${_prettyName('${student['weakestComponent']}')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 9, color: AppColors.textSecondary)),
                ],
              ),
            ),
            if (marked)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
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
  }

  void _showMarkStudentDetail(Map<String, dynamic> student) {
    final scores = ((student['scores'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final total = ((student['total'] as num?) ?? 0).toDouble();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(ctx).size.height * 0.75,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1A1A1A) : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(4)),
              ),
            ),
            const SizedBox(height: 14),
            Text('${student['studentName']}',
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            Text(
                student['marked'] == true
                    ? (student['complete'] == true
                        ? 'Total ${total.toStringAsFixed(1)} out of 100 · ${student['grade']}'
                        : 'Incomplete: ${student['componentsEntered'] ?? 0} of ${student['componentsRequired'] ?? 0} components filled')
                    : 'Not marked yet',
                style: const TextStyle(
                    fontSize: 12, color: AppColors.textSecondary)),
            const SizedBox(height: 14),
            Expanded(
              child: ListView.separated(
                itemCount: scores.length,
                separatorBuilder: (_, __) =>
                    const Divider(height: 1, color: AppColors.border),
                itemBuilder: (_, index) {
                  final score = scores[index];
                  final value = ((score['value'] as num?) ?? 0).toDouble();
                  final max = ((score['max'] as num?) ?? 0).toDouble();
                  final rate = ((score['percentage'] as num?) ?? 0).toDouble();
                  final low = score['low'] == true && student['marked'] == true;
                  final color = low
                      ? AppColors.danger
                      : rate >= 85
                          ? AppColors.success
                          : rate >= 60
                              ? AppColors.warning
                              : AppColors.primary;
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(_prettyName('${score['name']}'),
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700)),
                            ),
                            Text('${value.toStringAsFixed(1)} / ${max.toStringAsFixed(0)}',
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w900,
                                    color: color)),
                            if (low) ...[
                              const SizedBox(width: 6),
                              const Icon(Icons.flag,
                                  size: 13, color: AppColors.danger),
                            ],
                          ],
                        ),
                        const SizedBox(height: 5),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(5),
                          child: LinearProgressIndicator(
                            value: (rate / 100).clamp(0, 1),
                            minHeight: 6,
                            backgroundColor: AppColors.surfaceAlt,
                            valueColor: AlwaysStoppedAnimation<Color>(color),
                          ),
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

  // ------------------------------------------------------------------ helpers

  Color _rateColor(double rate) {
    if (rate >= 85) return AppColors.success;
    if (rate >= 70) return AppColors.warning;
    return AppColors.danger;
  }

  Widget _stat(String label, String value, Color color) => Container(
        width: 94,
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withOpacity(0.22)),
        ),
        child: Column(
          children: [
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w900, color: color)),
            const SizedBox(height: 2),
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

  Widget _tinyPill(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 8, fontWeight: FontWeight.w800, color: color)),
      );

  Widget _errorCard(String message, Future<void> Function() retry) => AppCard(
        color: AppColors.dangerSoft,
        child: Column(
          children: [
            const Icon(Icons.error_outline, color: AppColors.danger),
            const SizedBox(height: 8),
            Text(message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 12, color: AppColors.danger)),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: retry,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Try again'),
            ),
          ],
        ),
      );
}
