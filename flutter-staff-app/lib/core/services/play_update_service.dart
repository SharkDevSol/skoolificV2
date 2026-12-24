import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/api_constants.dart';
import 'update_service.dart';

class ForceUpdateInfo {
  final bool required;
  final String currentVersion;
  final String latestVersion;
  final int latestVersionCode;
  final String playStoreUrl;
  final String apkUrl;
  final String storeUrl;

  const ForceUpdateInfo({
    required this.required,
    this.currentVersion = '',
    this.latestVersion = '',
    this.latestVersionCode = 0,
    this.playStoreUrl = '',
    this.apkUrl = '',
    this.storeUrl = '',
  });
}

/// Deterministic server-side mandatory update gate for every device
/// (Play-installed or sideloaded APK). The installed version is read from the
/// Android package manager, checked against `/api/app-update/required`, and the
/// requirement is cached so weak internet / switching apps never bypasses it.
class PlayStoreUpdate {
  static const MethodChannel _channel = MethodChannel('app.channel.shared.data');
  static const String _requiredCodeKey = 'forced_required_version_code';
  static const String _requiredNameKey = 'forced_required_version_name';
  static const String _requiredPlayKey = 'forced_required_play_url';
  static const String _requiredApkKey = 'forced_required_apk_url';
  static const String _storeKey = 'forced_required_store_url';
  static const String _installedKey = 'forced_installed_version';

  static String get packageName => UpdateService.packageName;
  static String get iosPackageName => UpdateService.iosPackageName;
  static String get _activePackage => Platform.isIOS ? iosPackageName : packageName;
  static String get _fallbackPlayUrl =>
      'https://play.google.com/store/apps/details?id=$packageName';

  static Future<Map<String, dynamic>> _installedVersionInfo() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getVersionInfo');
      if (res != null) {
        return {
          'versionCode': int.tryParse('${res['versionCode'] ?? 0}') ?? 0,
          'versionName': '${res['versionName'] ?? ''}',
        };
      }
    } catch (_) {}
    return {'versionCode': 0, 'versionName': ''};
  }

  static Future<ForceUpdateInfo> checkRequired() async {
    if (!Platform.isAndroid && !Platform.isIOS) return const ForceUpdateInfo(required: false);

    final installed = await _installedVersionInfo();
    final versionCode = installed['versionCode'] as int;
    if (versionCode <= 0) {
      return const ForceUpdateInfo(required: false);
    }
    final versionName = '${installed['versionName'] ?? ''}';
    final currentLabel = versionName.isEmpty ? '$versionCode' : '$versionName+$versionCode';

    try {
      final uri = Uri.parse(
        '${ApiConstants.baseUrl}${ApiConstants.appUpdateCheck}'
        '?package=${Uri.encodeQueryComponent(_activePackage)}&versionCode=$versionCode&platform=${Platform.isIOS ? 'ios' : 'android'}',
      );
      final res = await http
          .get(uri, headers: const {'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final latestCode = int.tryParse('${data['latestVersionCode'] ?? 0}') ?? 0;
        final minCode = int.tryParse('${data['minVersionCode'] ?? latestCode}') ?? latestCode;
        final latestName = '${data['latestVersion'] ?? ''}';
        final playUrl = '${data['playStoreUrl'] ?? _fallbackPlayUrl}';
        final apkUrl = '${data['apkUrl'] ?? ''}';
        final storeUrl = '${data['storeUrl'] ?? data['appStoreUrl'] ?? data['iosStoreUrl'] ?? ''}';
        final required = data['updateRequired'] == true || (minCode > 0 && versionCode < minCode);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_installedKey, currentLabel);
        if (required) {
          final requiredCode = minCode > 0 ? minCode : latestCode;
          await prefs.setInt(_requiredCodeKey, requiredCode);
          await prefs.setString(_requiredNameKey, latestName);
          await prefs.setString(_requiredPlayKey, playUrl);
          await prefs.setString(_requiredApkKey, apkUrl);
          await prefs.setString(_storeKey, storeUrl);
          return ForceUpdateInfo(
            required: true,
            currentVersion: currentLabel,
            latestVersion: latestName.isNotEmpty ? latestName : '${data['latestVersion'] ?? ''}',
            latestVersionCode: requiredCode,
            playStoreUrl: playUrl,
            apkUrl: apkUrl,
            storeUrl: storeUrl,
          );
        }
        await prefs.remove(_requiredCodeKey);
        await prefs.remove(_requiredNameKey);
        await prefs.remove(_requiredPlayKey);
        await prefs.remove(_requiredApkKey);
        await prefs.remove(_storeKey);
        return const ForceUpdateInfo(required: false);
      }
    } catch (_) {
      // Offline / weak internet: use cached requirement below.
    }

    // Offline fallback: keep blocking when a previous check required an update.
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedCode = prefs.getInt(_requiredCodeKey) ?? 0;
      if (cachedCode > 0 && versionCode < cachedCode) {
        return ForceUpdateInfo(
          required: true,
          currentVersion: currentLabel,
          latestVersion: prefs.getString(_requiredNameKey) ?? '',
          latestVersionCode: cachedCode,
          playStoreUrl: prefs.getString(_requiredPlayKey) ?? _fallbackPlayUrl,
          apkUrl: prefs.getString(_requiredApkKey) ?? '',
          storeUrl: prefs.getString(_storeKey) ?? '',
        );
      }
    } catch (_) {}
    return const ForceUpdateInfo(required: false);
  }

  /// Opens Google Play (or the App Store on iOS). Never opens an APK/browser link.
  static Future<void> openStore(ForceUpdateInfo? info) async {
    if (Platform.isIOS) {
      final storeUrl = (info?.storeUrl ?? '').trim();
      try {
        if (await launchUrl(Uri.parse(storeUrl.isNotEmpty ? storeUrl : 'https://apps.apple.com/'), mode: LaunchMode.externalApplication)) return;
      } catch (_) {}
      return;
    }
    final storeUrl = (info?.playStoreUrl ?? '').trim().isNotEmpty ? info!.playStoreUrl.trim() : _fallbackPlayUrl;
    final idMatch = RegExp(r'id=([A-Za-z0-9_.]+)').firstMatch(storeUrl);
    final id = idMatch?.group(1) ?? packageName;
    final candidates = <Uri>[
      Uri.parse('market://details?id=$id'),
      Uri.parse(storeUrl),
    ];
    for (final uri in candidates) {
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
      } catch (_) {}
    }
  }

  static Future<void> check() async {}
  static Future<void> openPlayStore([String? url]) async {
    await openStore(ForceUpdateInfo(
      required: true,
      playStoreUrl: (url != null && url.trim().isNotEmpty) ? url.trim() : _fallbackPlayUrl,
    ));
  }
}
