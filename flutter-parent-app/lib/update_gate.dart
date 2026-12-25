import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

class _UpdateInfo {
  final String currentVersion;
  final String latestVersion;
  final String playStoreUrl;
  final String apkUrl;
  final String storeUrl;
  _UpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.playStoreUrl,
    required this.apkUrl,
    this.storeUrl = '',
  });
}

/// Full-app mandatory update screen (same design as Finance).
/// Works on every device using the installed Android versionCode vs server.
class ForceUpdateGate extends StatefulWidget {
  const ForceUpdateGate({
    super.key,
    required this.child,
    required this.baseUrl,
    required this.packageName,
    required this.appTitle,
    this.logoAsset = '',
    this.iosPackageName = '',
  });

  final Widget child;
  final String baseUrl;
  final String packageName;
  final String appTitle;
  final String logoAsset;
  final String iosPackageName;

  @override
  State<ForceUpdateGate> createState() => _ForceUpdateGateState();
}

class _ForceUpdateGateState extends State<ForceUpdateGate> with WidgetsBindingObserver {
  static const MethodChannel _channel = MethodChannel('app.channel.shared.data');

  bool _checking = true;
  _UpdateInfo? _required;
  Timer? _timer;

  String get _minKey => 'forced_min_code_${widget.packageName}';
  String get _latestKey => 'forced_latest_name_${widget.packageName}';
  String get _playKey => 'forced_play_url_${widget.packageName}';
  String get _apkKey => 'forced_apk_url_${widget.packageName}';
  String get _storeKey => 'forced_store_url_${widget.packageName}';
  String get _activePackage =>
      Platform.isIOS && widget.iosPackageName.isNotEmpty ? widget.iosPackageName : widget.packageName;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check(initial: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<Map<String, dynamic>> _installed() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getVersionInfo');
      if (res != null) {
        return {
          'code': int.tryParse('${res['versionCode'] ?? 0}') ?? 0,
          'name': '${res['versionName'] ?? ''}',
        };
      }
    } catch (_) {}
    return {'code': 0, 'name': ''};
  }

  Future<void> _check({bool initial = false}) async {
    if (!mounted) return;
    if (initial) setState(() => _checking = true);
    _UpdateInfo? required;
    if (Platform.isAndroid || Platform.isIOS) {
      final inst = await _installed();
      final code = inst['code'] as int;
      final name = '${inst['name'] ?? ''}';
      final current = name.isEmpty ? '$code' : '$name+$code';
      if (code > 0) {
        try {
          final uri = Uri.parse(
            '${widget.baseUrl}/api/app-update/required?package=${Uri.encodeQueryComponent(_activePackage)}&versionCode=$code&platform=${Platform.isIOS ? 'ios' : 'android'}',
          );
          final res = await http.get(uri, headers: const {'Cache-Control': 'no-cache'}).timeout(const Duration(seconds: 8));
          if (res.statusCode == 200) {
            final data = jsonDecode(res.body) as Map<String, dynamic>;
            final latestCode = int.tryParse('${data['latestVersionCode'] ?? 0}') ?? 0;
            final minCode = int.tryParse('${data['minVersionCode'] ?? latestCode}') ?? latestCode;
            final latestName = '${data['latestVersion'] ?? ''}';
            final play = '${data['playStoreUrl'] ?? 'https://play.google.com/store/apps/details?id=$_activePackage'}';
            final apk = '${data['apkUrl'] ?? ''}';
            final store = '${data['storeUrl'] ?? data['appStoreUrl'] ?? data['iosStoreUrl'] ?? ''}';
            final need = data['updateRequired'] == true || (minCode > 0 && code < minCode);
            final prefs = await SharedPreferences.getInstance();
            if (need) {
              await prefs.setInt(_minKey, minCode > 0 ? minCode : latestCode);
              await prefs.setString(_latestKey, latestName);
              await prefs.setString(_playKey, play);
              await prefs.setString(_apkKey, apk);
              await prefs.setString(_storeKey, store);
              required = _UpdateInfo(currentVersion: current, latestVersion: latestName, playStoreUrl: play, apkUrl: apk, storeUrl: store);
            } else {
              await prefs.remove(_minKey);
              await prefs.remove(_latestKey);
              await prefs.remove(_playKey);
              await prefs.remove(_apkKey);
              await prefs.remove(_storeKey);
            }
          }
        } catch (_) {}
        if (required == null) {
          try {
            final prefs = await SharedPreferences.getInstance();
            final cachedMin = prefs.getInt(_minKey) ?? 0;
            if (cachedMin > 0 && code < cachedMin) {
              required = _UpdateInfo(
                currentVersion: current,
                latestVersion: prefs.getString(_latestKey) ?? '',
                playStoreUrl: prefs.getString(_playKey) ?? 'https://play.google.com/store/apps/details?id=$_activePackage',
                apkUrl: prefs.getString(_apkKey) ?? '',
                storeUrl: prefs.getString(_storeKey) ?? '',
              );
            }
          } catch (_) {}
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _required = required;
    });
    _timer?.cancel();
    _timer = null;
    if (required != null) {
      _timer = Timer.periodic(const Duration(seconds: 8), (_) => _check());
    }
  }

  Future<void> _openUpdate() async {
    final info = _required;
    if (Platform.isIOS) {
      final iosStore = (info?.storeUrl ?? '').trim();
      final iosUri = Uri.parse(iosStore.isNotEmpty ? iosStore : 'https://apps.apple.com/');
      try {
        if (await launchUrl(iosUri, mode: LaunchMode.externalApplication)) return;
      } catch (_) {}
      return;
    }
    // Google Play only on Android (never open an APK/browser download).
    final store = (info?.playStoreUrl ?? '').trim().isNotEmpty
        ? info!.playStoreUrl.trim()
        : 'https://play.google.com/store/apps/details?id=$_activePackage';
    final idMatch = RegExp(r'id=([A-Za-z0-9_.]+)').firstMatch(store);
    final id = idMatch?.group(1) ?? widget.packageName;
    for (final uri in [Uri.parse('market://details?id=$id'), Uri.parse(store)]) {
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final show = _checking || _required != null;
    if (!show) return widget.child;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final text = dark ? Colors.white : const Color(0xFF1A1C2E);
    final muted = dark ? Colors.white70 : const Color(0xFF64748B);
    final card = dark ? const Color(0xFF1E1E1E) : Colors.white;
    final line = dark ? const Color(0xFF2C2C2C) : const Color(0xFFE6E8F0);
    final scaffold = dark ? const Color(0xFF101418) : const Color(0xFFF1F4F8);
    final info = _required;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Material(
          color: scaffold,
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: info == null
                    ? Column(mainAxisSize: MainAxisSize.min, children: [
                        const SizedBox(width: 38, height: 38, child: CircularProgressIndicator(strokeWidth: 3)),
                        const SizedBox(height: 16),
                        Text(widget.appTitle, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: text)),
                        const SizedBox(height: 6),
                        Text('Checking for updates...', style: TextStyle(fontSize: 12.5, color: muted)),
                      ])
                    : ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 430),
                        child: Container(
                          padding: const EdgeInsets.all(22),
                          decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(22), border: Border.all(color: line)),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Container(
                              width: 78,
                              height: 78,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(color: primary.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(22)),
                              child: widget.logoAsset.isNotEmpty
                                  ? Image.asset(widget.logoAsset, fit: BoxFit.contain)
                                  : Icon(Icons.system_update_rounded, color: primary, size: 40),
                            ),
                            const SizedBox(height: 16),
                            Text('Update Required', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: text)),
                            const SizedBox(height: 8),
                            Text(
                              'A new version of ${widget.appTitle} is available. Please update the app to continue using it.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 13, color: muted, height: 1.45),
                            ),
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                              decoration: BoxDecoration(color: scaffold, borderRadius: BorderRadius.circular(12), border: Border.all(color: line)),
                              child: Column(children: [
                                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                  Text('Installed version', style: TextStyle(fontSize: 12, color: muted)),
                                  Text(info.currentVersion, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: text)),
                                ]),
                                if (info.latestVersion.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                    Text('Latest version', style: TextStyle(fontSize: 12, color: muted)),
                                    Text(info.latestVersion, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: primary)),
                                  ]),
                                ],
                              ]),
                            ),
                            const SizedBox(height: 16),
                            SizedBox(
                              width: double.infinity,
                              height: 50,
                              child: FilledButton.icon(
                                onPressed: _checking ? null : _openUpdate,
                                style: FilledButton.styleFrom(backgroundColor: primary, foregroundColor: Colors.white),
                                icon: _checking
                                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                                    : const Icon(Icons.system_update_rounded),
                                label: Text(_checking ? 'Checking...' : 'Update App', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              height: 44,
                              child: OutlinedButton.icon(
                                onPressed: _checking ? null : _check,
                                icon: const Icon(Icons.refresh_rounded, size: 18),
                                label: const Text('I already updated - check again', style: TextStyle(fontWeight: FontWeight.w700)),
                              ),
                            ),
                          ]),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
