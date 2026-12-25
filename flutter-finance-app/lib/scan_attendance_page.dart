import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api.dart';
import 'l10n.dart';
import 'native_common.dart';
import 'theme.dart';

class ScanAttendanceNative extends StatefulWidget {
  const ScanAttendanceNative({super.key, required this.branch});
  final String branch;

  @override
  State<ScanAttendanceNative> createState() => _ScanAttendanceNativeState();
}

class _ScanAttendanceNativeState extends State<ScanAttendanceNative> {
  static const String _qrPrefix = 'SKOOLIFIC_STAFF_SCAN:';
  static const String _lastScanKey = 'finance_scan_last_at_v1';
  static const String _lastResultKey = 'finance_scan_last_result_v1';

  // Per account + branch so the same device can scan with different accounts.
  String _scopedKey(String base) {
    final acct = '${Api.user?['username'] ?? Api.username}_${Api.user?['id'] ?? ''}'
        .replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    final br = widget.branch.trim().toUpperCase().replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    return '${base}_${br}_$acct';
  }

  bool _loadingProfile = true;
  String? _profileError;
  Map<String, dynamic> _profile = {};
  bool _busy = false;
  String? _message;
  bool _isError = false;
  DateTime? _lastLoopBlock;
  String? _lastCode;
  DateTime? _lastCodeAt;
  DateTime? _lastScanAt;
  Map<String, dynamic>? _storedResult;

  @override
  void initState() {
    super.initState();
    _loadProfile();
    _restoreLastScan();
  }

