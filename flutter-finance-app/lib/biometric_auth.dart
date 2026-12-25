import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'l10n.dart';

class SavedCredentials {
  final String username;
  final String password;
  final String? branchCode;
  const SavedCredentials(this.username, this.password, [this.branchCode]);
}

class BiometricStatus {
  final bool supported;
  final bool hasSavedCredentials;
  final bool hasFace;
  final bool hasFingerprint;
  const BiometricStatus({
    required this.supported,
    required this.hasSavedCredentials,
    required this.hasFace,
    required this.hasFingerprint,
  });

  bool get available => supported && hasSavedCredentials;

  String get label {
    if (hasFace && !hasFingerprint) return 'Login with Face Scan';
    if (hasFingerprint && !hasFace) return 'Login with Fingerprint';
    return 'Login with Fingerprint / Face';
  }

  String get shortLabel {
    if (hasFace && !hasFingerprint) return 'Face Scan';
    if (hasFingerprint && !hasFace) return 'Fingerprint';
    return 'Fingerprint / Face';
  }
}

class BiometricAuth {
  static final LocalAuthentication _auth = LocalAuthentication();
  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const _kUser = 'finance_bio_username';
  static const _kPass = 'finance_bio_password';
  static const _kBranch = 'finance_bio_branch';

  /// Last authentication error code/message, for showing a clear reason to the
  /// user instead of a generic "cancelled or failed" message.
  static String? lastError;

  static Future<BiometricStatus> getStatus() async {
    bool supported = false;
    bool hasFace = false;
    bool hasFingerprint = false;
    try {
      final deviceSupported = await _auth.isDeviceSupported();
      final canCheck = await _auth.canCheckBiometrics;
      List<BiometricType> available = const [];
      try {
        available = await _auth.getAvailableBiometrics();
      } catch (_) {}
      hasFace = available.contains(BiometricType.face);
      hasFingerprint = available.contains(BiometricType.fingerprint);
      // Some Android devices report canCheckBiometrics=true but return an
      // empty getAvailableBiometrics() list (e.g. face unlock on some OEMs),
      // so treat device support + enrolled check as supported too.
      supported = (deviceSupported && canCheck) || available.isNotEmpty;
    } catch (_) {
      supported = false;
    }
    bool hasSaved = false;
    try {
      hasSaved = await hasSavedCredentials();
    } catch (_) {
      hasSaved = false;
    }
    return BiometricStatus(
      supported: supported,
      hasSavedCredentials: hasSaved,
      hasFace: hasFace,
      hasFingerprint: hasFingerprint,
    );
  }

  static Future<bool> hasSavedCredentials() async {
    final u = await _storage.read(key: _kUser);
    final p = await _storage.read(key: _kPass);
    return u != null && u.trim().isNotEmpty && p != null && p.isNotEmpty;
  }

  static Future<bool> saveCredentials(String username, String password, {String? branchCode}) async {
    try {
      await _storage.write(key: _kUser, value: username.trim());
      await _storage.write(key: _kPass, value: password);
      await _storage.write(key: _kBranch, value: (branchCode ?? '').trim().toUpperCase());
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Keeps the saved biometric password in sync after a password change.
  static Future<void> updateSavedPassword(String password) async {
    try {
      final u = await _storage.read(key: _kUser);
      if (u != null && u.trim().isNotEmpty) {
        await _storage.write(key: _kPass, value: password);
      }
    } catch (_) {}
  }

  /// Keeps the saved biometric username/password in sync after a username change.
  static Future<void> updateSavedCredentials(String username, String password) async {
    try {
      final u = await _storage.read(key: _kUser);
      if (u != null && u.trim().isNotEmpty) {
        await _storage.write(key: _kUser, value: username.trim());
        await _storage.write(key: _kPass, value: password);
      }
    } catch (_) {}
  }

  static Future<SavedCredentials?> readCredentials() async {
    try {
      final u = await _storage.read(key: _kUser);
      final p = await _storage.read(key: _kPass);
      final b = await _storage.read(key: _kBranch);
      if (u == null || u.trim().isEmpty || p == null || p.isEmpty) return null;
      return SavedCredentials(u, p, (b != null && b.trim().isNotEmpty) ? b.trim().toUpperCase() : null);
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearCredentials() async {
    try {
      await _storage.delete(key: _kUser);
      await _storage.delete(key: _kPass);
      await _storage.delete(key: _kBranch);
    } catch (_) {}
  }

  static String _biometricErrorText(LocalAuthExceptionCode code) {
    switch (code) {
      case LocalAuthExceptionCode.userCanceled:
      case LocalAuthExceptionCode.systemCanceled:
        return tr('Fingerprint / Face verification was cancelled.');
      case LocalAuthExceptionCode.timeout:
        return tr('Fingerprint / Face verification timed out. Please try again.');
      case LocalAuthExceptionCode.noBiometricHardware:
        return tr('This device has no fingerprint or face sensor.');
      case LocalAuthExceptionCode.noBiometricsEnrolled:
        return tr('No fingerprint or face is enrolled on this device. Add one in phone Settings first.');
      case LocalAuthExceptionCode.noCredentialsSet:
        return tr('Set a screen lock, fingerprint, or face unlock on this device first.');
      case LocalAuthExceptionCode.biometricHardwareTemporarilyUnavailable:
        return tr('The fingerprint / face sensor is busy. Please try again.');
      case LocalAuthExceptionCode.temporaryLockout:
        return tr('Too many attempts. Wait a little and try again.');
      case LocalAuthExceptionCode.biometricLockout:
        return tr('Biometric login is locked. Unlock your phone with PIN/pattern once, then try again.');
      case LocalAuthExceptionCode.authInProgress:
        return tr('Biometric verification is already in progress.');
      case LocalAuthExceptionCode.uiUnavailable:
        return tr('Could not open fingerprint / face prompt. Please try again.');
      default:
        return tr('Fingerprint / Face verification failed. Please try again.');
    }
  }

  /// Returns true when the user successfully verifies with fingerprint / face.
  static Future<bool> authenticate({String? reason}) async {
    lastError = null;
    try {
      final ok = await _auth.authenticate(
        localizedReason: reason ?? tr('Login to the Finance app'),
        biometricOnly: true,
        // Keep false: local_auth_android 2.4.0 can post a second BiometricPrompt
        // on lifecycle attach when sticky auth is enabled, which immediately
        // cancels the prompt and makes fingerprint / face look broken.
        persistAcrossBackgrounding: false,
      );
      if (!ok) lastError = tr('Fingerprint / Face verification failed. Please try again.');
      return ok;
    } on LocalAuthException catch (e) {
      lastError = _biometricErrorText(e.code);
      return false;
    } catch (_) {
      lastError = tr('Fingerprint / Face verification failed. Please try again.');
      return false;
    }
  }
}
