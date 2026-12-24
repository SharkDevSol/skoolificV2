import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/app_provider.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/services/api_service.dart';
import '../../core/services/offline_service.dart';
import '../../core/services/storage_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/ethiopian_date.dart';

/// Staff QR / barcode attendance scan page.
///
/// First scan of the shift = check-in, next scan (after 1 hour) = check-out.
/// Works offline: scans are queued with their original scan time and pushed
/// automatically when connectivity returns.
class StaffScanAttendanceScreen extends StatefulWidget {
  const StaffScanAttendanceScreen({super.key});

  @override
  State<StaffScanAttendanceScreen> createState() =>
      _StaffScanAttendanceScreenState();
}

class _StaffScanAttendanceScreenState extends State<StaffScanAttendanceScreen> {
  static const String _qrPrefix = 'SKOOLIFIC_STAFF_SCAN:';
  static const String _lastScanKey = 'staff_scan_last_at';
  static const String _lastResultKey = 'staff_scan_last_result';

  /// Local cooldown/result storage is per ACCOUNT (branch + signed-in user),
  /// so one device can sign in to different branches/accounts and scan for
  /// each account without the other account blocking it.
  String _scopedKey(String base) {
    final branch = (StorageService.branchCode ?? '').trim().toUpperCase();
    String userPart = '';
    try {
      final raw = StorageService.user;
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          userPart = '${decoded['username'] ?? decoded['globalStaffId'] ?? decoded['global_staff_id'] ?? decoded['id'] ?? ''}';
        }
      }
    } catch (_) {}
    final safe = '${branch}_$userPart'.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    return '${base}_$safe';
  }

  bool _busy = false;
  Map<String, dynamic>? _outcome; // {type: success|warning|error, title, detail}
  DateTime? _lastLoopBlock;
  Timer? _autoCloseTimer;
  Map<String, dynamic>? _storedOutcome; // last successful scan (green)

  @override
  void initState() {
    super.initState();
    OfflineService.flush();
    _restoreLastScan();
  }

  @override
  void dispose() {
    _autoCloseTimer?.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>?> _readLastResult() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_scopedKey(_lastResultKey));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  Future<void> _restoreLastScan() async {
    final last = await _readLastResult();
    if (last == null || !mounted) return;
    final scannedAt = DateTime.tryParse('${last['scanAt'] ?? ''}');
    if (scannedAt == null) return;
    final diff = DateTime.now().toUtc().difference(scannedAt.toUtc());
    // Show the green "done" message when coming back before the 1-hour
    // cooldown ends.
    if (diff >= Duration.zero && diff < const Duration(hours: 1)) {
      _storedOutcome = last;
      _showOutcome('success', _titleFor(last), _detailFor(last), autoClose: false);
    }
  }

  String _titleFor(Map<String, dynamic> r) {
    return r['type'] == 'check_out'
        ? tr(context, 'scan_check_out_done')
        : tr(context, 'scan_check_in_done');
  }

  String _detailFor(Map<String, dynamic> r) {
    final parts = <String>[];
    final time = '${r['time12'] ?? ''}'.trim();
    if (time.isNotEmpty) parts.add(time);
    final status = '${r['status'] ?? ''}'.trim();
    if (status.isNotEmpty) parts.add(status);
    final shift = '${r['shiftType'] ?? ''}'.trim();
    if (shift.isNotEmpty) parts.add(shift);
    final eth = '${r['ethLabel'] ?? ''}'.trim();
    final line1 = parts.join(' · ');
    return eth.isEmpty ? line1 : '$line1\n$eth';
  }

  String _to12h(int hour24, int minute) {
    final suffix = hour24 >= 12 ? 'PM' : 'AM';
    final h = hour24 % 12 == 0 ? 12 : hour24 % 12;
    return '$h:${minute.toString().padLeft(2, '0')} $suffix';
  }

  String _time12FromHHMM(String? raw) {
    final parts = '${raw ?? ''}'.split(':');
    final h = int.tryParse(parts.isNotEmpty ? parts[0] : '');
    final m = int.tryParse(parts.length > 1 ? parts[1] : '');
    if (h == null || m == null) return '';
    return _to12h(h, m);
  }

  DateTime _ethiopiaTime(DateTime utc) =>
      utc.toUtc().add(const Duration(hours: 3));

  String _ethLabelFromResponse(dynamic ethObj, DateTime scanAtUtc) {
    if (ethObj is Map) {
      final y = int.tryParse('${ethObj['year'] ?? ''}');
      final mo = int.tryParse('${ethObj['month'] ?? ''}');
      final d = int.tryParse('${ethObj['day'] ?? ''}');
      if (y != null && mo != null && d != null && mo >= 1 && mo <= 13) {
        return '${EthiopianDate.monthNames[mo - 1]} $d, $y';
      }
    }
    final l = _ethiopiaTime(scanAtUtc);
    return EthiopianDate.fromGregorian(DateTime(l.year, l.month, l.day)).label;
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy || _outcome != null) return;
    final now = DateTime.now();
    if (_lastLoopBlock != null &&
        now.difference(_lastLoopBlock!) < const Duration(milliseconds: 1200)) {
      return;
    }
    final raw = capture.barcodes.isEmpty
        ? null
        : capture.barcodes.first.rawValue;
    if (raw == null || raw.isEmpty) return;
    _lastLoopBlock = now;

    if (!raw.startsWith(_qrPrefix)) {
      _showOutcome('error', tr(context, 'scan_invalid'), raw);
      return;
    }
    final qrBranch = raw.substring(_qrPrefix.length).trim().toUpperCase();
    final myBranch = (StorageService.branchCode ?? '').trim().toUpperCase();
    if (qrBranch.isNotEmpty && myBranch.isNotEmpty && qrBranch != myBranch) {
      _showOutcome('error', tr(context, 'scan_wrong_branch'),
          '${tr(context, 'scan_wrong_branch')}: $qrBranch');
      return;
    }

    // Local 1-hour cooldown (also enforced by the server).
    final prefs = await SharedPreferences.getInstance();
    final lastRaw = prefs.getString(_scopedKey(_lastScanKey));
    if (lastRaw != null) {
      final lastAt = DateTime.tryParse(lastRaw);
      if (lastAt != null) {
        final diff = now.toUtc().difference(lastAt.toUtc());
        if (diff >= Duration.zero && diff < const Duration(hours: 1)) {
          final wait = 60 - diff.inMinutes;
          final stored = _storedOutcome ?? await _readLastResult();
          if (stored != null) {
            _storedOutcome = stored;
            _showOutcome('success', _titleFor(stored),
                '${_detailFor(stored)}\n${tr(context, 'scan_too_soon')} (${wait.clamp(1, 60)} min)',
                autoClose: false);
          } else {
            _showOutcome('warning', tr(context, 'scan_too_soon'),
                '(${wait.clamp(1, 60)} min)');
          }
          return;
        }
      }
    }

    final provider = Provider.of<AppProvider>(context, listen: false);
    final user = provider.user;
    if (user == null) {
      _showOutcome('error', tr(context, 'scan_error'), 'Not signed in');
      return;
    }
    final staffId = '${user.globalStaffId}';
    final staffName = provider.profile?.name.isNotEmpty == true
        ? provider.profile!.name
        : user.name;
    // Capture the exact scan moment (UTC) before any network call so offline
    // scans keep the real scan time when synced later.
    final scanAt = now.toUtc();
    final scanAtIso = scanAt.toIso8601String();

    setState(() => _busy = true);

    bool online = await OfflineService.isOnline();
    if (!online) {
      await _saveOffline(staffId, staffName, scanAtIso);
      if (mounted) {
        setState(() => _busy = false);
        final l = _ethiopiaTime(scanAt);
        final ethLabel =
            EthiopianDate.fromGregorian(DateTime(l.year, l.month, l.day)).label;
        final time12 = _to12h(l.hour, l.minute);
        _showOutcome(
          'warning',
          tr(context, 'scan_offline_saved'),
          '$time12\n$ethLabel',
          autoClose: true,
        );
      }
      return;
    }

    final res = await ApiService().staffAttendanceScan(
      staffId: staffId,
      staffName: staffName,
      scanAt: scanAtIso,
      app: 'staff',
      scannedBy: staffName,
    );

    if (!mounted) return;

    if (res['ok'] == true) {
      await prefs.setString(_scopedKey(_lastScanKey), scanAtIso);
      final type = '${res['type'] ?? 'check_in'}';
      final time12 = _time12FromHHMM('${res['time'] ?? ''}').isNotEmpty
          ? _time12FromHHMM('${res['time'] ?? ''}')
          : _to12h(_ethiopiaTime(scanAt).hour, _ethiopiaTime(scanAt).minute);
      final resultMap = {
        'scanAt': scanAtIso,
        'type': type,
        'time12': time12,
        'status': '${res['status'] ?? 'PRESENT'}',
        'shiftType': '${res['shiftType'] ?? ''}',
        'ethLabel': _ethLabelFromResponse(res['ethiopianDate'], scanAt),
      };
      await prefs.setString(_scopedKey(_lastResultKey), jsonEncode(resultMap));
      if (!mounted) return;
      _storedOutcome = resultMap;
      setState(() => _busy = false);
      _showOutcome('success', _titleFor(resultMap), _detailFor(resultMap),
          autoClose: true);
      return;
    }

    // Network failure while marked online → save offline and sync later.
    if (res['offline'] == true) {
      await _saveOffline(staffId, staffName, scanAtIso);
      if (!mounted) return;
      setState(() => _busy = false);
      final l = _ethiopiaTime(scanAt);
      final ethLabel =
          EthiopianDate.fromGregorian(DateTime(l.year, l.month, l.day)).label;
      _showOutcome(
        'warning',
        tr(context, 'scan_offline_saved'),
        '${_to12h(l.hour, l.minute)}\n$ethLabel',
        autoClose: true,
      );
      return;
    }

    setState(() => _busy = false);
    if (res['code'] == 'COOLDOWN' || res['code'] == 'COMPLETED') {
      final serverMsg = '${res['message'] ?? ''}'.trim();
      final stored = _storedOutcome ?? await _readLastResult();
      if (serverMsg.isNotEmpty) {
        // Server tells which app/account already scanned (e.g. Admin app).
        _showOutcome('warning', serverMsg,
            stored != null ? _detailFor(stored) : null,
            autoClose: false);
      } else if (stored != null) {
        _storedOutcome = stored;
        _showOutcome('success', _titleFor(stored), _detailFor(stored),
            autoClose: false);
      } else {
        _showOutcome('success', tr(context, 'scan_check_in_done'), null);
      }
    } else {
      _showOutcome('error', '${res['message'] ?? tr(context, 'scan_error')}', null);
    }
  }

  Future<void> _saveOffline(
      String staffId, String staffName, String scanAtIso) async {
    await OfflineService.enqueue('staff_scan', {
      'staffId': staffId,
      'staffName': staffName,
      'scanAt': scanAtIso,
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_scopedKey(_lastScanKey), scanAtIso);
  }

  void _showOutcome(String type, String title, String? detail,
      {bool autoClose = false}) {
    if (!mounted) return;
    setState(() {
      _outcome = {'type': type, 'title': title, 'detail': detail};
    });
    _autoCloseTimer?.cancel();
    if (autoClose) {
      _autoCloseTimer = Timer(const Duration(seconds: 5), () {
        if (mounted) Navigator.of(context).maybePop(true);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final outcome = _outcome;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(tr(context, 'scan_attendance')),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(onDetect: _onDetect),
          // Scan frame + hint
          IgnorePointer(
            child: Column(
              children: [
                const SizedBox(height: 24),
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 24),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    tr(context, 'scan_hint'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
                const Spacer(),
                Container(
                  width: 230,
                  height: 230,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white, width: 3),
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                const Spacer(flex: 2),
              ],
            ),
          ),
          if (_busy)
            Container(
              color: Colors.black.withValues(alpha: 0.45),
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(color: Colors.white),
                  const SizedBox(height: 12),
                  Text(
                    tr(context, 'scan_processing'),
                    style: const TextStyle(color: Colors.white),
                  ),
                ],
              ),
            ),
          if (outcome != null)
            Positioned(
              left: 16,
              right: 16,
              bottom: 24,
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: const [
                    BoxShadow(
                        color: Color(0x66000000),
                        blurRadius: 24,
                        offset: Offset(0, 10)),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: _outcomeColor(outcome['type'] as String)
                            .withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        outcome['type'] == 'success'
                            ? Icons.check_circle_rounded
                            : outcome['type'] == 'warning'
                                ? Icons.schedule_rounded
                                : Icons.error_outline_rounded,
                        color: _outcomeColor(outcome['type'] as String),
                        size: 34,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '${outcome['title']}',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: _outcomeColor(outcome['type'] as String),
                      ),
                    ),
                    if ((outcome['detail'] ?? '').toString().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        '${outcome['detail']}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13, color: Colors.black87),
                      ),
                    ],
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: FilledButton.icon(
                        onPressed: () {
                          _autoCloseTimer?.cancel();
                          setState(() => _outcome = null);
                        },
                        icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                        label: Text(tr(context, 'scan_again')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Color _outcomeColor(String type) {
    switch (type) {
      case 'success':
        return const Color(0xFF2E7D32);
      case 'warning':
        return const Color(0xFFE8872B);
      default:
        return const Color(0xFFE23B3B);
    }
  }
}
