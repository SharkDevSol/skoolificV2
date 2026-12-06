import 'dart:io';
import 'package:in_app_update/in_app_update.dart';

/// Native Google Play in-app update.
///
/// When a newer APK/AAB is published on Play, Android shows the full-screen
/// Play update prompt. This only works for apps installed from Play; for a
/// sideloaded APK it simply returns "not available" and does nothing.
class PlayStoreUpdate {
  static bool _checked = false;

  static Future<void> check() async {
    if (_checked || !Platform.isAndroid) return;
    _checked = true;
    try {
      final info = await InAppUpdate.checkForUpdate();
      if (info.updateAvailability == UpdateAvailability.updateAvailable) {
        await InAppUpdate.performImmediateUpdate();
      }
    } catch (_) {
      // Not installed from Play, no Play services, or offline.
    }
  }
}
