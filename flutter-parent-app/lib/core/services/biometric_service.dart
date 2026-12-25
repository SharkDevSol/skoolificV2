import 'package:local_auth/local_auth.dart';

/// Fingerprint / face unlock helper for the login screen.
class BiometricService {
  static final LocalAuthentication _auth = LocalAuthentication();

  /// True when the device has biometric hardware and at least one biometric is
  /// enrolled. Returns false safely on unsupported devices/emulators.
  static Future<bool> isAvailable() async {
    try {
      final supported = await _auth.isDeviceSupported();
      if (!supported) return false;
      final canCheck = await _auth.canCheckBiometrics;
      if (!canCheck) return false;
      final types = await _auth.getAvailableBiometrics();
      return types.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Shows the native fingerprint / face prompt. Returns true only after a
  /// successful biometric verification.
  static Future<bool> authenticate({
    String reason = 'Confirm your identity to sign in',
  }) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
          useErrorDialogs: true,
        ),
      );
    } catch (_) {
      return false;
    }
  }
}
