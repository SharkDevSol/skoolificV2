import 'dart:convert';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'api.dart';
import 'native_common.dart';
import 'theme.dart';
import 'l10n.dart';

const _green = Color(0xFF107C41);
const _red = Color(0xFFD64545);
const _blue = Color(0xFF2563EB);
const _orange = Color(0xFFD97706);

String _apiErrorText(dynamic res, String fallback) {
  final m = res.map;
  if (m != null) {
    final raw = m['error'];
    String err = '';
    if (raw is Map) {
      err = (raw['message'] ?? raw['error'] ?? raw['details'] ?? '').toString();
    } else if (raw != null) {
      err = raw.toString();
    }
    final msg = (m['message'] ?? '').toString();
    final details = (m['details'] ?? '').toString();
    final detail = details.isNotEmpty ? details : (msg.isNotEmpty ? msg : '');
    if (detail.isNotEmpty && (!err.isNotEmpty || detail != err)) return detail;
    if (err.isNotEmpty) return err;
  }
  return errorText(res, fallback);
}

// ===========================================================================
// Register Student (dynamic form from class columns, real POST)
// ===========================================================================
class RegisterStudentNative extends StatefulWidget {
  const RegisterStudentNative({super.key, required this.branch});
  final String branch;
  @override
  State<RegisterStudentNative> createState() => _RegisterStudentNativeState();
}

class _RegisterStudentNativeState extends State<RegisterStudentNative> {
  bool _loading = true;
  bool _colsLoading = false;
  bool _saving = false;
  String? _error;
  String? _success;
  Map<String, dynamic> _credentials = {};
  List<String> _classes = [];
  String? _className;
  List<Map<String, dynamic>> _columns = [];
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, String> _selectValues = {};
  bool _existingGuardian = false;
  bool _guardianChecking = false;
  String? _guardianFoundName;
  String? _guardianMessage;
  Timer? _guardianDebounce;

  static const _excluded = {
    'id', 'school_id', 'class_id', 'image_student', 'username', 'password',
    'guardian_username', 'guardian_password', 'is_active', 'is_free',
    'exemption_type', 'exemption_reason', 'warning', 'student_type', 'class',
    'registration_fee_type', 'without_registration_fee',
  };

  @override
  void initState() {
    super.initState();
    _loadClasses();
  }

