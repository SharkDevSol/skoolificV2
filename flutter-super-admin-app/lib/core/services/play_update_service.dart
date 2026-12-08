import 'dart:io';
import 'package:in_app_update/in_app_update.dart';

/// Mandatory Google Play update gate.
///
/// When a newer version is live on Play, the app opens the native Play
/// immediate-update screen. The app cannot continue normally until the update
/// is installed. If the update screen is dismissed, it is reopened.
///
/// This only works for apps installed from Google Play. A sideloaded APK
/// receives no update information and continues normally.
class PlayStoreUpdate {
  static bool _checking = false;

  static Future<void> check() async {
    if (_checking || !Platform.isAndroid) return;
    _checking = true;
    try {
      // A few retries close the gap between "update screen dismissed" and the
      // next app launch. A permanent Play failure stops the loop so a broken
      // Play service can never brick the app.
      while (true) {
        final info = await InAppUpdate.checkForUpdate();
        if (info.updateAvailability != UpdateAvailability.updateAvailable) {
          return;
        }
        final result = await InAppUpdate.performImmediateUpdate();
        if (result == AppUpdateResult.success) return;
        if (result == AppUpdateResult.inAppUpdateFailed) return;
        await Future.delayed(const Duration(milliseconds: 900));
      }
    } catch (_) {
      // Not installed from Play, no Play services, or offline.
    } finally {
      _checking = false;
    }
  }
}
