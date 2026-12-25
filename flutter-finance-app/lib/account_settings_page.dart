import 'package:flutter/material.dart';
import 'api.dart';
import 'biometric_auth.dart';
import 'brand.dart';
import 'l10n.dart';
import 'native_common.dart';
import 'page_catalog.dart';
import 'theme.dart';

const _green = Color(0xFF107C41);
const _red = Color(0xFFD64545);

class AccountSettingsNative extends StatefulWidget {
  const AccountSettingsNative({super.key});
  @override
  State<AccountSettingsNative> createState() => _AccountSettingsNativeState();
}

class _AccountSettingsNativeState extends State<AccountSettingsNative> {
  final _newUsername = TextEditingController();
  final _usernamePassword = TextEditingController();
  final _currentPassword = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _savingUser = false;
  bool _savingPass = false;
  bool _savingBio = false;
  String? _userMsg;
  bool _userOk = false;
  String? _passMsg;
  bool _passOk = false;
  BiometricStatus? _bio;

  @override
  void initState() {
    super.initState();
    _loadBio();
  }

  Future<void> _loadBio() async {
    final s = await BiometricAuth.getStatus();
    if (!mounted) return;
    setState(() => _bio = s);
  }

  Future<void> _disableBio() async {
    await BiometricAuth.clearCredentials();
    await _loadBio();
    if (!mounted) return;
    showSnack(context, 'Fingerprint / Face login disabled');
  }