  @override
  void dispose() {
    _guardianDebounce?.cancel();
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _showFormError(String message) {
    if (!mounted) return;
    setState(() { _saving = false; _error = message; });
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const T('Could not register student', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
        content: SingleChildScrollView(child: T(message, style: const TextStyle(fontSize: 13, height: 1.4))),
        actions: [
          FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const T('OK')),
        ],
      ),
    );
  }

  void _onGuardianPhoneChanged() {
    _guardianDebounce?.cancel();
    _guardianDebounce = Timer(const Duration(milliseconds: 500), _lookupGuardian);
  }

  Future<void> _lookupGuardian() async {
    final ctl = _controllers['guardian_phone'];
    final phone = ctl?.text.trim() ?? '';
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length < 7) {
      if (!mounted) return;
      setState(() { _guardianChecking = false; _guardianFoundName = null; _guardianMessage = null; });
      return;
    }
    if (!mounted) return;
    setState(() { _guardianChecking = true; _guardianMessage = null; });
    final res = await Api.getBranchJson('/students/search-guardian/${Uri.encodeComponent(phone)}', widget.branch);
    if (!mounted) return;
    if (res.status == 200 && res.map != null) {
      final name = (res.map!['guardian_name'] ?? '').toString().trim();
      setState(() {
        _guardianChecking = false;
        _guardianFoundName = name.isEmpty ? null : name;
        final nameCtl = _controllers['guardian_name'];
        if (_existingGuardian && nameCtl != null) nameCtl.text = name;
        _guardianMessage = null;
      });
    } else if (res.status == 404) {
      setState(() {
        _guardianChecking = false;
        _guardianFoundName = null;
        _guardianMessage = _existingGuardian ? 'No guardian found with this phone number. Register as a new guardian.' : null;
      });
    } else {
      setState(() {
        _guardianChecking = false;
        _guardianMessage = _existingGuardian ? errorText(res, 'Could not search guardian') : null;
      });
    }
  }

  void _useExistingGuardian() {
    setState(() => _existingGuardian = true);
    final nameCtl = _controllers['guardian_name'];
    if (nameCtl != null && (_guardianFoundName ?? '').isNotEmpty) nameCtl.text = _guardianFoundName!;
  }

  Future<void> _loadClasses() async {
    setState(() { _loading = true; _error = null; });
    final res = await Api.getBranchJson('/students/classes', widget.branch);
    if (!mounted) return;
    if (res.status == 200) {
      final raw = res.body;
      final names = raw is List ? raw.map((e) => e.toString()).toList() : <String>[];
      setState(() {
        _classes = names;
        _loading = false;
      });
      if (names.isNotEmpty) await _loadColumns(names.first);
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not load classes'); });
    }
  }

  Future<void> _loadColumns(String className) async {
    setState(() {
      _className = className;
      _colsLoading = true;
      _columns = [];
      _error = null;
      _success = null;
      _credentials = {};
      for (final c in _controllers.values) {
        c.dispose();
      }
      _controllers.clear();
      _selectValues.clear();
      _guardianFoundName = null;
      _guardianMessage = null;
      _guardianChecking = false;
    });
    final res = await Api.getBranchJson('/students/columns/${Uri.encodeComponent(className)}', widget.branch);
    if (!mounted) return;
    if (res.status == 200 && res.body is List) {
      final cols = asListOfMaps(res.body).where((c) => !_excluded.contains(c['column_name'])).toList();
      for (final c in cols) {
        final name = c['column_name'].toString();
        if (name == 'gender' || name == 'guardian_relation' || name == 'old_or_new') {
          _selectValues[name] = name == 'gender' ? 'Male' : (name == 'guardian_relation' ? 'Guardian' : 'Old');
        } else {
          _controllers[name] = TextEditingController();
        }
      }
      final gp = _controllers['guardian_phone'];
      if (gp != null) gp.addListener(_onGuardianPhoneChanged);
      setState(() {
        _columns = cols;
        _colsLoading = false;
      });
    } else {
      setState(() {
        _colsLoading = false;
        _error = errorText(res, 'Could not load registration form for $className');
      });
    }
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (_className == null) return;
    final missing = <String>[];
    for (final c in _columns) {
      final name = c['column_name'].toString();
      final required = c['is_nullable'] == 'NO';
      final val = name == 'gender' || name == 'guardian_relation' || name == 'old_or_new' ? (_selectValues[name] ?? '') : (_controllers[name]?.text.trim() ?? '');
      if (required && val.isEmpty && name != 'old_or_new') missing.add(prettyKey(name));
    }
    if (missing.isNotEmpty) {
      _showFormError('Please fill required fields: ${missing.join(', ')}');
      return;
    }
    if (_existingGuardian && (_guardianFoundName ?? '').isEmpty) {
      _showFormError('This phone number is not registered. Choose New Guardian or check the number.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _success = null;
      _credentials = {};
    });
    final fields = <String, String>{'class': _className!, 'isGuardianExisting': _existingGuardian ? 'yes' : 'no'};
    if (_existingGuardian && (_guardianFoundName ?? '').isNotEmpty) fields['guardian_name'] = _guardianFoundName!;
    for (final c in _columns) {
      final name = c['column_name'].toString();
      final value = name == 'gender' || name == 'guardian_relation' || name == 'old_or_new' ? (_selectValues[name] ?? '') : (_controllers[name]?.text.trim() ?? '');
      if (name == 'guardian_name' && _existingGuardian && (_guardianFoundName ?? '').isNotEmpty) continue;
      if (value.isNotEmpty) fields[name] = value;
    }
    final res = await Api.postMultipartBranch('/students/add-student', widget.branch, fields);
    if (!mounted) return;
    setState(() => _saving = false);
    if (res.ok && res.map != null && res.map!['error'] == null) {
      final m = res.map!;
      setState(() {
        _success = 'Student registered successfully. Login credentials were generated automatically.';
        _credentials = {
          'Student username': m['student_username'] ?? m['username'] ?? '-',
          'Student password': m['student_password'] ?? m['password'] ?? '-',
          'Guardian username': m['guardian_username'] ?? '-',
          'Guardian password': m['guardian_password'] ?? '-',
        };
        for (final c in _controllers.values) {
          c.clear();
        }
      });
      showSnack(context, 'Student added successfully');
    } else {
      _showFormError(_apiErrorText(res, 'Could not register student'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
      children: [
        NativePageHeader(title: 'Register Student', subtitle: 'Branch: ${widget.branch} · New student registration with automatic credentials', icon: Icons.person_add_alt_1_rounded),
        if (_loading)
          const PageCard(child: LoadingState(message: 'Loading registration form...'))
        else if (_classes.isEmpty)
          const PageCard(child: EmptyState(title: 'No classes configured', subtitle: 'Create classes in the web form builder first', icon: Icons.class_rounded))
        else ...[
          PageCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: _className,
                  decoration: InputDecoration(labelText: tr('Register in class'), prefixIcon: Icon(Icons.class_rounded)),
                  items: _classes.map((c) => DropdownMenuItem(value: c, child: T(c))).toList(),
                  onChanged: (v) { if (v != null && v != _className) _loadColumns(v); },
                ),
                const SizedBox(height: 8),
                T('Fields marked * are required. Registration number, username and password are generated by the server.', style: TextStyle(fontSize: 11, color: muted)),
              ],
            ),
          ),
          if (_colsLoading)
            const PageCard(child: LoadingState(message: 'Loading class fields...'))
          else
            PageCard(
              child: Column(
                children: [
                  if (_controllers.containsKey('guardian_phone')) ...[
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            label: T('New Guardian', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: !_existingGuardian ? Colors.white : text)),
                            selected: !_existingGuardian,
                            onSelected: (_) => setState(() { _existingGuardian = false; _guardianMessage = null; }),
                            selectedColor: AppColors.primary,
                            showCheckmark: false,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ChoiceChip(
                            label: T('Existing Guardian', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: _existingGuardian ? Colors.white : text)),
                            selected: _existingGuardian,
                            onSelected: (_) => _useExistingGuardian(),
                            selectedColor: AppColors.primary,
                            showCheckmark: false,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  ..._columns.map((c) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _field(c, dark),
                      )),
                  if (_error != null) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(color: _red.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                      child: T(_error!, style: const TextStyle(color: _red, fontSize: 12)),
                    ),
                  ],
                  if (_success != null) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(11),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(color: _green.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [const Icon(Icons.check_circle_rounded, color: _green, size: 18), const SizedBox(width: 6), Expanded(child: T(_success!, style: const TextStyle(color: _green, fontSize: 12, fontWeight: FontWeight.w800)))]),
                          if (_credentials.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            ..._credentials.entries.map((e) => Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 2),
                                  child: Row(
                                    children: [
                                      Expanded(child: T(e.key, style: TextStyle(fontSize: 11.5, color: muted))),
                                      SelectableText(e.value.toString(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: text)),
                                    ],
                                  ),
                                )),
                          ],
                        ],
                      ),
                    ),
                  ],
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _submit,
                      style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13))),
                      icon: _saving ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.save_rounded, size: 19),
                      label: T(_saving ? 'Saving...' : 'Register Student', style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  Widget _field(Map<String, dynamic> c, bool dark) {
    final name = c['column_name'].toString();
    final type = c['data_type'].toString().toLowerCase();
    final required = c['is_nullable'] == 'NO';
    final label = '${prettyKey(name)}${required ? ' *' : ''}';
    if (name == 'gender' || name == 'guardian_relation' || name == 'old_or_new') {
      final options = name == 'gender' ? ['Male', 'Female'] : (name == 'guardian_relation' ? ['Guardian', 'Father', 'Mother', 'Brother', 'Sister', 'Other'] : ['Old', 'New']);
      return DropdownButtonFormField<String>(
        initialValue: _selectValues[name],
        decoration: InputDecoration(labelText: label),
        items: options.map((o) => DropdownMenuItem(value: o, child: T(o))).toList(),
        onChanged: (v) => setState(() => _selectValues[name] = v ?? options.first),
      );
    }
    final machineError = name == 'smachine_id' && (_error ?? '').toLowerCase().contains('machine id') ? _error : null;
    final field = TextFormField(
      controller: _controllers[name],
      keyboardType: type.contains('int') || type.contains('number') || name == 'phone' || name == 'guardian_phone' ? TextInputType.phone : TextInputType.text,
      decoration: InputDecoration(
        labelText: label,
        hintText: name == 'smachine_id' ? 'Unique machine ID (optional)' : (name == 'guardian_phone' ? '09xxxxxxxx' : null),
        helperText: name == 'guardian_phone' ? tr('Type the guardian phone number to check existing guardian') : null,
        errorText: machineError,
        errorMaxLines: 4,
      ),
      onChanged: name == 'smachine_id' && _error != null ? (_) => setState(() => _error = null) : null,
      onFieldSubmitted: name == 'guardian_phone' ? (_) => _lookupGuardian() : null,
    );
    if (name != 'guardian_phone') return field;
    final found = (_guardianFoundName ?? '').isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        field,
        if (_guardianChecking)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(children: [
              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 8),
              T('Checking guardian...', style: TextStyle(fontSize: 11, color: AppColors.muted(dark))),
            ]),
          ),
        if (found && _existingGuardian)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(color: _green.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(9)),
            child: Row(children: [
              const Icon(Icons.check_circle_rounded, color: _green, size: 17),
              const SizedBox(width: 6),
              Expanded(child: T('Existing guardian found: ${_guardianFoundName!}', style: const TextStyle(color: _green, fontSize: 11.5, fontWeight: FontWeight.w800))),
            ]),
          ),
        if (found && !_existingGuardian)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(color: _orange.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(9)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                T('This phone number is already registered. Guardian: ${_guardianFoundName!}', style: TextStyle(color: _orange, fontSize: 11.5, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  children: [
                    TextButton(
                      onPressed: _useExistingGuardian,
                      style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 28)),
                      child: T('Use Existing Guardian', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (_guardianMessage != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: T(_guardianMessage!, style: const TextStyle(color: _red, fontSize: 11.2, fontWeight: FontWeight.w700)),
          ),
      ],
    );
  }
}

// ===========================================================================
// Register Staff (dynamic form from staff columns, real POST)
// ===========================================================================
class RegisterStaffNative extends StatefulWidget {
  const RegisterStaffNative({super.key, required this.branch});
  final String branch;
  @override
  State<RegisterStaffNative> createState() => _RegisterStaffNativeState();
}

class _RegisterStaffNativeState extends State<RegisterStaffNative> {
  static const staffTypes = ['Teachers', 'Supportive Staff', 'Administrative Staff', 'Finance'];
  String _staffType = 'Teachers';
  String? _className;
  List<String> _classes = [];
  List<Map<String, dynamic>> _columns = [];
  bool _loading = true;
  bool _colsLoading = false;
  bool _saving = false;
  String? _error;
  String? _success;
  Map<String, String> _result = {};
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, String> _selectValues = {};
  final Map<String, bool> _boolValues = {};

