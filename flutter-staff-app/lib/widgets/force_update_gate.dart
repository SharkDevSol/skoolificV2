import 'dart:async';

import 'package:flutter/material.dart';

import '../core/config/app_brand.dart';
import '../core/config/app_flavor.dart';
import '../core/services/play_update_service.dart';
import '../core/theme/app_theme.dart';

/// Full-app mandatory update gate with the same design as the Finance app.
/// Works on every device because the check is done server-side (installed
/// versionCode from the package manager vs server minimum version).
class ForceUpdateGate extends StatefulWidget {
  final Widget child;
  const ForceUpdateGate({super.key, required this.child});

  @override
  State<ForceUpdateGate> createState() => _ForceUpdateGateState();
}

class _ForceUpdateGateState extends State<ForceUpdateGate> with WidgetsBindingObserver {
  bool _checking = true;
  ForceUpdateInfo? _required;
  Timer? _retryTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _runCheck(initial: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _retryTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _runCheck();
  }

  Future<void> _runCheck({bool initial = false}) async {
    if (!mounted) return;
    if (initial) setState(() => _checking = true);
    final info = await PlayStoreUpdate.checkRequired();
    if (!mounted) return;
    final required = info.required ? info : null;
    setState(() {
      _checking = false;
      _required = required;
    });
    _retryTimer?.cancel();
    _retryTimer = null;
    if (required != null) {
      _retryTimer = Timer.periodic(const Duration(seconds: 8), (_) => _runCheck());
    }
  }

  Future<void> _openStore() async {
    await PlayStoreUpdate.openStore(_required);
    if (mounted) _runCheck();
  }

  @override
  Widget build(BuildContext context) {
    final showOverlay = _checking || _required != null;
    if (!showOverlay) return widget.child;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = dark ? Colors.white : const Color(0xFF1A1C2E);
    final muted = dark ? Colors.white70 : const Color(0xFF64748B);
    final card = dark ? const Color(0xFF142028) : Colors.white;
    final line = dark ? const Color(0xFF243945) : const Color(0xFFE2E8F0);
    final scaffold = dark ? const Color(0xFF0C1216) : const Color(0xFFF1F4F8);
    final info = _required;
    return Stack(
      fit: StackFit.expand,
      children: [widget.child, Material(
        color: scaffold,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: info == null
                  ? Column(mainAxisSize: MainAxisSize.min, children: [
                      const SizedBox(width: 38, height: 38, child: CircularProgressIndicator(strokeWidth: 3)),
                      const SizedBox(height: 16),
                      Text(kAppName, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: text)),
                      const SizedBox(height: 6),
                      Text('Checking for updates...', style: TextStyle(fontSize: 12.5, color: muted)),
                    ])
                  : ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 430),
                      child: Container(
                        padding: const EdgeInsets.all(22),
                        decoration: BoxDecoration(
                          color: card,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: line),
                        ),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Container(
                            width: 78,
                            height: 78,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withOpacity(0.10),
                              borderRadius: BorderRadius.circular(22),
                            ),
                            child: Image.asset(AppBrand.logo, fit: BoxFit.contain),
                          ),
                          const SizedBox(height: 16),
                          Text('Update Required', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: text)),
                          const SizedBox(height: 8),
                          Text(
                            'A new version of $kAppName is available. Please update the app to continue using it.',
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
                                  Text(info.latestVersion, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.primary)),
                                ]),
                              ],
                            ]),
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            height: 50,
                            child: FilledButton.icon(
                              onPressed: _checking ? null : _openStore,
                              style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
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
                              onPressed: _checking ? null : _runCheck,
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
      )],
    );
  }
}