  Future<String?> _askCurrentPassword(String title) async {
    final ctl = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: T(title),
        content: TextField(
          controller: ctl,
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('Current password'), prefixIcon: Icon(Icons.lock_rounded)),
          onSubmitted: (_) => Navigator.of(ctx).pop(ctl.text),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const T('Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(ctl.text), child: const T('Confirm')),
        ],
      ),
    );
    ctl.dispose();
    return result;
  }

  Future<void> _enableBio() async {
    if (_savingBio) return;
    final status = _bio ?? await BiometricAuth.getStatus();
    if (!mounted) return;
    if (!status.supported) {
      showSnack(context, 'This device does not support fingerprint or face biometrics, or no biometric is enrolled.');
      return;
    }
    final pw = await _askCurrentPassword('Enable Fingerprint / Face Login');
    if (pw == null || pw.isEmpty || !mounted) return;
    setState(() => _savingBio = true);
    final res = await Api.postJson('/finance-app/verify-password', {'password': pw});
    if (!mounted) return;
    if (!res.ok) {
      setState(() => _savingBio = false);
      showSnack(context, errorText(res, 'Current password is incorrect'));
      return;
    }
    final verified = await BiometricAuth.authenticate(reason: tr('Enable Fingerprint / Face Login'));
    if (!mounted) return;
    if (!verified) {
      setState(() => _savingBio = false);
      showSnack(context, BiometricAuth.lastError ?? 'Biometric authentication was cancelled or failed.');
      return;
    }
    final saved = await BiometricAuth.saveCredentials(Api.username, pw, branchCode: Api.branchCode);
    if (!mounted) return;
    setState(() => _savingBio = false);
    if (saved) {
      await _loadBio();
      if (mounted) showSnack(context, 'Fingerprint / Face login enabled');
    } else {
      showSnack(context, 'Could not enable biometric login');
    }
  }

  @override
  void dispose() {
    _newUsername.dispose();
    _usernamePassword.dispose();
    _currentPassword.dispose();
    _newPassword.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  Future<void> _changeUsername() async {
    if (_savingUser) return;
    if (_newUsername.text.trim().isEmpty || _usernamePassword.text.isEmpty) {
      setState(() { _userOk = false; _userMsg = 'Fill all fields'; });
      return;
    }
    setState(() { _savingUser = true; _userMsg = null; });
    final res = await Api.postJson('/super-finance/change-username', {
      'currentUsername': Api.username,
      'newUsername': _newUsername.text.trim(),
      'password': _usernamePassword.text,
    });
    if (!mounted) return;
    setState(() {
      _savingUser = false;
      _userOk = res.ok && (res.map?['success'] == true);
      _userMsg = _userOk
          ? 'Username changed to ${res.map?['newUsername'] ?? _newUsername.text.trim()}. Please logout and login again.'
          : errorText(res, 'Could not change username');
    });
    if (_userOk) {
      await BiometricAuth.updateSavedCredentials((res.map?['newUsername'] ?? _newUsername.text.trim()).toString(), _usernamePassword.text);
      _newUsername.clear();
      _usernamePassword.clear();
    }
  }

  Future<void> _changePassword() async {
    if (_savingPass) return;
    if (_currentPassword.text.isEmpty || _newPassword.text.isEmpty || _confirmPassword.text.isEmpty) {
      setState(() { _passOk = false; _passMsg = 'Fill all fields'; });
      return;
    }
    if (_newPassword.text != _confirmPassword.text) {
      setState(() { _passOk = false; _passMsg = 'New passwords do not match'; });
      return;
    }
    setState(() { _savingPass = true; _passMsg = null; });
    final res = await Api.postJson('/finance-app/change-password', {
      'currentPassword': _currentPassword.text,
      'newPassword': _newPassword.text,
    });
    if (!mounted) return;
    final ok = res.ok && (res.map?['success'] == true);
    if (ok) {
      await BiometricAuth.updateSavedPassword(_newPassword.text);
    }
    if (!mounted) return;
    setState(() {
      _savingPass = false;
      _passOk = ok;
      _passMsg = _passOk ? 'Password changed successfully. Please logout and login again.' : errorText(res, 'Could not change password');
    });
    if (_passOk) {
      _currentPassword.clear();
      _newPassword.clear();
      _confirmPassword.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    final tabs = Api.grantedTabs;
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
      children: [
        const NativePageHeader(title: 'Settings', subtitle: 'Account, branch and app preferences', icon: Icons.settings_rounded),
        PageCard(
          child: Row(
            children: [
              CircleAvatar(radius: 26, backgroundColor: AppColors.primary.withValues(alpha: 0.14), child: Icon(Api.isSuperFinance ? Icons.workspace_premium_rounded : Icons.account_balance_wallet_rounded, color: AppColors.primary, size: 26)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    T(Api.fullName, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: text)),
                    const SizedBox(height: 2),
                    T('@${Api.username}', style: TextStyle(fontSize: 12, color: muted)),
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        BranchChip(label: Api.isSuperFinance ? 'SUPER FINANCE' : 'FINANCE'),
                        BranchChip(label: Api.isSuperFinance ? 'All allowed branches' : (Api.branchCode ?? '-')),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        PageCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              T('Access summary', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: text)),
              const SizedBox(height: 6),
              T(
                Api.isSuperFinance
                    ? 'Full access to all ${financePages.length} Super Finance pages and all branches. You can create finance accounts and choose page access for finance staff.'
                    : 'Finance account · ${tabs.length} page${tabs.length == 1 ? '' : 's'} granted · Branch ${Api.branchCode ?? '-'}',
                style: TextStyle(fontSize: 12.3, color: muted, height: 1.45),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: tabs.take(16).map((t) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.09), borderRadius: BorderRadius.circular(12)),
                      child: T(pageByKey(t)?.label ?? t, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: text)),
                    )).toList(),
              ),
              if (tabs.length > 16) Padding(padding: const EdgeInsets.only(top: 6), child: T('+ ${tabs.length - 16} more pages', style: TextStyle(fontSize: 11, color: muted))),
            ],
          ),
        ),
        PageCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.language_rounded, color: AppColors.primary, size: 22),
                  const SizedBox(width: 8),
                  Expanded(child: T('App Language', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text))),
                  BranchChip(label: AppLanguageStore.current.nativeName, color: AppColors.primary),
                ],
              ),
              const SizedBox(height: 4),
              T('Choose the language for all pages', style: TextStyle(fontSize: 12, color: muted, height: 1.4)),
              const SizedBox(height: 8),
              ...AppLanguage.values.map((lang) {
                final selected = AppLanguageStore.current == lang;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () async {
                      await AppLanguageStore.setLanguage(lang);
                      if (!mounted) return;
                      setState(() {});
                      showSnack(context, 'Language changed');
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                      decoration: BoxDecoration(
                        color: selected ? AppColors.primary.withValues(alpha: 0.10) : AppColors.scaffold(dark),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: selected ? AppColors.primary : AppColors.line(dark)),
                      ),
                      child: Row(
                        children: [
                          Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, size: 19, color: selected ? AppColors.primary : muted),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(lang.nativeName, textDirection: lang == AppLanguage.arabic ? TextDirection.rtl : TextDirection.ltr, style: TextStyle(fontSize: 13.5, fontWeight: selected ? FontWeight.w900 : FontWeight.w600, color: selected ? AppColors.primary : text)),
                                if (lang != AppLanguage.english)
                                  T(lang.englishName, style: TextStyle(fontSize: 10.5, color: muted)),
                              ],
                            ),
                          ),
                          if (selected) Icon(Icons.check_circle_rounded, size: 19, color: AppColors.primary),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
        PageCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.fingerprint_rounded, color: AppColors.primary, size: 22),
                  const SizedBox(width: 8),
                  Expanded(child: T('Biometric Login', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text))),
                  BranchChip(
                    label: _bio == null ? 'Checking' : (_bio!.available ? 'ENABLED' : (_bio!.supported ? 'AVAILABLE' : 'NOT AVAILABLE')),
                    color: _bio?.available == true ? _green : Colors.grey,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              T(
                _bio?.available == true
                    ? 'You can login with ${_bio!.shortLabel} on this device. Your credentials are stored securely on the device.'
                    : (_bio?.supported == true
                        ? 'This device supports ${_bio!.shortLabel}. Sign in with your password once to enable biometric login.'
                        : 'This device does not support fingerprint or face biometrics, or no biometric is enrolled.'),
                style: TextStyle(fontSize: 12, color: muted, height: 1.4),
              ),
              if (_bio?.hasSavedCredentials == true) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _disableBio,
                  style: OutlinedButton.styleFrom(foregroundColor: _red, side: const BorderSide(color: _red)),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const T('Disable biometric login', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ] else if (_bio?.supported == true) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: FilledButton.icon(
                    onPressed: _savingBio ? null : _enableBio,
                    style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                    icon: _savingBio
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.fingerprint_rounded, size: 19),
                    label: T(_savingBio ? 'Saving...' : 'Enable Fingerprint / Face Login', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ],
          ),
        ),
        PageCard(
          child: Row(
            children: [
              Icon(Icons.timer_off_rounded, color: AppColors.accent, size: 21),
              const SizedBox(width: 9),
              Expanded(child: T('Automatic logout: the app logs out automatically after 30 minutes of inactivity.', style: TextStyle(fontSize: 12, color: muted, height: 1.4))),
            ],
          ),
        ),
        PageCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.cloud_off_rounded, color: AppColors.primary, size: 21),
                  const SizedBox(width: 8),
                  Expanded(child: T('Offline Mode', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text))),
                  ValueListenableBuilder<OfflineSyncState>(
                    valueListenable: Api.offlineState,
                    builder: (context, st, _) => BranchChip(
                      label: st.pending > 0 ? '${st.pending} PENDING' : 'READY',
                      color: st.pending > 0 ? AppColors.accent : _green,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              T('If internet is weak or offline, changes (payments, settings, salaries, attendance, students) are saved on this phone and sent automatically when the connection returns. Each change has a unique key so the same request is never posted twice.', style: TextStyle(fontSize: 12, color: muted, height: 1.4)),
              const SizedBox(height: 8),
              ValueListenableBuilder<OfflineSyncState>(
                valueListenable: Api.offlineState,
                builder: (context, st, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (st.message != null && st.message!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: T(st.message!, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: st.success ? _green : AppColors.accent)),
                      ),
                    OutlinedButton.icon(
                      onPressed: st.syncing || st.pending == 0 ? null : () async {
                        await Api.flushOffline();
                        if (mounted) showSnack(context, Api.offlineState.value.message ?? 'Offline sync checked');
                      },
                      icon: const Icon(Icons.sync_rounded, size: 18),
                      label: T(st.syncing ? 'Syncing...' : 'Sync Now', style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (Api.isSuperFinance) ...[
          PageCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                T('Change Username', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text)),
                const SizedBox(height: 4),
                T('Current username: ${Api.username}', style: TextStyle(fontSize: 11.5, color: muted)),
                const SizedBox(height: 10),
                TextField(controller: _newUsername, decoration: InputDecoration(labelText: tr('New username'), prefixIcon: Icon(Icons.person_rounded))),
                const SizedBox(height: 10),
                TextField(controller: _usernamePassword, obscureText: true, decoration: InputDecoration(labelText: tr('Current password'), prefixIcon: Icon(Icons.lock_rounded))),
                if (_userMsg != null) Padding(padding: const EdgeInsets.only(top: 9), child: T(_userMsg!, style: TextStyle(fontSize: 11.5, color: _userOk ? _green : _red, fontWeight: FontWeight.w700))),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: FilledButton.icon(
                    onPressed: _savingUser ? null : _changeUsername,
                    style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                    icon: _savingUser ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.save_rounded, size: 18),
                    label: T(_savingUser ? 'Saving...' : 'Update Username', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (!Api.isSuperFinance)
          const InfoBanner(text: 'Your Finance account username and page access are managed by Super Finance. You can change your password below.', icon: Icons.manage_accounts_rounded),
        PageCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              T('Change Password', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text)),
                const SizedBox(height: 10),
                TextField(controller: _currentPassword, obscureText: true, decoration: InputDecoration(labelText: tr('Current password'), prefixIcon: Icon(Icons.lock_rounded))),
                const SizedBox(height: 10),
                TextField(controller: _newPassword, obscureText: true, decoration: InputDecoration(labelText: tr('New password'), prefixIcon: Icon(Icons.lock_reset_rounded))),
                const SizedBox(height: 10),
                TextField(controller: _confirmPassword, obscureText: true, decoration: InputDecoration(labelText: tr('Confirm new password'), prefixIcon: Icon(Icons.lock_reset_rounded))),
                if (_passMsg != null) Padding(padding: const EdgeInsets.only(top: 9), child: T(_passMsg!, style: TextStyle(fontSize: 11.5, color: _passOk ? _green : _red, fontWeight: FontWeight.w700))),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: FilledButton.icon(
                    onPressed: _savingPass ? null : _changePassword,
                    style: FilledButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                    icon: _savingPass ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.save_rounded, size: 18),
                    label: T(_savingPass ? 'Saving...' : 'Update Password', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
          ),
        PageCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              T(appTitle, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: text)),
              const SizedBox(height: 4),
              T('$appSchoolLine · Native Finance app · v1.0.5', style: TextStyle(fontSize: 11.5, color: muted)),
              const SizedBox(height: 3),
              T('All pages run natively inside this app with live branch data. No WebView is used.', style: TextStyle(fontSize: 11.5, color: muted)),
            ],
          ),
        ),
      ],
    );
  }
}