  static const _excluded = {'id', 'global_staff_id', 'staff_id', 'image_staff'};

  @override
  void initState() {
    super.initState();
    _loadClasses(_staffType);
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _clearForm() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    _controllers.clear();
    _selectValues.clear();
    _boolValues.clear();
  }

  Future<void> _loadClasses(String staffType) async {
    setState(() {
      _staffType = staffType;
      _className = null;
      _classes = [];
      _columns = [];
      _loading = true;
      _error = null;
      _success = null;
      _result = {};
      _clearForm();
    });
    final res = await Api.getBranchJson('/staff/classes', widget.branch, params: {'staffType': staffType});
    if (!mounted) return;
    if (res.status == 200) {
      final names = res.body is List ? (res.body as List).map((e) => e.toString()).toList() : <String>[];
      setState(() {
        _classes = names;
        _loading = false;
      });
      if (names.isNotEmpty) await _loadColumns(names.first);
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not load staff registration forms'); });
    }
  }

  Future<void> _loadColumns(String className) async {
    setState(() {
      _className = className;
      _colsLoading = true;
      _columns = [];
      _error = null;
      _success = null;
      _result = {};
      _clearForm();
    });
    final res = await Api.getBranchJson('/staff/columns/${Uri.encodeComponent(_staffType)}/${Uri.encodeComponent(className)}', widget.branch);
    if (!mounted) return;
    if (res.status == 200 && res.body is List) {
      final cols = asListOfMaps(res.body).where((c) => !_excluded.contains(c['column_name']) && c['data_type'] != 'upload').toList();
      for (final c in cols) {
        final name = c['column_name'].toString();
        final type = c['data_type'].toString().toLowerCase();
        final options = c['options'] is List ? (c['options'] as List).map((e) => e.toString()).toList() : <String>[];
        if (type == 'select' && options.isNotEmpty) {
          _selectValues[name] = options.contains('Teacher') && name == 'role'
              ? 'Teacher'
              : (name == 'staff_work_time' && options.contains('Full Time')
                  ? 'Full Time'
                  : (name == 'staff_enrollment_type' && options.contains('Permanent') ? 'Permanent' : options.first));
        } else if (type == 'checkbox' || type == 'boolean') {
          _boolValues[name] = name == 'is_active';
        } else {
          _controllers[name] = TextEditingController();
        }
      }
      setState(() {
        _columns = cols;
        _colsLoading = false;
      });
    } else {
      setState(() {
        _colsLoading = false;
        _error = errorText(res, 'Could not load staff form fields');
      });
    }
  }

  Future<void> _submit() async {
    if (_saving || _className == null) return;
    final missing = <String>[];
    for (final c in _columns) {
      final name = c['column_name'].toString();
      final required = c['required'] == true || c['is_nullable'] == 'NO';
      final type = c['data_type'].toString().toLowerCase();
      final val = type == 'select' ? (_selectValues[name] ?? '') : (type == 'checkbox' || type == 'boolean' ? '${_boolValues[name] ?? false}' : (_controllers[name]?.text.trim() ?? ''));
      if (required && (val.isEmpty || val == 'false')) missing.add(prettyKey(name));
    }
    if (missing.isNotEmpty) {
      setState(() => _error = 'Please fill required fields: ${missing.join(', ')}');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _success = null;
      _result = {};
    });
    final fields = <String, String>{
      'staffType': _staffType,
      'class': _className!,
      'uploadFields': '[]',
    };
    for (final c in _columns) {
      final name = c['column_name'].toString();
      final type = c['data_type'].toString().toLowerCase();
      final val = type == 'select' ? (_selectValues[name] ?? '') : (type == 'checkbox' || type == 'boolean' ? '${_boolValues[name] ?? false}' : (_controllers[name]?.text.trim() ?? ''));
      if (val.isNotEmpty) fields[name] = val;
    }
    final res = await Api.postMultipartBranch('/staff/add-staff', widget.branch, fields);
    if (!mounted) return;
    setState(() => _saving = false);
    if (res.ok && res.map != null && res.map!['error'] == null) {
      final m = res.map!;
      final creds = m['userCredentials'] is Map ? asMap(m['userCredentials']) : <String, dynamic>{};
      setState(() {
        _success = 'Staff member registered successfully.';
        _result = {
          if (creds['username'] != null) 'Username': creds['username'].toString(),
          if (creds['password'] != null) 'Password': creds['password'].toString(),
          if (m['teacherData'] is Map && asMap(m['teacherData'])['globalStaffId'] != null) 'Staff ID': asMap(m['teacherData'])['globalStaffId'].toString(),
        };
        for (final c in _controllers.values) {
          c.clear();
        }
      });
      showSnack(context, 'Staff added successfully');
    } else {
      setState(() => _error = errorText(res, 'Could not register staff'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
      children: [
        NativePageHeader(title: 'Register Staff', subtitle: 'Branch: ${widget.branch} · New staff registration', icon: Icons.group_add_rounded),
        PageCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              T('Staff type', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: text)),
              const SizedBox(height: 7),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: staffTypes.map((t) {
                  final selected = _staffType == t;
                  return ChoiceChip(
                    label: T(t, style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w700, color: selected ? Colors.white : text)),
                    selected: selected,
                    onSelected: (_) { if (!selected) _loadClasses(t); },
                    selectedColor: AppColors.primary,
                    backgroundColor: AppColors.scaffold(dark),
                    side: BorderSide(color: selected ? AppColors.primary : AppColors.line(dark)),
                    showCheckmark: false,
                  );
                }).toList(),
              ),
              if (_classes.isNotEmpty) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _className,
                  decoration: InputDecoration(labelText: tr('Registration form / class'), prefixIcon: Icon(Icons.class_rounded)),
                  items: _classes.map((c) => DropdownMenuItem(value: c, child: T(c))).toList(),
                  onChanged: (v) { if (v != null && v != _className) _loadColumns(v); },
                ),
              ],
            ],
          ),
        ),
        if (_loading || _colsLoading)
          const PageCard(child: LoadingState(message: 'Loading staff form...'))
        else if (_classes.isEmpty)
          PageCard(child: EmptyState(title: 'No registration form for $_staffType', subtitle: 'Create the staff registration form in the web Staff Form Builder first.', icon: Icons.group_add_rounded))
        else
          PageCard(
            child: Column(
              children: [
                ..._columns.map((c) => Padding(padding: const EdgeInsets.only(bottom: 10), child: _field(c, dark))),
                if (_error != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(color: _red.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                    child: T(_error!, style: const TextStyle(color: _red, fontSize: 12)),
                  ),
                ],
                if (_success != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(color: _green.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [const Icon(Icons.check_circle_rounded, color: _green, size: 18), const SizedBox(width: 6), Expanded(child: T(_success!, style: const TextStyle(color: _green, fontSize: 12, fontWeight: FontWeight.w800)))]),
                        if (_result.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          ..._result.entries.map((e) => Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: Row(children: [Expanded(child: T(e.key, style: TextStyle(fontSize: 11.5, color: muted))), SelectableText(e.value, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: text))]),
                              )),
                        ],
                      ],
                    ),
                  ),
                ],
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _submit,
                    style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13))),
                    icon: _saving ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.save_rounded, size: 19),
                    label: T(_saving ? 'Saving...' : 'Register Staff', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _field(Map<String, dynamic> c, bool dark) {
    final name = c['column_name'].toString();
    final type = c['data_type'].toString().toLowerCase();
    final required = c['required'] == true || c['is_nullable'] == 'NO';
    final label = '${prettyKey(name)}${required ? ' *' : ''}';
    final options = c['options'] is List ? (c['options'] as List).map((e) => e.toString()).toList() : <String>[];
    if (type == 'select' && options.isNotEmpty) {
      return DropdownButtonFormField<String>(
        initialValue: _selectValues[name],
        decoration: InputDecoration(labelText: label),
        items: options.map((o) => DropdownMenuItem(value: o, child: T(o))).toList(),
        onChanged: (v) => setState(() => _selectValues[name] = v ?? options.first),
      );
    }
    if (type == 'checkbox' || type == 'boolean') {
      return SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: T(label, style: TextStyle(fontSize: 12.5, color: AppColors.text(dark))),
        value: _boolValues[name] ?? false,
        onChanged: (v) => setState(() => _boolValues[name] = v),
      );
    }
    return TextFormField(
      controller: _controllers[name],
      keyboardType: type == 'number' || name == 'phone' ? TextInputType.number : TextInputType.text,
      decoration: InputDecoration(labelText: label, hintText: name == 'machine_id' ? 'Unique machine ID (optional)' : (name == 'phone' ? '09xxxxxxxx' : null)),
    );
  }
}

