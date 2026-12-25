import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api.dart';
import 'brand.dart';
import 'l10n.dart';
import 'login_page.dart';
import 'shell.dart';
import 'theme.dart';
import 'update_gate.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Api.load();
  await AppLanguageStore.load();
  await Api.initOffline();
  runApp(const FinancePortalApp());
}

class FinancePortalApp extends StatefulWidget {
  const FinancePortalApp({super.key});

  @override
  State<FinancePortalApp> createState() => _FinancePortalAppState();
}

class _FinancePortalAppState extends State<FinancePortalApp> with WidgetsBindingObserver {
  // Auto logout after 30 minutes of inactivity.
  static const Duration _idleTimeout = Duration(minutes: 30);
  static const Duration _timerResetThrottle = Duration(seconds: 10);

  bool _dark = false;
  AppLanguage _language = AppLanguageStore.current;
  bool _loggedIn = (Api.token ?? '').isNotEmpty;
  String? _loginNotice;
  Timer? _idleTimer;
  DateTime _lastActivity = DateTime.now();
  DateTime _lastTimerReset = DateTime.now();
  bool _endingSession = false;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  // App update gate
  bool _updateChecking = true;
  bool _updateRequired = false;
  String _currentVersion = '';
  String _latestVersion = '';
  String _playStoreUrl = '';
  String _apkUrl = '';
  String _storeUrl = '';
  String _packageId = '';
  int _minVersionCode = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppLanguageStore.notifier.addListener(_onLanguageChanged);
    Api.onUnauthorized = () {
      if (_loggedIn) {
        _setLoggedOut('Your session expired. Please login again.');
      }
    };
    Api.onOfflineSynced = () {
      if (mounted) setState(() {});
    };
    _loadPrefs();
    _checkAppUpdate(showLoading: true);
    if (_loggedIn) {
      _startIdleTimer();
      _verifySession();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppLanguageStore.notifier.removeListener(_onLanguageChanged);
    _idleTimer?.cancel();
    Api.onUnauthorized = null;
    Api.onOfflineSynced = null;
    super.dispose();
  }

  void _onLanguageChanged() {
    if (!mounted) return;
    setState(() => _language = AppLanguageStore.notifier.value);
  }

  Future<Map<String, dynamic>> _installedBuild() async {
    try {
      const ch = MethodChannel('app.channel.shared.data');
      final res = await ch.invokeMapMethod<String, dynamic>('getVersionInfo');
      final code = int.tryParse('${res?['versionCode'] ?? 0}') ?? 0;
      final name = '${res?['versionName'] ?? ''}';
      if (code > 0) return {'code': code, 'name': name};
    } catch (_) {}
    return {'code': appVersionCode, 'name': appVersion};
  }

  Future<void> _checkAppUpdate({bool showLoading = false}) async {
    // Only show the full-screen "Checking for updates..." loader on startup or
    // when the user taps Retry. Background checks on app resume must stay
    // silent so the current Finance page is not rebuilt/reset to the first page.
    if (showLoading && mounted) setState(() => _updateChecking = true);
    bool required = false;
    String currentLabel = '$appVersion+$appVersionCode';
    try {
      _packageId = appPackageId;
      final installed = await _installedBuild();
      final currentBuild = installed['code'] as int;
      final name = '${installed['name'] ?? ''}';
      currentLabel = name.isEmpty ? '$currentBuild' : '$name+$currentBuild';
      _currentVersion = currentLabel;
      final p = await SharedPreferences.getInstance();
      bool serverOk = false;
      final res = await Api.getJson(Platform.isIOS ? '/finance-app/app-version?platform=ios' : '/finance-app/app-version');
      final d = res.map?['data'] is Map ? Map<String, dynamic>.from(res.map!['data'] as Map) : null;
      if (res.status == 200 && d != null) {
        serverOk = true;
        _latestVersion = (d['version'] ?? '').toString();
        _playStoreUrl = (d['playStoreUrl'] ?? '').toString();
        _apkUrl = (d['apkUrl'] ?? '').toString();
        _storeUrl = (d['storeUrl'] ?? d['appStoreUrl'] ?? d['iosStoreUrl'] ?? '').toString();
        _packageId = (d['packageId'] ?? _packageId).toString();
        _minVersionCode = int.tryParse('${d['minVersionCode'] ?? d['versionCode'] ?? 0}') ?? 0;
        await p.setInt('finance_required_min_code', _minVersionCode);
        await p.setString('finance_required_latest', _latestVersion);
        await p.setString('finance_required_play', _playStoreUrl);
        await p.setString('finance_required_apk', _apkUrl);
        await p.setString('finance_required_store', _storeUrl);
        await p.setString('finance_required_pkg', _packageId);
        if (_minVersionCode > 0 && currentBuild > 0 && currentBuild < _minVersionCode) {
          required = true;
        }
      }
      if (!serverOk) {
        // Offline fallback: keep blocking if a previous check required newer.
        final cachedMin = p.getInt('finance_required_min_code') ?? 0;
        if (cachedMin > 0 && currentBuild < cachedMin) {
          _minVersionCode = cachedMin;
          _latestVersion = p.getString('finance_required_latest') ?? '';
          _playStoreUrl = p.getString('finance_required_play') ?? '';
          _apkUrl = p.getString('finance_required_apk') ?? '';
          _storeUrl = p.getString('finance_required_store') ?? '';
          _packageId = p.getString('finance_required_pkg') ?? _packageId;
          required = true;
        }
      }
    } catch (_) {
      required = false;
    }
    if (!mounted) return;
    setState(() {
      _currentVersion = currentLabel;
      _updateRequired = required;
      _updateChecking = false;
    });
  }

