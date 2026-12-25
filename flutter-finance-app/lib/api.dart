import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'brand.dart';
import 'page_catalog.dart';

class ApiResult {
  final int status;
  final dynamic body;
  ApiResult(this.status, this.body);

  bool get ok => status >= 200 && status < 300;
  bool get offlineQueued => status == 202 && map?['offlineQueued'] == true;

  Map<String, dynamic>? get map => body is Map ? Map<String, dynamic>.from(body as Map) : null;

  Map<String, dynamic>? get data {
    final m = map;
    if (m == null) return null;
    final d = m['data'];
    if (d is Map) return Map<String, dynamic>.from(d);
    return null;
  }

  List<dynamic>? get list {
    if (body is List) return body as List;
    final d = map?['data'];
    if (d is List) return d;
    return null;
  }

  String? get errorMessage {
    final m = map;
    if (m == null) return null;
    String? fromError(dynamic e) {
      if (e == null) return null;
      if (e is String) return e;
      if (e is Map) {
        final msg = e['message'] ?? e['error'] ?? e['details'];
        if (msg != null) return msg.toString();
      }
      return e.toString();
    }
    final err = fromError(m['error']);
    final detail = fromError(m['details']);
    final msg = fromError(m['message']);
    // Backends often return a generic error plus the real reason in
    // `details` (e.g. "Failed to add student" + "Machine ID X already
    // added..."). Always surface the specific reason to the user.
    if (detail != null && detail.trim().isNotEmpty && detail != err &&
        (err == null || err == 'SYSTEM_ERROR' || err.startsWith('Failed') || err == 'Error')) {
      return detail;
    }
    return err ?? msg ?? detail;
  }
}

/// UI state for offline queue / sync banner.
class OfflineSyncState {
  final String? message;
  final int pending;
  final bool syncing;
  final bool success;
  const OfflineSyncState({this.message, this.pending = 0, this.syncing = false, this.success = false});
}

class Api {
  // One shared HTTP client keeps connections alive (reuses TLS sessions),
  // which makes every screen load noticeably faster.
  static final http.Client _client = http.Client();
  static String? token;
  static Map<String, dynamic>? user;
  static void Function()? onUnauthorized;

  // ---------------------------------------------------------------- offline
  static const String _queuePrefKey = 'finance_offline_queue_v1';
  static const String _offlineQueuedMsg = 'Internet is weak — your change was saved offline. It will be sent automatically when the connection returns.';
  static const String _offlineSyncedMsg = 'Offline changes synced to server successfully.';
  static const String _offlinePendingMsg = 'Internet is weak. Your offline changes are waiting to sync.';
  static final ValueNotifier<OfflineSyncState> offlineState = ValueNotifier(const OfflineSyncState());
  static final Random _rng = Random.secure();
  static Timer? _offlineTimer;
  static Timer? _messageTimer;
  static bool _flushing = false;
  static List<Map<String, dynamic>> _queue = [];
  static bool _offlineReady = false;