// ===========================================================================
// List Students (real class student roster)
// ===========================================================================
class ListStudentsNative extends StatefulWidget {
  const ListStudentsNative({super.key, required this.branch});
  final String branch;
  @override
  State<ListStudentsNative> createState() => _ListStudentsNativeState();
}

class _ListStudentsNativeState extends State<ListStudentsNative> {
  bool _loading = true;
  String? _error;
  List<String> _classes = [];
  String _selectedClass = 'ALL';
  String _statusFilter = 'ALL';
  List<Map<String, dynamic>> _students = [];
  String _search = '';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    setState(() { _loading = true; _error = null; });
    final res = await Api.getBranchJson('/student-list/classes', widget.branch);
    if (!mounted) return;
    if (res.status == 200 && res.body is List) {
      final classes = (res.body as List).map((e) => e.toString()).toList();
      setState(() => _classes = classes);
      if (classes.isNotEmpty) {
        await _loadClass('ALL');
      } else {
        setState(() => _loading = false);
      }
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not load classes'); });
    }
  }

  Future<List<Map<String, dynamic>>> _fetchClass(String cls) async {
    final res = await Api.getBranchJson('/student-list/students/${Uri.encodeComponent(cls)}', widget.branch, params: {'includeInactive': 'true'});
    if (res.status != 200) return [];
    final list = extractList(res.body);
    return list.map((s) {
      final m = Map<String, dynamic>.from(s);
      m['_class'] = cls;
      return m;
    }).toList();
  }

  Future<void> _loadClass(String cls) async {
    setState(() { _selectedClass = cls; _loading = true; _error = null; _students = []; });
    if (cls == 'ALL') {
      final results = await Future.wait(_classes.map(_fetchClass));
      if (!mounted) return;
      final merged = <Map<String, dynamic>>[];
      for (final list in results) { merged.addAll(list); }
      merged.sort((a, b) => '${a['_class']}${a['student_name']}'.toLowerCase().compareTo('${b['_class']}${b['student_name']}'.toLowerCase()));
      setState(() { _students = merged; _loading = false; });
    } else {
      final list = await _fetchClass(cls);
      if (!mounted) return;
      setState(() { _students = list; _loading = false; });
    }
  }

  Future<void> _call(String phone) async {
    final digits = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (digits.isEmpty) return;
    try {
      await launchUrl(Uri(scheme: 'tel', path: digits));
    } catch (_) {
      if (mounted) showSnack(context, 'Could not open phone dialer', error: true);
    }
  }

  Future<void> _toggleActive(Map<String, dynamic> s) async {
    final cls = (s['_class'] ?? '').toString();
    final sid = s['school_id']?.toString() ?? '';
    final cid = s['class_id']?.toString() ?? '';
    final active = s['is_active'] != false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: T(active ? 'Deactivate student?' : 'Activate student?'),
        content: T(active
            ? 'Deactivate ${s['student_name']}? The student will be hidden from active lists but all data will be kept.'
            : 'Activate ${s['student_name']}? The student will appear in active lists again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const T('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: T(active ? 'Deactivate' : 'Activate')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final res = await Api.putJson('/student-list/toggle-active/${Uri.encodeComponent(cls)}/$sid/$cid', {'is_active': !active}, branch: widget.branch);
    if (!mounted) return;
    if (res.ok) {
      showSnack(context, res.offlineQueued ? 'Saved offline — it will sync automatically when the connection returns.' : (res.map?['message']?.toString() ?? 'Student updated'));
      await _loadClass(_selectedClass);
    } else {
      showSnack(context, errorText(res, 'Could not update student status'), error: true);
    }
  }

  Future<void> _toggleFree(Map<String, dynamic> s) async {
    final cls = (s['_class'] ?? '').toString();
    final sid = s['school_id']?.toString() ?? '';
    final cid = s['class_id']?.toString() ?? '';
    final isFree = s['is_free'] == true;
    String exemptionType = 'Other';
    String feeType = 'none';
    bool? ok;
    if (isFree) {
      ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const T('Cancel free status?'),
          content: T('Make ${s['student_name']} a paying student again?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const T('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const T('Make Paying')),
          ],
        ),
      );
    } else {
      ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: const T('Make student free'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                T('${s['student_name']} will be marked as a free student (no monthly tuition).', style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: exemptionType,
                  decoration: InputDecoration(labelText: tr('Exemption type')),
                  items: ['Other', 'Scholarship', 'Staff Child', 'Hardship', 'Orphan'].map((e) => DropdownMenuItem(value: e, child: T(e))).toList(),
                  onChanged: (v) => setDlg(() => exemptionType = v ?? 'Other'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: feeType,
                  decoration: InputDecoration(labelText: tr('Registration fee')),
                  items: [
                    DropdownMenuItem(value: 'none', child: T('No registration fee')),
                    DropdownMenuItem(value: 'old', child: T('Old student registration fee')),
                    DropdownMenuItem(value: 'new', child: T('New student registration fee')),
                  ],
                  onChanged: (v) => setDlg(() => feeType = v ?? 'none'),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const T('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const T('Make Free')),
            ],
          ),
        ),
      );
    }
    if (ok != true || !mounted) return;
    final body = isFree
        ? {'is_free': false}
        : {'is_free': true, 'exemption_type': exemptionType, 'exemption_reason': 'Marked from List Students', 'registration_fee_type': feeType};
    final res = await Api.putJson('/student-list/toggle-free/${Uri.encodeComponent(cls)}/$sid/$cid', body, branch: widget.branch);
    if (!mounted) return;
    if (res.ok) {
      showSnack(context, res.offlineQueued ? 'Saved offline — it will sync automatically when the connection returns.' : (res.map?['message']?.toString() ?? 'Student updated'));
      await _loadClass(_selectedClass);
    } else {
      showSnack(context, errorText(res, 'Could not update free status'), error: true);
    }
  }

  Future<void> _editStudent(Map<String, dynamic> s) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EditStudentSheet(branch: widget.branch, student: s),
    );
    if (saved == true && mounted) {
      showSnack(context, 'Student updated');
      await _loadClass(_selectedClass);
    }
  }

  Future<void> _showStudentInfo(Map<String, dynamic> s) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _StudentInfoSheet(student: s),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final q = _search.trim().toLowerCase();
    final filtered = _students.where((s) {
      final active = s['is_active'] != false;
      if (_statusFilter == 'active' && !active) return false;
      if (_statusFilter == 'inactive' && active) return false;
      if (q.isEmpty) return true;
      return '${s['student_name']} ${s['_class']} ${s['guardian_name']} ${s['guardian_phone']} ${s['smachine_id']} ${s['username']} ${s['school_id']} ${s['class_id']}'.toLowerCase().contains(q);
    }).toList();
    final active = _students.where((s) => s['is_active'] != false).length;
    final inactive = _students.length - active;
    final free = _students.where((s) => s['is_free'] == true).length;
    final header = <Widget>[
      NativePageHeader(title: 'List Students', subtitle: 'Branch: ${widget.branch} · ${_selectedClass == 'ALL' ? 'All classes' : 'Class $_selectedClass'} · ${_students.length} students', icon: Icons.people_alt_rounded),
      SizedBox(
        height: 36,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            _classChip('ALL', 'All classes', dark, text),
            ..._classes.map((c) => _classChip(c, c, dark, text)),
          ],
        ),
      ),
      const SizedBox(height: 7),
      SizedBox(
        height: 34,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            _statusChip('ALL', 'All students', dark, text),
            _statusChip('active', 'Active', dark, text),
            _statusChip('inactive', 'Deactivated', dark, text),
          ],
        ),
      ),
      const SizedBox(height: 10),
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: 1.7,
        children: [
          StatPill(label: 'Students Shown', value: fmtNum(_students.length), color: AppColors.primary, sub: '$active active · $inactive deactivated'),
          StatPill(label: 'Free Students', value: fmtNum(free), color: _orange, sub: 'Exempted students'),
        ],
      ),
      const SizedBox(height: 10),
      TextField(onChanged: (v) => setState(() => _search = v), decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('Search name, guardian, phone, machine ID...'))),
      const SizedBox(height: 10),
      if (_loading)
        const PageCard(child: LoadingState(message: 'Loading students...'))
      else if (_error != null)
        PageCard(child: ErrorState(message: _error!, onRetry: () => _loadClass(_selectedClass)))
      else if (filtered.isEmpty)
        const PageCard(child: EmptyState(title: 'No students found', icon: Icons.people_alt_rounded))
      else ...[
        Row(children: [T('Showing ${filtered.length} of ${_students.length} students', style: TextStyle(fontSize: 11.5, color: muted, fontWeight: FontWeight.w600))]),
        const SizedBox(height: 8),
      ],
    ];
    final showList = !_loading && _error == null && filtered.isNotEmpty;
    return RefreshIndicator(
      onRefresh: () => _loadClass(_selectedClass),
      child: showList
          ? ListView.builder(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
              itemCount: header.length + filtered.length,
              itemBuilder: (context, index) {
                if (index < header.length) return header[index];
                return _studentCard(filtered[index - header.length], dark, text, muted);
              },
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
              children: header,
            ),
    );
  }

  Widget _studentCard(Map<String, dynamic> s, bool dark, Color text, Color muted) {
    final name = (s['student_name'] ?? s['name'] ?? 'Student').toString();
    final cls = (s['_class'] ?? s['class'] ?? s['className'] ?? '').toString();
    final guardian = (s['guardian_name'] ?? s['guardianName'] ?? '').toString();
    final phone = (s['guardian_phone'] ?? s['guardianPhone'] ?? '').toString().trim();
    final machine = (s['smachine_id'] ?? '').toString();
    final username = (s['username'] ?? '').toString();
    final isActive = s['is_active'] != false;
    final isFree = s['is_free'] == true;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _showStudentInfo(s),
        child: PageCard(
          padding: const EdgeInsets.all(12),
          margin: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(radius: 18, backgroundColor: AppColors.primary.withValues(alpha: 0.12), child: Text(name.isNotEmpty ? name[0].toUpperCase() : '?', style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w900))),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 5,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(name, style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w800, color: text)),
                            BranchChip(label: cls, color: AppColors.primary),
                            if (isFree) const BranchChip(label: 'FREE', color: _orange),
                            if (!isActive) const BranchChip(label: 'INACTIVE', color: _red),
                          ],
                        ),
                        const SizedBox(height: 3),
                        T('ID ${s['school_id'] ?? '-'} / ${s['class_id'] ?? '-'} · ${s['gender'] ?? '-'}${s['age'] != null ? ' · Age ${s['age']}' : ''}${machine.isNotEmpty ? ' · Machine $machine' : ''}${(s['old_or_new'] ?? '').toString().isNotEmpty ? ' · ${s['old_or_new']}' : ''}', style: TextStyle(fontSize: 10.6, color: muted)),
                        if (guardian.isNotEmpty || phone.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Expanded(child: T('Guardian: $guardian${phone.isNotEmpty ? ' · $phone' : ''}', style: TextStyle(fontSize: 10.9, color: muted, fontWeight: FontWeight.w600))),
                              if (phone.isNotEmpty)
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints(minWidth: 32, minHeight: 30),
                                  onPressed: () => _call(phone),
                                  tooltip: tr('Call guardian'),
                                  icon: const Icon(Icons.phone_rounded, color: Color(0xFF107C41), size: 19),
                                ),
                            ],
                          ),
                        ],
                        if (username.isNotEmpty) T('Username: $username', style: TextStyle(fontSize: 10.3, color: muted)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _editStudent(s),
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6), minimumSize: const Size(0, 32)),
                    icon: const Icon(Icons.edit_rounded, size: 15),
                    label: const T('Edit', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _showStudentInfo(s),
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6), minimumSize: const Size(0, 32), foregroundColor: _blue, side: BorderSide(color: _blue.withValues(alpha: 0.6))),
                    icon: const Icon(Icons.visibility_rounded, size: 15),
                    label: const T('View Info', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _toggleActive(s),
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6), minimumSize: const Size(0, 32), foregroundColor: isActive ? _red : _green, side: BorderSide(color: (isActive ? _red : _green).withValues(alpha: 0.6))),
                    icon: Icon(isActive ? Icons.person_off_rounded : Icons.person_add_alt_1_rounded, size: 15),
                    label: T(isActive ? 'Deactivate' : 'Activate', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                  if (phone.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => _call(phone),
                      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6), minimumSize: const Size(0, 32), foregroundColor: _green, side: BorderSide(color: _green.withValues(alpha: 0.6))),
                      icon: const Icon(Icons.phone_rounded, size: 15),
                      label: const T('Call', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _classChip(String key, String label, bool dark, Color text) {
    final selected = _selectedClass == key;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: T(label, style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: selected ? Colors.white : text)),
        selected: selected,
        onSelected: (_) => _loadClass(key),
        selectedColor: AppColors.primary,
        backgroundColor: AppColors.card(dark),
        side: BorderSide(color: selected ? AppColors.primary : AppColors.line(dark)),
        showCheckmark: false,
      ),
    );
  }

  Widget _statusChip(String key, String label, bool dark, Color text) {
    final selected = _statusFilter == key;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: T(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: selected ? Colors.white : text)),
        selected: selected,
        onSelected: (_) => setState(() => _statusFilter = key),
        selectedColor: AppColors.primary,
        backgroundColor: AppColors.card(dark),
        side: BorderSide(color: selected ? AppColors.primary : AppColors.line(dark)),
        showCheckmark: false,
      ),
    );
  }
}

