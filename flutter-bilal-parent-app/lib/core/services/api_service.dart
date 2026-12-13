import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../constants/api_constants.dart';
import '../services/storage_service.dart';
import '../../models/models.dart';

class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  // T5: global request timeout — on slow internet requests used to hang
  // forever. 25s is long enough for weak connections, short enough to show
  // a clear error instead of an endless spinner.
  static const Duration _timeout = Duration(seconds: 12);

  /// T5: GET with timeout + one retry on network failure (slow connections
  /// often drop the first request; a single silent retry fixes most of them).
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
    try {
      return await http
          .get(url, headers: headers)
          .timeout(_timeout);
    } on SocketException {
      // one silent retry (fresh connection) — only on network failure
      return await http.get(url, headers: headers).timeout(_timeout);
    }
  }

  String _handleError(dynamic e) {
    if (e is SocketException || e.toString().contains('SocketException') || e.toString().contains('Failed host lookup')) {
      return 'Connection issue. Please check your internet.';
    }
    if (e is ApiException) return e.message;
    return 'An unexpected error occurred.';
  }

  Future<Map<String, dynamic>> login({
    required String branchCode,
    required String username,
    required String password,
  }) async {
    try {
      final res = await http.post(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.login}'),
        headers: ApiConstants.publicHeaders(),
        body: jsonEncode({
          'branchCode': branchCode,
          'username': username,
          'password': password,
          'userType': 'guardian',
        }),
      );
      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data['success'] == true) {
        return data;
      }
      throw ApiException(data['message'] ?? data['error'] ?? 'Login failed');
    } catch (e) {
      throw ApiException(_handleError(e));
    }
  }

  Map<String, String> _headers() => ApiConstants.authHeaders(
        StorageService.token ?? '',
        StorageService.branchCode ?? '',
      );

  // Usernames such as "a/raxmanxussen_7106" contain a slash. Inserting them
  // raw into a URL splits the path and the server responds 404, so the app
  // showed "No wards found" / "Failed to load marks". Encode every value that
  // becomes a path segment.
  String _seg(String value) => Uri.encodeComponent(value.trim());

  Future<User> guardianProfile(String username) async {
    try {
      final res = await get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.guardianProfile}/${_seg(username)}'),
        headers: _headers(),
      );
      final data = jsonDecode(res.body);
      if (res.statusCode == 200) {
        final role = data['role'] ?? 'guardian';
        
        // Extract guardian name and phone from the first student if available
        String? guardianName;
        String? guardianPhone;
        if (data['student'] is List && (data['student'] as List).isNotEmpty) {
          final firstStudent = data['student'][0];
          guardianName = firstStudent['guardian_name']?.toString();
          guardianPhone = firstStudent['guardian_phone']?.toString();
        }
        
        return User(
          id: data['id'] ?? 0,
          username: username,
          name: guardianName ?? username,
          role: role,
          branchCode: StorageService.branchCode ?? '',
          phone: guardianPhone,
        );
      }
      throw ApiException('Failed to load profile');
    } catch (e) {
      throw ApiException(_handleError(e));
    }
  }

  Future<List<Ward>> guardianWards(String username) async {
    // 1. Direct profile fetch (returns all wards for this guardian)
    try {
      final res = await get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.guardianProfile}/${_seg(username)}'),
        headers: _headers(),
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['student'] is List) {
          final list = (data['student'] as List)
              .map((s) => Ward.fromJson(Map<String, dynamic>.from(s as Map)))
              .toList();
          if (list.isNotEmpty) return list;
        } else if (data is List) {
          final list = data
              .map((s) => Ward.fromJson(Map<String, dynamic>.from(s as Map)))
              .toList();
          if (list.isNotEmpty) return list;
        }
      }
    } catch (_) {}

    // 2. Fallback to guardianList if profile failed
    try {
      final res = await get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.guardianList}'),
        headers: _headers(),
      );
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body) as List;
        Map<String, dynamic>? me;
        for (final g in list) {
          if (g is Map && g['guardian_username']?.toString() == username) {
            me = Map<String, dynamic>.from(g);
            break;
          }
        }
        if (me == null) {
          for (final g in list) {
            if (g is Map &&
                (g['guardian_phone']?.toString() == username ||
                 g['id']?.toString() == username)) {
              me = Map<String, dynamic>.from(g);
              break;
            }
          }
        }
        if (me == null && list.isNotEmpty && list.length == 1) {
          me = Map<String, dynamic>.from(list.first as Map);
        }
        if (me != null && me['students'] is List) {
          return (me['students'] as List)
              .map((s) => Ward.fromJson(Map<String, dynamic>.from(s as Map)))
              .toList();
        }
      }
    } catch (e) {
      // Return empty list on error for wards
    }
    return [];
  }


  /// Like [guardianWards], but returns [] when the guardian genuinely has no
  /// wards and null only when the request failed. The provider needs this to
  /// remove students that were deleted or moved to another guardian instead
  /// of restoring them from the offline cache.
  Future<List<Ward>?> guardianWardsStrict(String username) async {
    try {
      final res = await get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.guardianProfile}/${_seg(username)}'),
        headers: _headers(),
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['student'] is List) {
          return (data['student'] as List)
              .map((s) => Ward.fromJson(Map<String, dynamic>.from(s as Map)))
              .toList();
        }
        if (data is List) {
          return data
              .map((s) => Ward.fromJson(Map<String, dynamic>.from(s as Map)))
              .toList();
        }
        return null;
      }
      if (res.statusCode == 404) {
        // The guardian exists but has no active wards.
        return <Ward>[];
      }
    } catch (_) {
      return null;
    }

    // Profile failed -> use the guardian list (it groups by phone, same as web).
    try {
      final res = await get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.guardianList}'),
        headers: _headers(),
      );
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body) as List;
        Map<String, dynamic>? me;
        for (final g in list) {
          if (g is Map && g['guardian_username']?.toString() == username) {
            me = Map<String, dynamic>.from(g);
            break;
          }
        }
        if (me == null) {
          for (final g in list) {
            if (g is Map &&
                (g['guardian_phone']?.toString() == username ||
                    g['id']?.toString() == username)) {
              me = Map<String, dynamic>.from(g);
              break;
            }
          }
        }
        if (me != null && me['students'] is List) {
          return (me['students'] as List)
              .map((s) => Ward.fromJson(Map<String, dynamic>.from(s as Map)))
              .toList();
        }
        return null;
      }
    } catch (_) {}
    return null;
  }

  Future<GuardianMarksResponse> guardianMarks(String username) async {
    try {
      final res = await get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.guardianMarks}/${_seg(username)}'),
        headers: _headers(),
      );
      if (res.statusCode == 200) {
        return GuardianMarksResponse.fromJson(jsonDecode(res.body));
      }
      throw ApiException('Failed to load marks');
    } catch (e) {
      throw ApiException(_handleError(e));
    }
  }

  Future<Map<String, dynamic>> guardianHomework(String username) async {
    final res = await get(
      Uri.parse('${ApiConstants.baseUrl}/api/guardian-homework/${_seg(username)}'),
      headers: _headers(),
    );
    if (res.statusCode == 200) {
      final body = jsonDecode(res.body);
      if (body is Map<String, dynamic>) return body;
      if (body is Map) return Map<String, dynamic>.from(body);
      return {};
    }
    throw ApiException('Failed to load homework');
  }

  Future<Map<String, dynamic>> submitHomework({
    required String username,
    required int homeworkId,
    required String schoolId,
    required String studentName,
  }) async {
    final res = await http.post(
      Uri.parse(
          '${ApiConstants.baseUrl}/api/guardian-homework/${_seg(username)}/$homeworkId/submit'),
      headers: _headers(),
      body: jsonEncode({
        'schoolId': schoolId,
        'studentName': studentName,
      }),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final body = jsonDecode(res.body);
      if (body is Map<String, dynamic>) return body;
      if (body is Map) return Map<String, dynamic>.from(body);
      return {};
    }
    throw ApiException('Failed to submit homework');
  }

  Future<Map<String, dynamic>> sendPermissionRequest({
    required String guardianUsername,
    required String studentName,
    required String className,
    required String schoolId,
    required List<String> days,
    required String reason,
    String? phone,
  }) async {
    final res = await http.post(
      Uri.parse('${ApiConstants.baseUrl}/api/permissions/request'),
      headers: _headers(),
      body: jsonEncode({
        'guardianUsername': guardianUsername,
        'studentName': studentName,
        'className': className,
        'schoolId': schoolId,
        'days': days,
        'reason': reason,
        if (phone != null && phone.isNotEmpty) 'phone': phone,
      }),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final body = jsonDecode(res.body);
      if (body is Map<String, dynamic>) return body;
      if (body is Map) return Map<String, dynamic>.from(body);
      return {};
    }
    String message = 'Failed to send permission request';
    try {
      final body = jsonDecode(res.body);
      if (body is Map && body['error'] != null) message = body['error'].toString();
    } catch (_) {}
    throw ApiException(message);
  }

  Future<List<Map<String, dynamic>>> myPermissionRequests(String username) async {
    final res = await http.get(
      Uri.parse(
          '${ApiConstants.baseUrl}/api/permissions/my?guardianUsername=${Uri.encodeQueryComponent(username)}'),
      headers: _headers(),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final body = jsonDecode(res.body);
      final data = body is Map ? body['data'] : null;
      if (data is List) {
        return data.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
      return [];
    }
    return [];
  }

  Future<GuardianPaymentsResponse> guardianPayments(String username) async {
    try {
      final res = await get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.guardianPayments}/${_seg(username)}'),
        headers: _headers(),
      );
      if (res.statusCode == 200) {
        return GuardianPaymentsResponse.fromJson(jsonDecode(res.body));
      }
      throw ApiException('Failed to load payments');
    } catch (e) {
      throw ApiException(_handleError(e));
    }
  }

  Future<List<Post>> guardianPosts([String? schoolId]) async {
    // 1. If schoolId is provided and numeric, try guardian profile posts
    final numericId = schoolId != null ? int.tryParse(schoolId) : null;
    if (numericId != null) {
      try {
        final res = await get(
          Uri.parse('${ApiConstants.baseUrl}${ApiConstants.guardianPosts}/$numericId'),
          headers: _headers(),
        );
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          final list = data is List ? data : (data['posts'] is List ? data['posts'] : []);
          final posts = (list as List).map((p) => Post.fromJson(p)).toList();
          if (posts.isNotEmpty) return posts;
        }
      } catch (_) {}
    }

    // 2. Fallback to general feed (/api/posts/feed)
    try {
      final feedRes = await get(
        Uri.parse('${ApiConstants.baseUrl}/api/posts/feed'),
        headers: _headers(),
      );
      if (feedRes.statusCode == 200) {
        final data = jsonDecode(feedRes.body);
        final list = data is List ? data : (data['posts'] is List ? data['posts'] : []);
        return (list as List).map((p) => Post.fromJson(p)).toList();
      }
    } catch (_) {}
    return [];
  }

  // 4.1: like a post - PUT /api/posts/{id}/like (server also accepts POST)
  Future<void> likePost(String postId) async {
    final res = await http.put(
      Uri.parse('${ApiConstants.baseUrl}${ApiConstants.postLike}/$postId/like'),
      headers: _headers(),
    );
    if (res.statusCode != 200) {
      throw ApiException('Could not like post');
    }
  }

  // 7.1: discipline faults for a class — GET /api/faults/faults/:className
  Future<List<FaultRecord>> classFaults(String className) async {
    final res = await get(
      Uri.parse('${ApiConstants.baseUrl}/api/faults/faults/${_seg(className)}'),
      headers: _headers(),
    );
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      final list = data is List ? data : (data['faults'] is List ? data['faults'] : []);
      return (list as List).map((f) => FaultRecord.fromJson(f)).toList();
    }
    return [];
  }

  /// FIX 3: real class ranking from server — GET /api/mark-list/full-ranking/:className
  /// Returns {termNumber: {rank, rankDisplay, average}} for ONE student.
  Future<Map<int, Map<String, dynamic>>> studentRanking(
      String className, String studentName) async {
    final res = await get(
      Uri.parse('${ApiConstants.baseUrl}/api/mark-list/full-ranking/${_seg(className)}'),
      headers: _headers(),
    );
    if (res.statusCode != 200) return {};
    final data = jsonDecode(res.body);
    final terms = data['terms'] as List? ?? [];
    final target = studentName.trim().toLowerCase();
    final out = <int, Map<String, dynamic>>{};
    for (final t in terms) {
      final rankings = (t['rankings'] as List?) ?? [];
      for (final r in rankings) {
        final name = (r['studentName'] ?? '').toString().trim().toLowerCase();
        if (name == target) {
          out[t['termNumber'] as int] = {
            'rank': r['rank'],
            'rankDisplay': r['rankDisplay'],
            'average': r['average'],
            'total': rankings.length, // students in class
          };
          break;
        }
      }
    }
    return out;
  }

  // 8.1: chat contacts (admins) — GET /api/chats/contacts/admins
  Future<List<Map<String, dynamic>>> contactsAdmins() async {
    final res = await get(
      Uri.parse('${ApiConstants.baseUrl}/api/chats/contacts/admins'),
      headers: _headers(),
    );
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      final list = data is List ? data : (data['admins'] is List ? data['admins'] : <dynamic>[]);
      return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return [];
  }

  // 8.1: create conversation — POST /api/chats/conversations
  Future<String?> createConversation(String type, List<Map<String, dynamic>> participants) async {
    try {
      final res = await http
          .post(
            Uri.parse('${ApiConstants.baseUrl}${ApiConstants.conversations}'),
            headers: _headers(),
            body: jsonEncode({'type': type, 'participants': participants}),
          )
          .timeout(_timeout);
      if (res.statusCode == 200 || res.statusCode == 201) {
        final data = jsonDecode(res.body);
        return (data['id'] ?? data['conversation_id'] ?? '').toString();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // 8.1: chat conversations — GET /api/chats/conversations?userId=
  Future<List<ChatConversation>> conversations(
    String userId, {
    String myUsername = '',
    String myName = '',
  }) async {
    final res = await get(
      Uri.parse('${ApiConstants.baseUrl}${ApiConstants.conversations}?userId=$userId'),
      headers: _headers(),
    );
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      final list = data is List
          ? data
          : (data['conversations'] is List
              ? data['conversations']
              : (data['data'] is List ? data['data'] : <dynamic>[]));
      return (list as List)
          .map((c) => ChatConversation.fromJson(
                c,
                myUsername: myUsername.isNotEmpty ? myUsername : userId,
                myName: myName,
              ))
          .toList();
    }
    return [];
  }

  // 8.1: messages in a conversation — GET /api/chats/conversations/:id/messages
  Future<List<ChatMessage>> conversationMessages(
    String conversationId,
    String myUsername, {
    String myUserId = '',
    String myName = '',
  }) async {
    final res = await get(
      Uri.parse('${ApiConstants.baseUrl}${ApiConstants.conversations}/$conversationId/messages'),
      headers: _headers(),
    );
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      final list = data is List
          ? data
          : (data['messages'] is List ? data['messages'] : <dynamic>[]);
      return (list as List)
          .map((m) => ChatMessage.fromJson(
                m,
                myUsername,
                myUserId: myUserId,
                myName: myName,
              ))
          .toList();
    }
    return [];
  }

  // 8.1: send message — POST /api/chats/conversations/:id/messages
  Future<void> sendMessage(String conversationId, String content) async {
    int senderId = 0;
    String senderName = '';
    String senderType = 'guardian';
    String senderUsername = '';

    final userJson = StorageService.user;
    if (userJson != null && userJson.isNotEmpty) {
      try {
        final parsed = jsonDecode(userJson) as Map<String, dynamic>;
        senderId = parsed['id'] is int ? parsed['id'] : int.tryParse(parsed['id']?.toString() ?? '') ?? 0;
        senderName = parsed['name']?.toString() ?? parsed['guardian_name']?.toString() ?? '';
        senderType = 'guardian';
        senderUsername = parsed['username']?.toString() ?? '';
      } catch (_) {}
    }

    final res = await http.post(
      Uri.parse('${ApiConstants.baseUrl}${ApiConstants.conversations}/$conversationId/messages'),
      headers: _headers(),
      body: jsonEncode({
        'content': content,
        'messageText': content, // backend expects messageText
        'senderId': senderId.toString(),
        'senderUsername': senderUsername,
        'senderType': 'guardian',
        'senderName': senderName
      }),
    );
    if (res.statusCode != 200 && res.statusCode != 201) {
      throw ApiException('Could not send message');
    }
  }

  // FIX (1B): send message WITH media — multipart/form-data with files.
  // Backend accepts upload.array('attachments', 5).
  Future<void> sendMessageWithMedia(String conversationId, String content,
      List<String> filePaths) async {
    int senderId = 0;
    String senderName = '';
    String senderType = 'guardian';

    final userJson = StorageService.user;
    if (userJson != null && userJson.isNotEmpty) {
      try {
        final parsed = jsonDecode(userJson) as Map<String, dynamic>;
        senderId = parsed['id'] is int ? parsed['id'] : int.tryParse(parsed['id']?.toString() ?? '') ?? 0;
        senderName = parsed['name']?.toString() ?? parsed['guardian_name']?.toString() ?? '';
        senderType = parsed['role']?.toString() ?? 'guardian';
      } catch (_) {}
    }

    final uri = Uri.parse(
        '${ApiConstants.baseUrl}${ApiConstants.conversations}/$conversationId/messages');
    final req = http.MultipartRequest('POST', uri);
    req.headers.addAll(_headers());
    req.fields['content'] = content;
    req.fields['messageText'] = content;
    req.fields['senderId'] = senderId.toString();
    req.fields['senderType'] = senderType;
    req.fields['senderName'] = senderName;
    for (final p in filePaths) {
      req.files.add(await http.MultipartFile.fromPath('attachments', p));
    }
    final streamed = await req.send().timeout(const Duration(seconds: 60));
    if (streamed.statusCode != 200 && streamed.statusCode != 201) {
      throw ApiException('Could not send message');
    }
  }

  Future<AttendanceSummary> monthlySummary(String className, String schoolId,
      {required int year, required int month}) async {
    try {
      final res = await get(
        Uri.parse(
            '${ApiConstants.baseUrl}${ApiConstants.monthlySummary}/${_seg(className)}/${_seg(schoolId)}?year=$year&month=$month'),
        headers: _headers(),
      );
      if (res.statusCode == 200) {
        return AttendanceSummary.fromJson(jsonDecode(res.body));
      }
    } catch (e) {
      throw ApiException(_handleError(e));
    }
    return AttendanceSummary(present: 0, absent: 0, late: 0, leave: 0, total: 0, percentage: 0);
  }

  Future<List<AttendanceDay>> studentAttendance(String className, String schoolId,
      {required int year, required int month}) async {
    try {
      final res = await get(
        Uri.parse(
            '${ApiConstants.baseUrl}${ApiConstants.studentAttendance}/${_seg(className)}/${_seg(schoolId)}?year=$year&month=$month'),
        headers: _headers(),
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = data['attendance'] as List?;
        return list?.map((d) => AttendanceDay.fromJson(d)).toList() ?? [];
      }
    } catch (e) {
      throw ApiException(_handleError(e));
    }
    return [];
  }

  Future<Map<String, dynamic>> chatConversations(String userId) async {
    try {
      final res = await get(
        Uri.parse('${ApiConstants.baseUrl}${ApiConstants.conversations}?userId=$userId'),
        headers: _headers(),
      );
      if (res.statusCode == 200) return jsonDecode(res.body);
    } catch (e) {
      // Ignore
    }
    return {};
  }

  /// T10: change password — POST /api/user-profile/guardian/change-password
  /// Returns null on success, error message string on failure.
  Future<String?> changePassword(
      String username, String currentPassword, String newPassword) async {
    try {
      final res = await http.post(
        Uri.parse('${ApiConstants.baseUrl}/api/user-profile/guardian/change-password'),
        headers: _headers(),
        body: jsonEncode({
          'username': username,
          'currentPassword': currentPassword,
          'newPassword': newPassword,
        }),
      ).timeout(_timeout);
      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data['success'] == true) return null;
      return data['error']?.toString() ?? 'Failed to change password';
    } catch (e) {
      return _handleError(e);
    }
  }

  /// T10: change username — POST /api/user-profile/guardian/change-username
  /// Returns null on success, error message string on failure.
  Future<String?> changeUsername(
      String currentUsername, String newUsername, String password) async {
    try {
      final res = await http.post(
        Uri.parse('${ApiConstants.baseUrl}/api/user-profile/guardian/change-username'),
        headers: _headers(),
        body: jsonEncode({
          'currentUsername': currentUsername,
          'newUsername': newUsername,
          'password': password,
        }),
      ).timeout(_timeout);
      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data['success'] == true) return null;
      return data['error']?.toString() ?? 'Failed to change username';
    } catch (e) {
      return _handleError(e);
    }
  }
}

class ApiException implements Exception {
  final String message;
  ApiException(this.message);
  @override
  String toString() => message;
}