  Future<void> _restoreLastScan() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawAt = prefs.getString(_scopedKey(_lastScanKey));
      final rawRes = prefs.getString(_scopedKey(_lastResultKey));
      final at = rawAt == null ? null : DateTime.tryParse(rawAt);
      if (at == null) return;
      final utc = at.toUtc();
      Map<String, dynamic>? stored;
      if (rawRes != null && rawRes.isNotEmpty) {
        try {
          final d = jsonDecode(rawRes);
          if (d is Map) stored = Map<String, dynamic>.from(d);
        } catch (_) {}
      }
      if (!mounted) return;
      _lastScanAt = utc;
      _storedResult = stored;
      final diff = DateTime.now().toUtc().difference(utc);
      if (diff >= Duration.zero && diff < const Duration(hours: 1)) {
        setState(() {
          _isError = false;
          _message = _cooldownMessage(diff);
        });
      }
    } catch (_) {}
  }

  Future<void> _saveLastScan(String scanAtIso, Map<String, dynamic> result) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_scopedKey(_lastScanKey), scanAtIso);
      await prefs.setString(_scopedKey(_lastResultKey), jsonEncode(result));
    } catch (_) {}
  }

  String _fmt12h(String raw) {
    final parts = raw.split(':');
    final h = int.tryParse(parts.isNotEmpty ? parts[0] : '');
    final m = int.tryParse(parts.length > 1 ? parts[1] : '');
    if (h == null || m == null) return raw;
    final suf = h >= 12 ? 'PM' : 'AM';
    final hh = h % 12 == 0 ? 12 : h % 12;
    return '$hh:${m.toString().padLeft(2, '0')} $suf';
  }

  String _outcomeText(Map<String, dynamic> m) {
    final type = (m['type'] ?? m['scanType'] ?? '').toString().toLowerCase();
    if (type == 'offline') return tr('Attendance saved offline');
    final rawTime = (m['time'] ?? '').toString();
    final time = rawTime.isEmpty ? '' : _fmt12h(rawTime);
    final status = (m['status'] ?? '').toString();
    final shift = (m['shiftType'] ?? '').toString();
    final parts = <String>[
      type == 'check_out' ? tr('Check-out recorded') : tr('Check-in recorded'),
      if (time.isNotEmpty) time,
      if (status.isNotEmpty) status,
      if (shift.isNotEmpty) shift,
    ];
    return parts.join(' - ');
  }

  String _cooldownMessage(Duration since) {
    final wait = (60 - since.inMinutes).clamp(1, 60);
    final base = _storedResult == null ? tr('Attendance recorded') : _outcomeText(_storedResult!);
    final againLabel = tr('You can scan again in');
    final minLabel = tr('min');
    return '$base · $againLabel $wait $minLabel';
  }

  Future<void> _loadProfile() async {
    setState(() {
      _loadingProfile = true;
      _profileError = null;
    });
    final res = await Api.getBranchJson('/finance-app/attendance-profile', widget.branch);
    if (!mounted) return;
    if (res.status == 200 && res.data != null) {
      setState(() {
        _profile = res.data!;
        _loadingProfile = false;
      });
    } else {
      setState(() {
        _loadingProfile = false;
        _profileError = errorText(res, 'Could not load your staff attendance profile');
      });
    }
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy) return;
    final now = DateTime.now();
    if (_lastLoopBlock != null && now.difference(_lastLoopBlock!) < const Duration(seconds: 2)) return;
    final raw = capture.barcodes.isEmpty ? null : capture.barcodes.first.rawValue;
    if (raw == null || raw.trim().isEmpty) return;
    _lastLoopBlock = now;
    await _processCode(raw.trim());
  }

  Future<void> _processCode(String raw) async {
    if (_busy) return;
    final now = DateTime.now();
    if (_lastCode == raw && _lastCodeAt != null && now.difference(_lastCodeAt!) < const Duration(seconds: 30)) {
      return;
    }
    _lastCode = raw;
    _lastCodeAt = now;

    if (!raw.startsWith(_qrPrefix)) {
      setState(() {
        _isError = true;
        _message = tr('Invalid attendance QR code');
      });
      return;
    }
    final qrBranch = raw.substring(_qrPrefix.length).trim().toUpperCase();
    final myBranch = widget.branch.trim().toUpperCase();
    if (qrBranch.isNotEmpty && myBranch.isNotEmpty && qrBranch != myBranch) {
      setState(() {
        _isError = true;
        _message = '${tr('Wrong branch QR code')}: $qrBranch (${tr('your branch')}: $myBranch)';
      });
      return;
    }

    // Same rule as the Staff app: after a scan, the next scan is allowed only
    // after 1 hour. The server also enforces this rule.
    final utcNow = now.toUtc();
    final last = _lastScanAt;
    if (last != null) {
      final diff = utcNow.difference(last);
      if (diff >= Duration.zero && diff < const Duration(hours: 1)) {
        setState(() {
          _isError = false;
          _message = _cooldownMessage(diff);
        });
        return;
      }
    }

    if (_profile.isEmpty) {
      setState(() {
        _isError = true;
        _message = _profileError ?? tr('Staff attendance profile not loaded');
      });
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
      _isError = false;
    });
    final res = await Api.postJson('/hr/attendance/scan', {
      'staffId': _profile['staffId'],
      'staffName': _profile['staffName'],
      'scanAt': utcNow.toIso8601String(),
      'app': 'finance',
      'scannedBy': Api.fullName,
    }, widget.branch);
    if (!mounted) return;

    if (res.offlineQueued) {
      final scanAtIso = utcNow.toIso8601String();
      final result = <String, dynamic>{
        'type': 'offline',
        'scanAt': scanAtIso,
        'status': 'OFFLINE',
      };
      _lastScanAt = utcNow;
      _storedResult = result;
      await _saveLastScan(scanAtIso, result);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _isError = false;
        _message = 'Saved offline - attendance will sync automatically when the connection returns.';
      });
      showSnack(context, _message!);
      return;
    }

    if (res.ok) {
      final m = res.map ?? {};
      final result = <String, dynamic>{
        'type': (m['type'] ?? m['scanType'] ?? '').toString(),
        'time': (m['time'] ?? '').toString(),
        'status': (m['status'] ?? '').toString(),
        'shiftType': (m['shiftType'] ?? '').toString(),
        'scanAt': utcNow.toIso8601String(),
      };
      _lastScanAt = utcNow;
      _storedResult = result;
      await _saveLastScan(result['scanAt'] as String, result);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _isError = false;
        _message = _outcomeText(result);
      });
      showSnack(context, _message!);
    } else {
      final msg = errorText(res, 'Attendance scan failed');
      final code = (res.map?['code'] ?? '').toString();
      final alreadyDone = res.status == 429 || code == 'COOLDOWN' || code == 'COMPLETED';
      setState(() {
        _busy = false;
        _isError = !alreadyDone;
        _message = msg;
      });
      showSnack(context, msg, error: !alreadyDone);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return RefreshIndicator(
      onRefresh: _loadProfile,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
        children: [
          NativePageHeader(title: 'Scan Attendance', subtitle: 'Branch: ${widget.branch} · Staff QR attendance check-in / check-out', icon: Icons.qr_code_scanner_rounded),
          if (_loadingProfile)
            const PageCard(child: LoadingState(message: 'Loading staff attendance profile...'))
          else if (_profileError != null)
            PageCard(child: ErrorState(message: _profileError!, onRetry: _loadProfile))
          else ...[
            PageCard(
              child: Row(
                children: [
                  CircleAvatar(radius: 23, backgroundColor: AppColors.primary.withValues(alpha: 0.12), child: Icon(Icons.badge_rounded, color: AppColors.primary, size: 24)),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text((_profile['staffName'] ?? 'Staff').toString(), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: text)),
                        const SizedBox(height: 2),
                        T('ID: ${_profile['staffId'] ?? '-'} · ${_profile['staffType'] ?? ''} · ${_profile['branchCode'] ?? widget.branch}', style: TextStyle(fontSize: 11, color: muted)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            PageCard(
              padding: const EdgeInsets.all(10),
              child: Column(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox(
                      height: 390,
                      width: double.infinity,
                      child: MobileScanner(
                        onDetect: _onDetect,
                        errorBuilder: (context, error) => Center(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.no_photography_rounded, size: 34, color: Colors.white70),
                                const SizedBox(height: 6),
                                T('Camera unavailable. Allow camera permission to scan the staff QR code.', textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: muted)),
                                const SizedBox(height: 4),
                                Text('${error.errorCode}', style: const TextStyle(fontSize: 9.5, color: Colors.white54)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  T('Point the camera at the Staff attendance QR code. First scan of the day is Check-in; second scan after 1 hour is Check-out.', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: muted)),
                ],
              ),
            ),
            const SizedBox(height: 10),
            if (_busy) const LinearProgressIndicator(minHeight: 3),
            if (_message != null)
              Container(
                padding: const EdgeInsets.all(11),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: (_isError ? const Color(0xFFD64545) : const Color(0xFF107C41)).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Row(
                  children: [
                    Icon(_isError ? Icons.error_outline_rounded : Icons.check_circle_rounded, color: _isError ? const Color(0xFFD64545) : const Color(0xFF107C41), size: 19),
                    const SizedBox(width: 8),
                    Expanded(child: T(_message!, style: TextStyle(fontSize: 12.3, fontWeight: FontWeight.w800, color: _isError ? const Color(0xFFD64545) : const Color(0xFF107C41)))),
                  ],
                ),
              ),
            T('Uses the same attendance scan endpoint and staff record as the Staff app.', textAlign: TextAlign.center, style: TextStyle(fontSize: 10.8, color: muted)),
          ],
        ],
      ),
    );
  }
}