class _StudentInfoSheet extends StatelessWidget {
  const _StudentInfoSheet({required this.student});
  final Map<String, dynamic> student;

  static const _skip = {'id', 'image_student', 'uniqueId', 'displayId'};

  String _label(String key) {
    const map = {
      'student_name': 'Student Name', 'smachine_id': 'Machine ID', 'age': 'Age', 'gender': 'Gender',
      'class': 'Class', '_class': 'Class', 'guardian_name': 'Guardian Name', 'guardian_phone': 'Guardian Phone',
      'guardian_relation': 'Guardian Relation', 'old_or_new': 'Old or New', 'from_which_school': 'From Which School',
      'guardian_2nd': 'Guardian 2nd', 'guardian_2nd_phone': 'Guardian 2nd Phone', 'guardian2nd': 'Guardian 2nd',
      'guardian2nd_phone': 'Guardian 2nd Phone', 'warning': 'Warning', 'is_free': 'Is Free', 'is_active': 'Is Active',
      'exemption_type': 'Exemption Type', 'exemption_reason': 'Exemption Reason', 'registration_fee_type': 'Registration Fee Type',
      'without_registration_fee': 'Without Registration Fee', 'school_id': 'School ID', 'class_id': 'Class ID',
      'username': 'Username', 'password': 'Password', 'guardian_username': 'Guardian Username', 'guardian_password': 'Guardian Password',
    };
    return map[key] ?? prettyKey(key);
  }

