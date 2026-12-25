import 'dart:io';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'brand.dart';
import 'l10n.dart';
import 'theme.dart';

class UpdateRequiredPage extends StatelessWidget {
  const UpdateRequiredPage({
    super.key,
    required this.dark,
    required this.currentVersion,
    required this.latestVersion,
    required this.playStoreUrl,
    this.apkUrl = '',
    this.storeUrl = '',
    required this.packageId,
    required this.onRetry,
    this.checking = false,
  });

  final bool dark;
  final String currentVersion;
  final String latestVersion;
  final String playStoreUrl;
  final String apkUrl;
  final String storeUrl;
  final String packageId;
  final VoidCallback onRetry;
  final bool checking;

  Future<void> _openStore(BuildContext context) async {
    if (Platform.isIOS) {
      final iosStore = storeUrl.trim();
      try {
        if (await launchUrl(Uri.parse(iosStore.isNotEmpty ? iosStore : 'https://apps.apple.com/'), mode: LaunchMode.externalApplication)) return;
      } catch (_) {}
      return;
    }
    // Google Play only on Android (never open an APK/browser download).
    final market = Uri.parse('market://details?id=$packageId');
    final web = Uri.parse(playStoreUrl.isNotEmpty ? playStoreUrl : 'https://play.google.com/store/apps/details?id=$packageId');
    try {
      final ok = await launchUrl(market, mode: LaunchMode.externalApplication);
      if (ok) return;
    } catch (_) {}
    try {
      final ok = await launchUrl(web, mode: LaunchMode.externalApplication);
      if (ok) return;
    } catch (_) {}
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: T('Could not open Google Play Store. Please try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return Scaffold(
      backgroundColor: AppColors.scaffold(dark),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: AppColors.card(dark),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AppColors.line(dark)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 78,
                    height: 78,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(22)),
                    child: Image.asset(logoSchool, fit: BoxFit.contain),
                  ),
                  const SizedBox(height: 16),
                  T('Update Required', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: text)),
                  const SizedBox(height: 8),
                  T(
                    'A new version of $appTitle is available. Please update the app to continue using it.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: muted, height: 1.45),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(color: AppColors.scaffold(dark), borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.line(dark))),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            T('Installed version', style: TextStyle(fontSize: 12, color: muted)),
                            T(currentVersion, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: text)),
                          ],
                        ),
                        if (latestVersion.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              T('Latest version', style: TextStyle(fontSize: 12, color: muted)),
                              T(latestVersion, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.primary)),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton.icon(
                      onPressed: checking ? null : () => _openStore(context),
                      style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                      icon: checking
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                          : const Icon(Icons.system_update_rounded),
                      label: T(checking ? 'Checking...' : 'Update App', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: OutlinedButton.icon(
                      onPressed: checking ? null : onRetry,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: T('I already updated — check again', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