  void _startIdleTimer() {
    _idleTimer?.cancel();
    _lastTimerReset = DateTime.now();
    _idleTimer = Timer(_idleTimeout, _autoLogout);
  }

  void _onUserActivity() {
    if (!_loggedIn) return;
    final now = DateTime.now();
    _lastActivity = now;
    if (now.difference(_lastTimerReset) >= _timerResetThrottle) {
      _startIdleTimer();
    }
  }

  Future<void> _setLoggedOut(String? notice) async {
    if (_endingSession) return;
    _endingSession = true;
    _idleTimer?.cancel();
    _idleTimer = null;
    await Api.logout();
    if (!mounted) {
      _endingSession = false;
      return;
    }
    // Close Settings/Accounts or any pushed page so the Login page is shown
    // immediately after timeout or logout.
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    setState(() {
      _loggedIn = false;
      _loginNotice = notice;
    });
    _endingSession = false;
  }

  Future<void> _autoLogout() async {
    if (!_loggedIn) return;
    await _setLoggedOut('Session timed out after 30 minutes of inactivity. Please login again.');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      _checkAppUpdate(); // silent background check (keeps current page)
      Api.flushOffline();
      if (!_loggedIn) return;
      if (DateTime.now().difference(_lastActivity) >= _idleTimeout) {
        _autoLogout();
      } else {
        _startIdleTimer();
      }
    }
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _dark = p.getBool('finance_app_dark') ?? false);
  }

  Future<void> _toggleDark() async {
    setState(() => _dark = !_dark);
    final p = await SharedPreferences.getInstance();
    await p.setBool('finance_app_dark', _dark);
  }

  Future<void> _verifySession() async {
    final ok = await Api.refreshMe();
    if (!mounted) return;
    if (!ok) {
      await _setLoggedOut('Your session expired. Please login again.');
    } else {
      setState(() {});
    }
  }

  Widget _offlineBanner(BuildContext context) {
    return ValueListenableBuilder<OfflineSyncState>(
      valueListenable: Api.offlineState,
      builder: (context, st, _) {
        if (st.message == null || st.message!.isEmpty) return const SizedBox.shrink();
        final bg = st.success ? const Color(0xFF107C41) : (st.syncing ? const Color(0xFF2563EB) : const Color(0xFFB45309));
        return SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
            child: Material(
              color: bg,
              elevation: 4,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(
                  children: [
                    Icon(
                      st.success ? Icons.cloud_done_rounded : (st.syncing ? Icons.cloud_sync_rounded : Icons.cloud_off_rounded),
                      color: Colors.white,
                      size: 19,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: T(
                        st.message!,
                        style: const TextStyle(color: Colors.white, fontSize: 11.8, fontWeight: FontWeight.w700, height: 1.3),
                      ),
                    ),
                    if (st.pending > 0) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(10)),
                        child: T('${st.pending} pending', style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget home;
    if (_updateChecking) {
      home = Scaffold(
        backgroundColor: AppColors.scaffold(_dark),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: AppColors.primary),
              const SizedBox(height: 14),
              T('Checking for updates...', style: TextStyle(color: AppColors.muted(_dark), fontSize: 12.5)),
            ],
          ),
        ),
      );
    } else if (_updateRequired) {
      home = UpdateRequiredPage(
        dark: _dark,
        currentVersion: _currentVersion,
        latestVersion: _latestVersion,
        playStoreUrl: _playStoreUrl,
        apkUrl: _apkUrl,
        storeUrl: _storeUrl,
        packageId: _packageId,
        checking: _updateChecking,
        onRetry: () => _checkAppUpdate(showLoading: true),
      );
    } else if (_loggedIn) {
      home = FinanceShell(
        dark: _dark,
        onToggleDark: _toggleDark,
        onLogout: () async {
          await _setLoggedOut(null);
        },
      );
    } else {
      home = FinanceLoginPage(
        dark: _dark,
        onToggleDark: _toggleDark,
        notice: _loginNotice,
        onLoggedIn: () {
          setState(() {
            _loggedIn = true;
            _loginNotice = null;
          });
          _lastActivity = DateTime.now();
          _startIdleTimer();
          Api.flushOffline();
        },
      );
    }
    return MaterialApp(
      title: appTitle,
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      locale: _language.materialLocale,
      supportedLocales: const [Locale('en', 'US'), Locale('ar'), Locale('am')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildTheme(false),
      darkTheme: buildTheme(true),
      themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
      builder: (context, child) {
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _onUserActivity(),
          onPointerMove: (_) => _onUserActivity(),
          onPointerSignal: (_) => _onUserActivity(),
          child: Stack(
            children: [
              child ?? const SizedBox.shrink(),
              Positioned(top: 0, left: 0, right: 0, child: _offlineBanner(context)),
            ],
          ),
        );
      },
      home: home,
    );
  }
}