  String _value(dynamic v) {
    if (v == null) return '-';
    if (v == true) return 'Yes';
    if (v == false) return 'No';
    final s = v.toString().trim();
    return s.isEmpty ? '-' : s;
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final entries = student.entries.where((e) => !_skip.contains(e.key) && !e.key.startsWith('__')).toList();
    final allText = entries.map((e) => '${_label(e.key)}: ${_value(e.value)}').join('\n');
    return Container(
      height: MediaQuery.of(context).size.height * 0.90,
      margin: const EdgeInsets.only(top: 30),
      decoration: BoxDecoration(color: AppColors.scaffold(dark), borderRadius: const BorderRadius.vertical(top: Radius.circular(22))),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Container(margin: const EdgeInsets.only(top: 8), width: 38, height: 4, decoration: BoxDecoration(color: AppColors.line(dark), borderRadius: BorderRadius.circular(99))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(child: T('Student Information', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900, color: text))),
                  TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: allText));
                      if (context.mounted) showSnack(context, 'All student information copied');
                    },
                    icon: const Icon(Icons.copy_all_rounded, size: 17),
                    label: const T('Copy All', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5)),
                  ),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 20),
                children: [
                  T('Tap the copy icon on any field to copy it.', style: TextStyle(fontSize: 11, color: muted)),
                  const SizedBox(height: 8),
                  ...entries.map((e) {
                    final label = _label(e.key);
                    final value = _value(e.value);
                    return Container(
                      margin: const EdgeInsets.only(bottom: 7),
                      padding: const EdgeInsets.fromLTRB(11, 8, 4, 8),
                      decoration: BoxDecoration(color: AppColors.card(dark), borderRadius: BorderRadius.circular(11), border: Border.all(color: AppColors.line(dark))),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                T(label, style: TextStyle(fontSize: 10.6, color: muted, fontWeight: FontWeight.w700)),
                                const SizedBox(height: 2),
                                SelectableText(value, style: TextStyle(fontSize: 12.8, color: text, fontWeight: FontWeight.w700)),
                              ],
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: tr('Copy'),
                            onPressed: () async {
                              await Clipboard.setData(ClipboardData(text: value));
                              if (context.mounted) showSnack(context, '$label copied');
                            },
                            icon: Icon(Icons.copy_rounded, size: 17, color: AppColors.primary),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EditStudentSheet extends StatefulWidget {
  const _EditStudentSheet({required this.branch, required this.student});
  final String branch;
  final Map<String, dynamic> student;
  @override
  State<_EditStudentSheet> createState() => _EditStudentSheetState();
}

class _EditStudentSheetState extends State<_EditStudentSheet> {
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, String> _selects = {};
  final Map<String, Map<String, dynamic>> _customMeta = {};
  final List<String> _fields = [];
  List<String> _classes = [];
  String _selectedClass = '';
  bool _loading = true;
  bool _saving = false;
  String? _error;
  bool _guardianChecking = false;
  String? _guardianFoundName;
  String? _guardianMessage;
  Timer? _guardianDebounce;

  static const _skip = {
    'id', 'school_id', 'class_id', 'image_student', 'username', 'password',
    'guardian_username', 'guardian_password', 'is_free', 'exemption_type', 'exemption_reason',
    'is_active', 'registration_fee_type', 'without_registration_fee', 'class', 'uniqueid', 'displayid', '_class',
  };

  @override
  void initState() {
    super.initState();
    _selectedClass = (widget.student['_class'] ?? widget.student['class'] ?? '').toString();
    _loadForm();
  }

  @override
  void dispose() {
    _guardianDebounce?.cancel();
    for (final c in _controllers.values) { c.dispose(); }
    super.dispose();
  }

  Future<void> _loadForm() async {
    // Classes for moving the student to another class
    final clsRes = await Api.getBranchJson('/student-list/classes', widget.branch);
    final classes = <String>[];
    if (clsRes.status == 200 && clsRes.body is List) {
      for (final e in clsRes.body as List) {
        final s = e.toString().trim();
        if (s.isNotEmpty) classes.add(s);
      }
    }
    if (_selectedClass.isNotEmpty && !classes.contains(_selectedClass)) classes.insert(0, _selectedClass);

    // Custom field metadata (labels/options/types)
    final metaRes = await Api.getBranchJson('/students/form-structure', widget.branch);
    if (metaRes.status == 200 && metaRes.map != null) {
      final cf = metaRes.map!['customFields'];
      if (cf is List) {
        for (final raw in cf.whereType<Map>()) {
          final m = Map<String, dynamic>.from(raw);
          final name = (m['name'] ?? m['key'] ?? '').toString();
          if (name.trim().isNotEmpty) _customMeta[name.toLowerCase()] = m;
        }
      }
    }

    // All columns of the class table so custom/empty fields are editable too
    var colNames = <String>[];
    if (_selectedClass.isNotEmpty) {
      final colRes = await Api.getBranchJson('/students/columns/${Uri.encodeComponent(_selectedClass)}', widget.branch);
      if (colRes.status == 200 && colRes.body is List) {
        colNames = asListOfMaps(colRes.body)
            .map((c) => (c['column_name'] ?? '').toString())
            .where((s) => s.isNotEmpty)
            .toList();
      }
    }
    if (colNames.isEmpty) {
      colNames = widget.student.keys.where((k) => !k.startsWith('__')).toList();
    }
    // Always make sure Old / New is available when the column exists in the student map
    for (final k in widget.student.keys) {
      if (k.toLowerCase() == 'old_or_new' && !colNames.any((c) => c.toLowerCase() == 'old_or_new')) {
        colNames.add('old_or_new');
      }
    }

    if (!mounted) return;
    setState(() {
      _classes = classes;
      _initFields(colNames);
      _loading = false;
    });
  }

  dynamic _studentValue(String key) {
    for (final e in widget.student.entries) {
      if (e.key.toLowerCase() == key.toLowerCase()) return e.value;
    }
    return null;
  }

  List<String>? _optionsFor(String key) {
    final lower = key.toLowerCase();
    if (lower == 'old_or_new' || (lower.contains('old') && lower.contains('new'))) return ['Old', 'New'];
    if (lower == 'gender') return ['Male', 'Female'];
    if (lower == 'guardian_relation') return ['Guardian', 'Father', 'Mother', 'Brother', 'Sister', 'Other'];
    final meta = _customMeta[lower];
    final opts = meta?['options'];
    if (opts is List && opts.isNotEmpty) return opts.map((e) => e.toString()).toList();
    return null;
  }

  void _initFields(List<String> names) {
    for (final c in _controllers.values) { c.dispose(); }
    _controllers.clear();
    _selects.clear();
    _fields.clear();
    for (final raw in names) {
      final k = raw.toString();
      final lower = k.toLowerCase();
      if (k.startsWith('__') || _skip.contains(lower)) continue;
      if (_fields.any((f) => f.toLowerCase() == lower)) continue;
      final value = _studentValue(k);
      final options = _optionsFor(k);
      if (options != null) {
        var v = value == null ? '' : value.toString().trim();
        if (v.isEmpty) v = options.first;
        _selects[k] = v;
      } else {
        final c = TextEditingController(text: value == null ? '' : value.toString());
        _controllers[k] = c;
        if (lower == 'guardian_phone') {
          c.addListener(_onGuardianPhoneChanged);
        }
      }
      _fields.add(k);
    }
  }

  void _onGuardianPhoneChanged() {
    _guardianDebounce?.cancel();
    _guardianDebounce = Timer(const Duration(milliseconds: 500), _lookupGuardian);
  }

  Future<void> _lookupGuardian() async {
    final ctl = _controllers['guardian_phone'];
    final phone = ctl?.text.trim() ?? '';
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length < 7) {
      if (!mounted) return;
      setState(() { _guardianChecking = false; _guardianFoundName = null; _guardianMessage = null; });
      return;
    }
    if (!mounted) return;
    setState(() { _guardianChecking = true; _guardianMessage = null; });
    final res = await Api.getBranchJson('/students/search-guardian/${Uri.encodeComponent(phone)}', widget.branch);
    if (!mounted) return;
    if (res.status == 200 && res.map != null) {
      final name = (res.map!['guardian_name'] ?? '').toString().trim();
      setState(() {
        _guardianChecking = false;
        _guardianFoundName = name.isEmpty ? null : name;
        final nameCtl = _controllers['guardian_name'];
        if (nameCtl != null && name.isNotEmpty) nameCtl.text = name;
        _guardianMessage = null;
      });
    } else if (res.status == 404) {
      setState(() { _guardianChecking = false; _guardianFoundName = null; _guardianMessage = 'No existing guardian with this phone number.'; });
    } else {
      setState(() { _guardianChecking = false; _guardianMessage = 'Could not check guardian phone'; });
    }
  }

  Future<void> _save() async {
    setState(() { _saving = true; _error = null; });
    final updates = <String, dynamic>{};
    for (final k in _fields) {
      if (_selects.containsKey(k)) {
        updates[k] = _selects[k];
      } else {
        updates[k] = _controllers[k]?.text.trim() ?? '';
      }
    }
    // Class change (move student to another class table)
    if (_selectedClass.trim().isNotEmpty) updates['class'] = _selectedClass.trim();
    final s = widget.student;
    final cls = (s['_class'] ?? s['class'] ?? '').toString();
    final sid = s['school_id']?.toString() ?? '';
    final cid = s['class_id']?.toString() ?? '';
    final res = await Api.putJson('/student-list/student/${Uri.encodeComponent(cls)}/$sid/$cid', {'updates': updates}, branch: widget.branch);
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() { _saving = false; _error = _apiErrorText(res, 'Could not update student'); });
    }
  }

  String _label(String key) {
    final lower = key.toLowerCase();
    if (lower == 'old_or_new') return 'Old or New';
    final meta = _customMeta[lower];
    final customLabel = (meta?['label'] ?? meta?['name'] ?? '').toString().trim();
    if (customLabel.isNotEmpty) return customLabel;
    return prettyKey(key);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final classOptions = List<String>.from(_classes);
    if (_selectedClass.isNotEmpty && !classOptions.contains(_selectedClass)) classOptions.insert(0, _selectedClass);
    return Container(
      height: MediaQuery.of(context).size.height * 0.90,
      margin: const EdgeInsets.only(top: 30),
      decoration: BoxDecoration(color: AppColors.scaffold(dark), borderRadius: const BorderRadius.vertical(top: Radius.circular(22))),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Container(margin: const EdgeInsets.only(top: 8), width: 38, height: 4, decoration: BoxDecoration(color: AppColors.line(dark), borderRadius: BorderRadius.circular(99))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(child: T('Edit ${widget.student['student_name'] ?? 'Student'}', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text))),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const LoadingState(message: 'Loading student form...')
                  : ListView(
                      padding: EdgeInsets.fromLTRB(14, 4, 14, 20 + MediaQuery.of(context).viewInsets.bottom),
                      children: [
                        const InfoBanner(text: 'Edit all student information, including class, Old/New and custom fields. Free/exemption status is managed in the Free Students page.', icon: Icons.info_outline_rounded),
                        const SizedBox(height: 10),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: DropdownButtonFormField<String>(
                            key: ValueKey('student-class-$_selectedClass'),
                            initialValue: classOptions.contains(_selectedClass) ? _selectedClass : null,
                            decoration: InputDecoration(labelText: tr('Class / Move to Class'), prefixIcon: const Icon(Icons.class_rounded)),
                            items: classOptions.map((c) => DropdownMenuItem(value: c, child: T(c))).toList(),
                            onChanged: (v) { if (v != null && v != _selectedClass) setState(() => _selectedClass = v); },
                          ),
                        ),
                        ..._fields.map((k) {
                          if (_selects.containsKey(k)) {
                            final opts = List<String>.from(_optionsFor(k) ?? const []);
                            final current = _selects[k] ?? '';
                            if (opts.isEmpty) opts.add(current);
                            if (!opts.contains(current)) opts.insert(0, current);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: DropdownButtonFormField<String>(
                                key: ValueKey('edit-select-$k'),
                                initialValue: current.isEmpty ? opts.first : current,
                                decoration: InputDecoration(labelText: tr(_label(k))),
                                items: opts.map((o) => DropdownMenuItem(value: o, child: T(o))).toList(),
                                onChanged: (v) => setState(() => _selects[k] = v ?? opts.first),
                              ),
                            );
                          }
                          if (k.toLowerCase() == 'guardian_phone') {
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  TextField(
                                    controller: _controllers[k],
                                    keyboardType: TextInputType.phone,
                                    decoration: InputDecoration(labelText: tr(_label(k)), hintText: '09xxxxxxxx'),
                                  ),
                                  if (_guardianChecking)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 5),
                                      child: Row(children: const [
                                        SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2)),
                                        SizedBox(width: 6),
                                        T('Checking guardian...', style: TextStyle(fontSize: 11, color: _blue)),
                                      ]),
                                    )
                                  else if ((_guardianFoundName ?? '').isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 5),
                                      child: T('Existing guardian found: $_guardianFoundName - guardian name updated', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: _green)),
                                    )
                                  else if (_guardianMessage != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 5),
                                      child: T(_guardianMessage!, style: TextStyle(fontSize: 11, color: muted)),
                                    ),
                                ],
                              ),
                            );
                          }
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: TextField(
                              controller: _controllers[k],
                              decoration: InputDecoration(labelText: tr(_label(k))),
                            ),
                          );
                        }),
                        if (_error != null) T(_error!, style: const TextStyle(color: _red, fontSize: 12)),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 48,
                          child: FilledButton.icon(
                            onPressed: _saving ? null : _save,
                            style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                            icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.save_rounded, size: 19),
                            label: T(_saving ? 'Saving...' : 'Save Changes', style: const TextStyle(fontWeight: FontWeight.w800)),
                          ),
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