  static Future<void> initOffline() async {
    if (_offlineReady) return;
    _offlineReady = true;
    await _loadQueue();
    _offlineTimer?.cancel();
    _offlineTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (token != null && token!.isNotEmpty && _queue.isNotEmpty) flushOffline();
    });
    if (token != null && token!.isNotEmpty && _queue.isNotEmpty) {
      Future.delayed(const Duration(seconds: 2), () => flushOffline());
    }
  }

  static Future<void> _loadQueue() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_queuePrefKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _queue = decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        }
      }
    } catch (_) {
      _queue = [];
    }
    _publishOffline();
  }

  static Future<void> _saveQueue() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_queuePrefKey, jsonEncode(_queue));
    } catch (_) {}
  }

  static void _publishOffline({String? message, bool syncing = false, bool success = false}) {
    offlineState.value = OfflineSyncState(
      message: message,
      pending: _queue.length,
      syncing: syncing,
      success: success,
    );
  }

  static void _showMessage(String text, {bool success = false, int seconds = 7, bool syncing = false}) {
    _messageTimer?.cancel();
    offlineState.value = OfflineSyncState(message: text, pending: _queue.length, syncing: syncing, success: success);
    _messageTimer = Timer(Duration(seconds: seconds), () {
      if (_queue.isNotEmpty && !syncing) {
        _publishOffline(message: _offlinePendingMsg);
      } else if (_queue.isEmpty) {
        _publishOffline();
      }
    });
  }

  static String _newRequestId() {
    final now = DateTime.now().microsecondsSinceEpoch;
    final r1 = _rng.nextInt(0x7fffffff);
    final r2 = _rng.nextInt(0x7fffffff);
    return 'off_${now.toRadixString(36)}_${r1.toRadixString(36)}${r2.toRadixString(36)}';
  }

  static bool _shouldQueuePath(String path) {
    if (path.startsWith('/finance-app/')) return false;
    if (path.startsWith('/super-finance/change')) return false;
    return true;
  }

  static bool _weakStatus(int status) => status == 0 || status == 408 || status == 502 || status == 503 || status == 504;

  static Future<ApiResult> _queueMutation(String method, String path, String? branch, Map<String, dynamic>? body) async {
    final item = <String, dynamic>{
      'id': _newRequestId(),
      'method': method,
      'path': path,
      'branch': branch,
      'body': body,
      'createdAt': DateTime.now().toIso8601String(),
      'attempts': 0,
    };
    _queue.add(item);
    await _saveQueue();
    _showMessage(_offlineQueuedMsg, seconds: 8);
    return ApiResult(202, {
      'success': true,
      'offlineQueued': true,
      'queueId': item['id'],
      'message': _offlineQueuedMsg,
    });
  }

  /// Send queued mutations in order, one at a time. Each item keeps the same
  /// X-Idempotency-Key across retries, and the server also serializes payments
  /// with PostgreSQL advisory locks, so the same change cannot be posted twice.
  static Future<void> flushOffline() async {
    if (_flushing || token == null || token!.isEmpty || _queue.isEmpty) return;
    _flushing = true;
    _messageTimer?.cancel();
    offlineState.value = OfflineSyncState(message: 'Syncing offline changes...', pending: _queue.length, syncing: true);
    bool hadError = false;
    String? errorMessage;
    try {
      while (_queue.isNotEmpty) {
        final item = _queue.first;
        final method = (item['method'] ?? 'POST').toString().toUpperCase();
        final path = (item['path'] ?? '').toString();
        final branch = item['branch']?.toString();
        final headers = <String, String>{
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'X-Idempotency-Key': (item['id'] ?? '').toString(),
          if (branch != null && branch.trim().isNotEmpty) 'x-branch-code': branch.trim().toUpperCase(),
        };
        http.Response? r;
        try {
          final uri = Uri.parse('$apiBase$path');
          final bodyStr = item['body'] == null ? null : jsonEncode(item['body']);
          if (method == 'POST') {
            r = await _client.post(uri, headers: headers, body: bodyStr).timeout(const Duration(seconds: 25));
          } else if (method == 'PUT') {
            r = await _client.put(uri, headers: headers, body: bodyStr).timeout(const Duration(seconds: 25));
          } else if (method == 'DELETE') {
            r = await _client.delete(uri, headers: headers, body: bodyStr).timeout(const Duration(seconds: 25));
          } else {
            r = await _client.patch(uri, headers: headers, body: bodyStr).timeout(const Duration(seconds: 25));
          }
        } catch (_) {
          hadError = true;
          break;
        }
        final status = r.statusCode;
        dynamic decoded;
        try { decoded = jsonDecode(r.body); } catch (_) { decoded = null; }
        int? code;
        if (decoded is Map) {
          final rawCode = decoded['code'] ?? decoded['error'];
          if (rawCode is num) code = rawCode.toInt();
        }
        if (status >= 200 && status < 300) {
          _queue.removeAt(0);
          await _saveQueue();
          continue;
        }
        // Server says this idempotency key is still in progress → wait and retry later.
        final errCode = decoded is Map ? (decoded['error'] ?? decoded['code'] ?? '').toString().toUpperCase() : '';
        final errMsg = decoded is Map ? (decoded['message'] ?? decoded['error'] ?? '').toString().toLowerCase() : '';
        if (status == 409 && (errCode == 'REQUEST_IN_PROGRESS' || errMsg.contains('already being processed'))) {
          hadError = true;
          break;
        }
        // Payment duplicate guard: if a previous attempt actually created the
        // payment before the network dropped, treat it as already applied.
        if (status == 409 || errCode == 'DUPLICATE_PAYMENT' || errMsg.contains('already fully paid') || errMsg.contains('duplicate payment')) {
          _queue.removeAt(0);
          await _saveQueue();
          continue;
        }
        if (status == 401 || status == 403) {
          hadError = true;
          errorMessage = 'Session expired — login again to sync offline changes.';
          break;
        }
        if (_weakStatus(status)) {
          hadError = true;
          break;
        }
        // Permanent validation/not-found error: don't retry forever.
        item['attempts'] = (item['attempts'] as int? ?? 0) + 1;
        errorMessage ??= decoded is Map ? (decoded['message'] ?? decoded['error'] ?? 'HTTP $status').toString() : 'HTTP $status';
        _queue.removeAt(0);
        await _saveQueue();
        hadError = true;
      }
      if (_queue.isEmpty) {
        await _clearGetCache();
        _showMessage(hadError ? (errorMessage ?? 'Offline sync completed with some errors.') : _offlineSyncedMsg, success: !hadError, seconds: 6);
        onOfflineSynced?.call();
      } else if (hadError) {
        _showMessage(errorMessage ?? _offlinePendingMsg, seconds: 8);
      }
    } finally {
      _flushing = false;
    }
  }

  static void Function()? onOfflineSynced;

  static Future<bool> refreshMe() async {
    final r = await getJson('/finance-app/me');
    if (r.status == 401) return false;
    final d = r.data;
    if (d != null) {
      user = d;
      await _persist();
    }
    // A weak/offline network must not log the user out; only a real 401 does.
    return r.status != 401;
  }

  // --------------------------------------------------------------- GET cache
  static Directory? _cacheDir;
  static Future<Directory?> _getCacheDir() async {
    try {
      if (_cacheDir != null) return _cacheDir;
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}${Platform.pathSeparator}finance_offline_cache');
      if (!await dir.exists()) await dir.create(recursive: true);
      _cacheDir = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  static String _cacheKey(String path, String branch, Map<String, String>? params) {
    final keys = (params ?? const <String, String>{}).keys.toList()..sort();
    final q = keys.map((k) => '$k=${params![k]}').join('&');
    final full = '${branch.toUpperCase()}|$path|$q';
    // FNV-1a 64-bit-ish hash (two 32-bit accumulators) for a safe file name.
    int h1 = 0x811c9dc5, h2 = 0x9e3779b9;
    for (final code in full.codeUnits) {
      h1 = ((h1 ^ code) * 0x01000193) & 0xffffffff;
      h2 = ((h2 + code) * 0x85ebca6b) & 0xffffffff;
    }
    return '${h1.toRadixString(16)}_${h2.toRadixString(16)}_${full.length}.json';
  }

  static Future<void> _writeCache(String path, String branch, Map<String, String>? params, dynamic body) async {
    try {
      final dir = await _getCacheDir();
      if (dir == null) return;
      final encoded = jsonEncode({'savedAt': DateTime.now().toIso8601String(), 'body': body});
      if (encoded.length > 4 * 1024 * 1024) return;
      final file = File('${dir.path}${Platform.pathSeparator}${_cacheKey(path, branch, params)}');
      await file.writeAsString(encoded, flush: false);
    } catch (_) {}
  }

  static Future<dynamic> _readCache(String path, String branch, Map<String, String>? params) async {
    try {
      final dir = await _getCacheDir();
      if (dir == null) return null;
      final file = File('${dir.path}${Platform.pathSeparator}${_cacheKey(path, branch, params)}');
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map && decoded.containsKey('body')) return decoded['body'];
    } catch (_) {}
    return null;
  }

  static Future<void> _clearGetCache() async {
    try {
      final dir = await _getCacheDir();
      if (dir == null || !await dir.exists()) return;
      await for (final ent in dir.list()) {
        if (ent is File) {
          try { await ent.delete(); } catch (_) {}
        }
      }
    } catch (_) {}
  }

  // ------------------------------------------------------------------- core
  static ApiResult _checked(int status, dynamic body) {
    final res = ApiResult(status, body);
    if (status == 401 && (token ?? '').isNotEmpty) {
      onUnauthorized?.call();
    }
    return res;
  }

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    token = p.getString('finance_app_token');
    final raw = p.getString('finance_app_user');
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) user = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
  }

  static Future<void> _persist() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('finance_app_token', token ?? '');
    await p.setString('finance_app_user', jsonEncode(user ?? {}));
  }

  static Future<String?> login(String username, String password, {String? branchCode}) async {
    try {
      final r = await http
          .post(
            Uri.parse('$apiBase/finance-app/mobile-login'),
            headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
            body: jsonEncode({
              'username': username.trim(),
              'password': password,
              if (branchCode != null && branchCode.trim().isNotEmpty) 'branchCode': branchCode.trim().toUpperCase(),
            }),
          )
          .timeout(const Duration(seconds: 35));
      final decoded = jsonDecode(r.body);
      if (r.statusCode == 200 && decoded['success'] == true) {
        token = decoded['token']?.toString();
        user = decoded['user'] is Map ? Map<String, dynamic>.from(decoded['user'] as Map) : {};
        await _persist();
        Future.delayed(const Duration(milliseconds: 500), () => flushOffline());
        return null;
      }
      return (decoded['error'] ?? decoded['message'] ?? 'Login failed').toString();
    } catch (e) {
      return 'Connection error. Check your internet and try again.';
    }
  }

  static Future<void> logout() async {
    token = null;
    user = null;
    final p = await SharedPreferences.getInstance();
    await p.remove('finance_app_token');
    await p.remove('finance_app_user');
  }

  static Future<List<Map<String, String>>> loginBranches() async {
    final r = await getJson('/finance-app/login-branches');
    if (r.status != 200) return const [];
    final raw = r.list ?? (r.map?['data'] is List ? r.map!['data'] as List : const []);
    final out = <Map<String, String>>[];
    for (final e in raw.whereType<Map>()) {
      out.add({
        'branchCode': (e['branchCode'] ?? '').toString().toUpperCase(),
        'branchName': (e['branchName'] ?? e['branchCode'] ?? '').toString(),
      });
    }
    return out;
  }

  static Map<String, String> _headers() => {
        if (token != null && token!.isNotEmpty) 'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      };

  static Future<ApiResult> getJson(String path, {Map<String, String>? params}) async {
    try {
      var uri = Uri.parse('$apiBase$path');
      if (params != null && params.isNotEmpty) uri = uri.replace(queryParameters: params);
      final r = await _client.get(uri, headers: _headers()).timeout(const Duration(seconds: 30));
      final decoded = _decode(r.body);
      if (r.statusCode == 200) {
        _writeCache(path, '', params, decoded);
      } else if (_weakStatus(r.statusCode)) {
        final cached = await _readCache(path, '', params);
        if (cached != null) return _checked(200, cached);
      }
      return _checked(r.statusCode, decoded);
    } catch (_) {
      final cached = await _readCache(path, '', params);
      if (cached != null) return _checked(200, cached);
      return ApiResult(0, null);
    }
  }

  static Future<ApiResult> getBranchJson(String path, String branch, {Map<String, String>? params}) async {
    try {
      var uri = Uri.parse('$apiBase$path');
      if (params != null && params.isNotEmpty) uri = uri.replace(queryParameters: params);
      final headers = {..._headers()};
      if (branch.trim().isNotEmpty) headers['x-branch-code'] = branch.trim().toUpperCase();
      final r = await _client.get(uri, headers: headers).timeout(const Duration(seconds: 30));
      final decoded = _decode(r.body);
      if (r.statusCode == 200) {
        _writeCache(path, branch, params, decoded);
      } else if (_weakStatus(r.statusCode)) {
        final cached = await _readCache(path, branch, params);
        if (cached != null) return _checked(200, cached);
      }
      return _checked(r.statusCode, decoded);
    } catch (_) {
      final cached = await _readCache(path, branch, params);
      if (cached != null) return _checked(200, cached);
      return ApiResult(0, null);
    }
  }

  static Future<ApiResult> postMultipartBranch(String path, String branch, Map<String, String> fields) async {
    try {
      final uri = Uri.parse('$apiBase$path');
      final request = http.MultipartRequest('POST', uri);
      if (token != null && token!.isNotEmpty) request.headers['Authorization'] = 'Bearer $token';
      if (branch.trim().isNotEmpty) request.headers['x-branch-code'] = branch.trim().toUpperCase();
      request.headers['Accept'] = 'application/json';
      request.fields.addAll(fields);
      final streamed = await _client.send(request).timeout(const Duration(seconds: 40));
      final body = await streamed.stream.bytesToString();
      if (_weakStatus(streamed.statusCode) && _shouldQueuePath(path) && token != null && token!.isNotEmpty) {
        return _queueMutation('POST', path, branch, Map<String, dynamic>.from(fields));
      }
      return _checked(streamed.statusCode, _decode(body));
    } catch (e) {
      if (_shouldQueuePath(path) && token != null && token!.isNotEmpty) {
        return _queueMutation('POST', path, branch, Map<String, dynamic>.from(fields));
      }
      return ApiResult(0, {'error': e.toString()});
    }
  }

  static Map<String, String> _branchHeaders(String? branch) {
    final h = {..._headers()};
    if (branch != null && branch.trim().isNotEmpty) h['x-branch-code'] = branch.trim().toUpperCase();
    return h;
  }

  static Future<ApiResult> postJson(String path, [Map<String, dynamic>? body, String? branch]) async {
    try {
      final r = await http
          .post(Uri.parse('$apiBase$path'), headers: _branchHeaders(branch), body: jsonEncode(body ?? {}))
          .timeout(const Duration(seconds: 25));
      final decoded = _decode(r.body);
      if (_weakStatus(r.statusCode) && _shouldQueuePath(path) && token != null && token!.isNotEmpty) {
        return _queueMutation('POST', path, branch, body ?? {});
      }
      // A wrong "current password" in Settings must show an error, not log out.
      if (r.statusCode == 401 && (path == '/finance-app/verify-password' || path == '/finance-app/change-password')) {
        return ApiResult(r.statusCode, decoded);
      }
      return _checked(r.statusCode, decoded);
    } catch (_) {
      if (_shouldQueuePath(path) && token != null && token!.isNotEmpty) {
        return _queueMutation('POST', path, branch, body ?? {});
      }
      return ApiResult(0, {'error': 'Connection error'});
    }
  }

  static Future<ApiResult> putJson(String path, Map<String, dynamic> body, {String? branch}) async {
    try {
      final r = await http
          .put(Uri.parse('$apiBase$path'), headers: _branchHeaders(branch), body: jsonEncode(body))
          .timeout(const Duration(seconds: 25));
      final decoded = _decode(r.body);
      if (_weakStatus(r.statusCode) && _shouldQueuePath(path) && token != null && token!.isNotEmpty) {
        return _queueMutation('PUT', path, branch, body);
      }
      return _checked(r.statusCode, decoded);
    } catch (_) {
      if (_shouldQueuePath(path) && token != null && token!.isNotEmpty) {
        return _queueMutation('PUT', path, branch, body);
      }
      return ApiResult(0, {'error': 'Connection error'});
    }
  }

  static Future<ApiResult> deleteJson(String path, {String? branch}) async {
    try {
      final r = await _client.delete(Uri.parse('$apiBase$path'), headers: _branchHeaders(branch)).timeout(const Duration(seconds: 25));
      final decoded = _decode(r.body);
      if (_weakStatus(r.statusCode) && _shouldQueuePath(path) && token != null && token!.isNotEmpty) {
        return _queueMutation('DELETE', path, branch, null);
      }
      return _checked(r.statusCode, decoded);
    } catch (_) {
      if (_shouldQueuePath(path) && token != null && token!.isNotEmpty) {
        return _queueMutation('DELETE', path, branch, null);
      }
      return ApiResult(0, {'error': 'Connection error'});
    }
  }

  static dynamic _decode(String body) {
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> get permissions {
    final p = user?['permissions'];
    return p is Map ? Map<String, dynamic>.from(p) : <String, dynamic>{};
  }

  static bool get isSuperFinance {
    if (user == null) return false;
    return user?['accountType'] == 'super_finance' ||
        user?['role'] == 'super_finance' ||
        permissions['allPages'] == true;
  }

  static String get accountType => isSuperFinance ? 'super_finance' : 'finance';

  static List<String> get grantedTabs {
    if (isSuperFinance) return allPageKeys;
    final tabs = permissions['tabs'];
    if (tabs is List) {
      return tabs.map((e) => e.toString()).where(allPageKeys.contains).toList();
    }
    // Finance accounts only see explicitly granted pages (never all pages).
    return const [];
  }

  static bool canSee(String pageKey) {
    if (isSuperFinance) return true;
    final tabs = permissions['tabs'];
    if (tabs is List) return tabs.map((e) => e.toString()).contains(pageKey);
    return false;
  }

  static String get username => (user?['username'] ?? '').toString();
  static String get fullName => (user?['fullName'] ?? user?['name'] ?? username).toString();
  static String? get branchCode => user?['branchCode']?.toString();

  static List<Map<String, dynamic>> get branches {
    final raw = user?['branches'];
    if (raw is List) return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    return const [];
  }

  static List<String> get allowedBranches {
    final raw = user?['allowedBranches'];
    if (raw is List) return raw.map((e) => e.toString().toUpperCase()).toList();
    return branches.map((b) => (b['branchCode'] ?? '').toString().toUpperCase()).where((e) => e.isNotEmpty).toList();
  }
}
