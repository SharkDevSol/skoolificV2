import 'package:shared_preferences/shared_preferences.dart';

class StorageService {
  static const String _tokenKey = 'authToken';
  static const String _userKey = 'guardianUser';
  static const String _branchKey = 'branchCode';

  static late SharedPreferences _prefs;

  static Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
  }

  static Future<void> saveSession({
    required String token,
    required String user,
    required String branchCode,
  }) async {
    await _prefs.setString(_tokenKey, token);
    await _prefs.setString(_userKey, user);
    // 1.7: also remember branch code separately (survives logout)
    await _prefs.setString('savedBranchCode', branchCode);
    await _prefs.setString(_branchKey, branchCode);
  }

  static String? get token => _prefs.getString(_tokenKey);
  static String? get user => _prefs.getString(_userKey);
  static String? get branchCode => _prefs.getString(_branchKey);

  // 1.7: branch code that survives logout â€” for prefilling login
  static String? get savedBranchCode => _prefs.getString('savedBranchCode');

  // 1.7: manual reset of remembered branch code (from Settings)
  static Future<void> setSavedBranchCode(String code) async {
    if (code.trim().isEmpty) {
      await _prefs.remove('savedBranchCode');
    } else {
      await _prefs.setString('savedBranchCode', code.trim().toUpperCase());
    }
  }

  // 1.4: Remember Me â€” keep user signed in / remember username + password
  static bool get rememberMe => _prefs.getBool('rememberMe') ?? false;
  static String? get rememberedUsername => _prefs.getString('rememberedUsername');
  // FIX 8: password too (device-local only)
  static String? get rememberedPassword => _prefs.getString('rememberedPassword');

  static Future<void> setRememberMe(bool value,
      {String? username, String? password}) async {
    await _prefs.setBool('rememberMe', value);
    if (value && username != null && username.isNotEmpty) {
      await _prefs.setString('rememberedUsername', username);
      if (password != null && password.isNotEmpty) {
        await _prefs.setString('rememberedPassword', password);
      }
    } else if (!value) {
      await _prefs.remove('rememberedUsername');
      await _prefs.remove('rememberedPassword');
    }
  }

  // 1.1: notification prompt state â€” ask once, only if notifications off
  // ---- Biometric (fingerprint) login ----
  static bool get biometricEnabled => _prefs.getBool('biometricEnabled') ?? false;
  static bool get biometricPrompted => _prefs.getBool('biometricPrompted') ?? false;
  static Future<void> setBiometricPrompted() async =>
      _prefs.setBool('biometricPrompted', true);

  static Map<String, String>? get biometricCredentials {
    if (!biometricEnabled) return null;
    final branch = _prefs.getString('biometricBranch') ?? '';
    final username = _prefs.getString('biometricUsername') ?? '';
    final password = _prefs.getString('biometricPassword') ?? '';
    if (branch.isEmpty || username.isEmpty || password.isEmpty) return null;
    return {'branch': branch, 'username': username, 'password': password};
  }

  static Future<void> saveBiometricCredentials({
    required String branchCode,
    required String username,
    required String password,
  }) async {
    if (branchCode.trim().isEmpty || username.trim().isEmpty || password.isEmpty) return;
    await _prefs.setBool('biometricEnabled', true);
    await _prefs.setString('biometricBranch', branchCode.trim().toUpperCase());
    await _prefs.setString('biometricUsername', username.trim());
    await _prefs.setString('biometricPassword', password);
  }

  static Future<void> disableBiometric() async {
    await _prefs.setBool('biometricEnabled', false);
    await _prefs.remove('biometricBranch');
    await _prefs.remove('biometricUsername');
    await _prefs.remove('biometricPassword');
  }
  static bool get notifPromptShown => _prefs.getBool('notifPromptShown') ?? false;
  static Future<void> setNotifPromptShown() async =>
      _prefs.setBool('notifPromptShown', true);

  // OS notification permission status (set from MainActivity after check)
  static bool get notificationsEnabled =>
      _prefs.getBool('notificationsEnabled') ?? false;
  static Future<void> setNotificationsEnabled(bool v) async =>
      _prefs.setBool('notificationsEnabled', v);

  static Future<void> setTheme(String theme) async {
    await _prefs.setString('themeMode', theme);
  }

  static String? get theme => _prefs.getString('themeMode');

  static bool get isLoggedIn => token?.isNotEmpty ?? false;

  // 1.4: logout keeps savedBranchCode + rememberMe prefs,
  // clears only the active session
  static Future<void> clear() async {
    await _prefs.remove(_tokenKey);
    await _prefs.remove(_userKey);
    await _prefs.remove(_branchKey);
  }

  // Full wipe (not used in normal logout)
  static Future<void> clearAll() async {
    await _prefs.clear();
  }

  static Future<void> setLocale(String code) async {
    await _prefs.setString('locale', code);
  }

  static String get locale => _prefs.getString('locale') ?? 'en';

  // T8: one-time language selection â€” has the user picked a language yet?
  // T10: update the remembered username alone (e.g. after changing username)
  static Future<void> setRememberedUsername(String username) async {
    await _prefs.setString('rememberedUsername', username);
  }

  static bool get hasChosenLanguage => _prefs.getBool('languageChosen') ?? false;

  static Future<void> setLanguageChosen() async {
    await _prefs.setBool('languageChosen', true);
  }

  // 10.6: offline data cache (marks/payments/posts/attendance)
  static Future<void> setOfflineCache(String key, String json) async {
    await _prefs.setString('offline_$key', json);
  }

  static String? getOfflineCache(String key) => _prefs.getString('offline_$key');

  // 6.2: FCM device token
  static Future<void> setFcmToken(String token) async =>
      _prefs.setString('fcmToken', token);
  static String? get fcmToken => _prefs.getString('fcmToken');
}