// ===========================================================================
// Staff List (real /staff endpoint)
// ===========================================================================

// ===========================================================================
// Staff List (real /staff endpoint)
// ===========================================================================
class ListStaffNative extends StatefulWidget {
  const ListStaffNative({super.key, required this.branch});
  final String branch;
  @override
  State<ListStaffNative> createState() => _ListStaffNativeState();
}

class _ListStaffNativeState extends State<ListStaffNative> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _staff = [];
  String _search = '';
  String _typeFilter = 'ALL';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final res = await Api.getBranchJson('/staff', widget.branch);
    if (!mounted) return;
    if (res.status == 200) {
      setState(() {
        _staff = extractList(res.body, preferKeys: const ['data']);
        _loading = false;
      });
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not load staff list'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final types = _staff.map((s) => (s['staff_type'] ?? s['role'] ?? '').toString()).where((e) => e.isNotEmpty).toSet().toList()..sort();
    final q = _search.trim().toLowerCase();
    final filtered = _staff.where((s) {
      final type = (s['staff_type'] ?? s['role'] ?? '').toString();
      if (_typeFilter != 'ALL' && type != _typeFilter) return false;
      if (q.isEmpty) return true;
      return '${s['name']} ${s['username']} ${s['phone']} ${s['role']} ${s['staff_type']} ${s['email']} ${s['global_staff_id']}'.toLowerCase().contains(q);
    }).toList();
    final active = _staff.where((s) => s['is_active'] != false).length;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Staff List', subtitle: 'Branch: ${widget.branch} · ${_staff.length} staff members', icon: Icons.groups_rounded),
          Row(
            children: [
              Expanded(child: StatPill(label: 'Total Staff', value: fmtNum(_staff.length), color: AppColors.primary)),
              const SizedBox(width: 10),
              Expanded(child: StatPill(label: 'Active', value: fmtNum(active), color: _green)),
              const SizedBox(width: 10),
              Expanded(child: StatPill(label: 'Staff Types', value: fmtNum(types.length), color: _blue)),
            ],
          ),
          const SizedBox(height: 10),
          TextField(onChanged: (v) => setState(() => _search = v), decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: tr('Search name, username, phone, role...'))),
          const SizedBox(height: 8),
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _chip('ALL', 'All types', dark, text),
                ...types.map((t) => _chip(t, t, dark, text)),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (_loading)
            const PageCard(child: LoadingState(message: 'Loading staff...'))
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else if (filtered.isEmpty)
            const PageCard(child: EmptyState(title: 'No staff found', icon: Icons.groups_rounded))
          else
            ...filtered.map((s) {
              final activeRow = s['is_active'] != false;
              return PageCard(
                padding: const EdgeInsets.all(13),
                margin: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(radius: 19, backgroundColor: AppColors.primary.withValues(alpha: 0.12), child: Icon(Icons.badge_rounded, size: 19, color: AppColors.primary)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(child: T((s['name'] ?? s['full_name'] ?? 'Staff').toString(), style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w800, color: text))),
                              BranchChip(label: activeRow ? 'ACTIVE' : 'INACTIVE', color: activeRow ? _green : _red),
                            ],
                          ),
                          const SizedBox(height: 3),
                          T('${s['role'] ?? '-'} · ${s['staff_type'] ?? '-'}${(s['staff_work_time'] ?? '').toString().isNotEmpty ? ' · ${s['staff_work_time']}' : ''}', style: TextStyle(fontSize: 10.8, color: muted)),
                          T('ID ${s['global_staff_id'] ?? s['id'] ?? '-'}${(s['username'] ?? '').toString().isNotEmpty ? ' · @${s['username']}' : ''}${(s['phone'] ?? '').toString().isNotEmpty ? ' · ${s['phone']}' : ''}', style: TextStyle(fontSize: 10.8, color: muted)),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _chip(String key, String label, bool dark, Color text) {
    final selected = _typeFilter == key;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: T(label, style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: selected ? Colors.white : text)),
        selected: selected,
        onSelected: (_) => setState(() => _typeFilter = key),
        selectedColor: AppColors.primary,
        backgroundColor: AppColors.card(dark),
        side: BorderSide(color: selected ? AppColors.primary : AppColors.line(dark)),
        showCheckmark: false,
      ),
    );
  }
}

