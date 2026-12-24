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
    String? teacherName,
  }) async {
    final res = await http
        .get(
            _uri('/marks', {
              if (subjectName != null && subjectName.isNotEmpty)
                'subjectName': subjectName,
              if (teacherName != null && teacherName.isNotEmpty)
                'teacherName': teacherName,
              'className': className,
              'termNumber': '$termNumber',
            }),
            headers: _headers)
        .timeout(const Duration(seconds: 30));
    final body = await _ok(res);
    final list = body['assignments'];
    if (list is List) {
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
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
    String? startDate,
    String? dueDate,
    String? startMode,
    bool saveToMarkList = false,
    int? markListTerm,
    String? markListComponent,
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
              'startDate': startDate,
              'dueDate': dueDate,
              'startMode': startMode,
              'saveToMarkList': saveToMarkList,
              'markListTerm': markListTerm,
              'markListComponent': markListComponent,
            }))
        .timeout(const Duration(seconds: 40));
    final body = await _ok(res);
    return Map<String, dynamic>.from(body['data'] as Map);
  }

  static Future<List<Map<String, dynamic>>> markComponents({
    required String className,
    required String subjectName,
    required int termNumber,
  }) async {
    final res = await http
        .get(_uri('/mark-components', {
          'className': className,
          'subjectName': subjectName,
          'termNumber': '$termNumber',
        }), headers: _headers)
        .timeout(const Duration(seconds: 20));
    final body = await _ok(res);
    final list = body['data'];
    if (list is List) {
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  static Future<Map<String, dynamic>> completeSubmissionByTeacher(int homeworkId, String schoolId) async {
    final res = await http.post(
      _uri('/homework/$homeworkId/submissions/$schoolId/complete'),
      headers: _headers,
    ).timeout(const Duration(seconds: 30));
    return _ok(res);
  }

  static Future<Map<String, dynamic>> approveSubmission(int homeworkId, String schoolId, {String? note}) async {
    final res = await http.post(
      _uri('/homework/$homeworkId/submissions/$schoolId/approve'),
      headers: _headers,
      body: jsonEncode({'note': note ?? ''}),
    ).timeout(const Duration(seconds: 30));
    return _ok(res);
  }

  static Future<Map<String, dynamic>> rejectSubmission(int homeworkId, String schoolId, String note) async {
    final res = await http.post(
      _uri('/homework/$homeworkId/submissions/$schoolId/reject'),
      headers: _headers,
      body: jsonEncode({'note': note}),
    ).timeout(const Duration(seconds: 30));
    return _ok(res);
  }

  static Future<Map<String, dynamic>> checkSubmission(int homeworkId, String schoolId) async {
    final res = await http.post(
      _uri('/homework/$homeworkId/submissions/$schoolId/check'),
      headers: _headers,
    ).timeout(const Duration(seconds: 30));
    return _ok(res);
  }

  static Future<Map<String, dynamic>> gradeSubmission(
    int homeworkId,
    String schoolId, {
    required num score,
    String? feedback,
  }) async {
    final res = await http.post(
      _uri('/homework/$homeworkId/submissions/$schoolId/grade'),
      headers: _headers,
      body: jsonEncode({'score': score, 'feedback': feedback ?? ''}),
    ).timeout(const Duration(seconds: 30));
    return _ok(res);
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
