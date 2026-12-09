import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'core/config/app_variant.dart';
import 'core/services/storage_service.dart';
import 'core/services/offline_service.dart';
import 'core/theme/app_theme.dart';
import 'core/l10n/app_localizations.dart';
import 'app/app_provider.dart';
import 'screens/admin/admin_shell.dart';
import 'screens/login/login_screen.dart';
import 'screens/splash/splash_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await StorageService.init();
  OfflineService.init();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('uncaught error: $error');
    return true;
  };

  runApp(const MyApp());
}

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

class _AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      AppLocalizations.supportedLocales.any((l) => l.languageCode == locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) async => AppLocalizations();

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

/// Logs the admin out after the timeout chosen in Admin Settings (default
/// 30 minutes) without any touch, click, scroll or key press. Any interaction
/// restarts the timer, so active users are never logged out.
class InactivityGuard extends StatefulWidget {
  final Widget child;
  const InactivityGuard({super.key, required this.child});

  @override
  State<InactivityGuard> createState() => _InactivityGuardState();
}

class _InactivityGuardState extends State<InactivityGuard> with WidgetsBindingObserver {
  Timer? _timer;
  DateTime _lastActivity = DateTime.now();
  DateTime _lastPersisted = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _pausedAt;
  bool _loggingOut = false;

  /// Minutes from Admin Settings. 0 means "never auto logout".
  Duration? get _timeout {
    final minutes = StorageService.sessionTimeoutMinutes;
    return minutes <= 0 ? null : Duration(minutes: minutes);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastActivity = StorageService.lastActivityAt ?? DateTime.now();
    _persistActivity();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _check());
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    _touch();
    return false;
  }

  void _touch() {
    _lastActivity = DateTime.now();
    _persistActivity();
  }

  /// Writes the activity timestamp at most every 20 seconds, so scrolling does
  /// not hammer SharedPreferences on every frame.
  void _persistActivity() {
    final now = DateTime.now();
    if (now.difference(_lastPersisted).inSeconds < 20) return;
    _lastPersisted = now;
    StorageService.touch(now);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _pausedAt ??= DateTime.now();
      _persistActivity();
    } else if (state == AppLifecycleState.resumed) {
      final paused = _pausedAt;
      _pausedAt = null;
      final timeout = _timeout;
      final idleFrom = paused ?? _lastActivity;
      if (_tokenExpired() ||
          (timeout != null && DateTime.now().difference(idleFrom) >= timeout)) {
        _logout();
      } else {
        _touch();
      }
    }
  }

  /// The backend JWT can expire before the inactivity timer. When that
  /// happens the app kept showing empty screens instead of the login page.
  bool _tokenExpired() {
    final token = StorageService.token;
    if (token == null || token.isEmpty) return false;
    try {
      final parts = token.split('.');
      if (parts.length < 2) return false;
      var payload = parts[1].replaceAll('-', '+').replaceAll('_', '/');
      while (payload.length % 4 != 0) {
        payload += '=';
      }
      final decoded = jsonDecode(utf8.decode(base64Url.decode(payload)));
      if (decoded is Map && decoded['exp'] is num) {
        final expMs = (decoded['exp'] as num).toInt() * 1000;
        return DateTime.now().millisecondsSinceEpoch >= expMs;
      }
    } catch (_) {}
    return false;
  }

  void _check() {
    if (_loggingOut) return;
    if (_tokenExpired()) {
      _logout();
      return;
    }
    final timeout = _timeout;
    if (timeout != null && DateTime.now().difference(_lastActivity) >= timeout) {
      _logout();
    }
  }

  Future<void> _logout() async {
    if (_loggingOut) return;
    _loggingOut = true;
    try {
      if (!mounted) return;
      final app = Provider.of<AppProvider>(context, listen: false);
      if (app.user == null) return;
      await app.logout();
      if (!mounted) return;
      final nav = rootNavigatorKey.currentState;
      if (nav != null) {
        nav.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
          (route) => false,
        );
      }
    } finally {
      _lastActivity = DateTime.now();
      _loggingOut = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _touch(),
      onPointerMove: (_) => _touch(),
      onPointerSignal: (_) => _touch(),
      child: widget.child,
    );
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => AppProvider(),
      child: Consumer<AppProvider>(
        builder: (context, appProvider, child) {
          final loc = appProvider.locale;
          final materialLocale = (loc.languageCode == 'so' || loc.languageCode == 'om') ? const Locale('en') : loc;
          AppLocalizations.currentLocale = loc;

          return MaterialApp(
            title: AppVariant.appName,
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: appProvider.themeMode,
            locale: loc,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: [
              const _AppLocalizationsDelegate(),
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            localeResolutionCallback: (deviceLocale, supported) => loc,
            builder: (context, child) {
              return Localizations(
                locale: materialLocale,
                delegates: const [
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                child: InactivityGuard(child: child ?? const SizedBox()),
              );
            },
            navigatorKey: rootNavigatorKey,
            home: Consumer<AppProvider>(
              builder: (context, app, child) {
                if (app.loading) {
                  return const SplashScreen();
                }
                // Rebuild the whole screen tree when the language changes so
                // every page (including the one currently open) is refreshed
                // with the new translations instead of staying in the old
                // language until the app is restarted.
                return KeyedSubtree(
                  key: ValueKey('app-lang-${loc.languageCode}'),
                  child: app.user != null
                      ? const AdminShell()
                      : const LoginScreen(),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