// ===========================================================================
// Guardian List (real endpoint with children)
// ===========================================================================
class GuardianListNative extends StatefulWidget {
  const GuardianListNative({super.key, required this.branch});
  final String branch;
  @override
  State<GuardianListNative> createState() => _GuardianListNativeState();
}

class _GuardianListNativeState extends State<GuardianListNative> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _guardians = [];
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final res = await Api.getBranchJson('/guardian-list/guardians', widget.branch);
    if (!mounted) return;
    if (res.status == 200) {
      setState(() {
        _guardians = extractList(res.body);
        _loading = false;
      });
    } else {
      setState(() { _loading = false; _error = errorText(res, 'Could not load guardians'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final q = _search.trim().toLowerCase();
    final filtered = q.isEmpty
        ? _guardians
        : _guardians.where((g) {
            final kids = asListOfMaps(g['students']).map((s) => '${s['student_name']} ${s['class']}').join(' ');
            return '${g['guardian_name']} ${g['guardian_phone']} ${g['guardian_username']} $kids'.toLowerCase().contains(q);
          }).toList();
    final totalKids = _guardians.fold<int>(0, (s, g) => s + asListOfMaps(g['students']).length);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Guardian List', subtitle: 'Branch: ${widget.branch} · ${_guardians.length} guardians · $totalKids students', icon: Icons.family_restroom_rounded),
          Row(
            children: [
              Expanded(child: StatPill(label: 'Guardians', value: fmtNum(_guardians.length), color: AppColors.primary)),
              const SizedBox(width: 10),
              Expanded(child: StatPill(label: 'Linked Students', value: fmtNum(totalKids), color: _green)),
            ],
          ),
          const SizedBox(height: 10),
          TextField(onChanged: (v) => setState(() => _search = v), decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: tr('Search guardian, phone, student...'))),
          const SizedBox(height: 10),
          if (_loading)
            const PageCard(child: LoadingState(message: 'Loading guardians...'))
          else if (_error != null)
            PageCard(child: ErrorState(message: _error!, onRetry: _load))
          else if (filtered.isEmpty)
            const PageCard(child: EmptyState(title: 'No guardians found', icon: Icons.family_restroom_rounded))
          else ...[
            T('Showing ${filtered.length} of ${_guardians.length} guardians', style: TextStyle(fontSize: 11.5, color: muted, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            ...filtered.map((g) {
              final kids = asListOfMaps(g['students']);
              return PageCard(
                padding: const EdgeInsets.all(13),
                margin: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(radius: 18, backgroundColor: AppColors.primary.withValues(alpha: 0.12), child: Icon(Icons.person_rounded, size: 18, color: AppColors.primary)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              T((g['guardian_name'] ?? 'Guardian').toString(), style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w800, color: text)),
                              T('${g['guardian_phone'] ?? '-'}${(g['guardian_relation'] ?? '').toString().isNotEmpty ? ' · ${g['guardian_relation']}' : ''}${(g['guardian_username'] ?? '').toString().isNotEmpty ? ' · @${g['guardian_username']}' : ''}', style: TextStyle(fontSize: 10.8, color: muted)),
                            ],
                          ),
                        ),
                        BranchChip(label: '${kids.length} student${kids.length == 1 ? '' : 's'}'),
                      ],
                    ),
                    if (kids.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: kids.map((k) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                              decoration: BoxDecoration(color: AppColors.scaffold(dark), borderRadius: BorderRadius.circular(9), border: Border.all(color: AppColors.line(dark))),
                              child: T('${k['student_name'] ?? 'Student'} · ${k['class'] ?? ''}', style: TextStyle(fontSize: 10.7, fontWeight: FontWeight.w600, color: text)),
                            )).toList(),
                      ),
                    ],
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}
