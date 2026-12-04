import 'dart:convert';
import 'package:http/http.dart' as http;
import '../constants/api_constants.dart';
import 'storage_service.dart';

/// Smart reports + homework API (served by /api/staff-smart).
class SmartService {
  static Map<String, String> get _headers {
    final token = StorageService.token ?? '';
    final branch =
        (StorageService.branchCode ?? StorageService.savedBranchCode ?? '').toUpperCase();
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      if (branch.isNotEmpty) 'x-branch-code': branch,
    };
  }

  static Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('${ApiConstants.baseUrl}/api/staff-smart$path')
          .replace(queryParameters: query);

  static Future<Map<String, dynamic>> _ok(http.Response res) async {
    dynamic body;
    try {
      body = jsonDecode(res.body);
    } catch (_) {
      body = null;
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final msg = body is Map ? (body['error'] ?? body['message']) : null;
      throw Exception(msg?.toString() ?? 'HTTP ${res.statusCode}');
    }
    if (body is Map<String, dynamic>) return body;
    if (body is Map) return Map<String, dynamic>.from(body);
    return {};
  }

  static Future<List<String>> classes() async {
    final res = await http
        .get(Uri.parse('${ApiConstants.baseUrl}/api/mark-list/classes'),
            headers: _headers)
        .timeout(const Duration(seconds: 25));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Could not load classes (HTTP ${res.statusCode})');
    }
    dynamic body;
    try {
      body = jsonDecode(res.body);
    } catch (_) {
      body = null;
    }
    final raw = body is List ? body : (body is Map ? (body['classes'] ?? body['data']) : null);
    if (raw is List) {
      return raw
          .map((e) => e is Map
              ? (e['class_name'] ?? e['name'] ?? e['id'])?.toString() ?? ''
              : e.toString())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return [];
  }

  static Future<List<Map<String, dynamic>>> subjectMappings() async {
    final res = await http
        .get(Uri.parse('${ApiConstants.baseUrl}/api/mark-list/subjects-classes'),
            headers: _headers)
        .timeout(const Duration(seconds: 25));
    dynamic body;
    try {
      body = jsonDecode(res.body);
    } catch (_) {
      body = null;
    }
    final raw = body is Map ? (body['mappings'] ?? body['data']) : body;
    if (raw is List) {
      return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  static Future<int> termCount() async {
    try {
      final res = await http
          .get(Uri.parse('${ApiConstants.baseUrl}/api/mark-list/config'),
              headers: _headers)
          .timeout(const Duration(seconds: 20));
      final body = await _ok(res);
      final count = int.tryParse(
              '${body['term_count'] ?? body['terms'] ?? body['data']?['term_count'] ?? ''}') ??
          2;
      return count > 0 ? count : 2;
    } catch (_) {
      return 2;
    }
  }

  static Future<Map<String, dynamic>> attendance({
    required String className,
    required String from,
    required String to,
  }) async {
    final res = await http
        .get(_uri('/attendance', {'className': className, 'from': from, 'to': to}),
            headers: _headers)
        .timeout(const Duration(seconds: 30));
    return _ok(res);
  }

  static Future<List<Map<String, dynamic>>> marks({
    String? subjectName,
    required String className,
    required int termNumber,
  }) async {
    final res = await http
        .get(
            _uri('/marks', {
              if (subjectName != null && subjectName.isNotEmpty)
                'subjectName': subjectName,
              'className': className,
              'termNumber': '$termNumber',
            }),
            headers: _headers)
        .timeout(const Duration(seconds: 35));
    final body = await _ok(res);
    final list = body['assignments'];
    if (list is List) {
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  static Future<Map<String, dynamic>> attendanceRanking({
    required String from,
    required String to,
  }) async {
    final res = await http
        .get(_uri('/attendance-ranking', {'from': from, 'to': to}),
            headers: _headers)
        .timeout(const Duration(seconds: 60));
    return _ok(res);
  }

  static Future<List<Map<String, dynamic>>> homeworkList(String teacher) async {
    final res = await http
        .get(_uri('/homework', {'teacher': teacher}), headers: _headers)
        .timeout(const Duration(seconds: 25));
    final body = await _ok(res);
    final list = body['data'];
    if (list is List) {
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  static Future<List<Map<String, dynamic>>> homeworkReport({
    String? className,
    String? from,
    String? to,
  }) async {
    final query = <String, String>{
      if (className != null && className.isNotEmpty) 'className': className,
      if (from != null && from.isNotEmpty) 'from': from,
      if (to != null && to.isNotEmpty) 'to': to,
    };
    final res = await http
        .get(_uri('/homework', query), headers: _headers)
        .timeout(const Duration(seconds: 30));
    final body = await _ok(res);
    final list = body['data'];
    if (list is List) {
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  static Future<Map<String, dynamic>> homeworkDetail(int id) async {
    final res = await http
        .get(_uri('/homework/$id'), headers: _headers)
        .timeout(const Duration(seconds: 25));
    final body = await _ok(res);
    return Map<String, dynamic>.from(body['data'] as Map);
  }

  static Future<Map<String, dynamic>> createHomework({
    required String teacherName,
    required String className,
    required String subjectName,
    required String title,
    required num maxScore,
    String? image,
    required String date,
  }) async {
    final res = await http
        .post(_uri('/homework'),
            headers: _headers,
            body: jsonEncode({
              'teacherName': teacherName,
              'className': className,
              'subjectName': subjectName,
              'title': title,
              'maxScore': maxScore,
              'image': image,
              'date': date,
            }))
        .timeout(const Duration(seconds: 40));
    final body = await _ok(res);
    return Map<String, dynamic>.from(body['data'] as Map);
  }

  static Future<Map<String, dynamic>> saveScore({
    required int homeworkId,
    required String schoolId,
    required String studentName,
    required num score,
    required String date,
  }) async {
    final res = await http
        .post(_uri('/homework/$homeworkId/score'),
            headers: _headers,
            body: jsonEncode({
              'schoolId': schoolId,
              'studentName': studentName,
              'score': score,
              'date': date,
            }))
        .timeout(const Duration(seconds: 30));
    return _ok(res);
  }

  static Future<void> deleteHomework(int id) async {
    final res = await http
        .delete(_uri('/homework/$id'), headers: _headers)
        .timeout(const Duration(seconds: 25));
    await _ok(res);
  }
}
