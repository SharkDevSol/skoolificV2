import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api.dart';
import 'biometric_auth.dart';
import 'brand.dart';
import 'theme.dart';
import 'l10n.dart';

class FinanceLoginPage extends StatefulWidget {
  const FinanceLoginPage({super.key, required this.dark, required this.onToggleDark, required this.onLoggedIn, this.notice});

  final bool dark;
  final VoidCallback onToggleDark;
  final VoidCallback onLoggedIn;
  final String? notice;

  @override
  State<FinanceLoginPage> createState() => _FinanceLoginPageState();
}

class _FinanceLoginPageState extends State<FinanceLoginPage> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _passFocus = FocusNode();
  bool _loading = false;
  bool _bioLoading = false;
  bool _obscure = true;
  String? _error;
  BiometricStatus? _bioStatus;
  List<Map<String, String>> _branches = const [];
  String _branch = '';
  bool _loadingBranches = true;

  @override
  void initState() {
    super.initState();
    _loadBiometricStatus();
    _loadBranches();
  }

  Future<void> _loadBiometricStatus() async {
    final s = await BiometricAuth.getStatus();
    if (!mounted) return;
    setState(() => _bioStatus = s);
  }

  Future<void> _loadBranches() async {
    List<Map<String, String>> list = const [];
    try {
      list = await Api.loginBranches();
    } catch (_) {}
    String saved = '';
    try {
      final p = await SharedPreferences.getInstance();
      saved = (p.getString('finance_last_branch') ?? '').toUpperCase();
    } catch (_) {}
    if (!mounted) return;
    final codes = list.map((e) => (e['branchCode'] ?? '').toUpperCase()).toSet();
    setState(() {
      _branches = list;
      _branch = codes.contains(saved) ? saved : '';
      _loadingBranches = false;
    });
  }

  Future<void> _rememberBranch(String? code) async {
    try {
      final p = await SharedPreferences.getInstance();
      if (code == null || code.isEmpty) {
        await p.remove('finance_last_branch');
      } else {
        await p.setString('finance_last_branch', code.toUpperCase());
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _passFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_loading || _bioLoading) return;
    final u = _user.text.trim();
    final p = _pass.text;
    if (u.isEmpty || p.isEmpty) {
      setState(() => _error = 'Enter your username and password');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final selected = _branch.trim().isEmpty ? null : _branch.trim().toUpperCase();
    final err = await Api.login(u, p, branchCode: selected);
    if (!mounted) return;
    if (err == null) {
      final effectiveBranch = Api.branchCode ?? selected;
      await _rememberBranch(effectiveBranch);
      final status = await BiometricAuth.getStatus();
      if (status.supported) {
        await BiometricAuth.saveCredentials(u, p, branchCode: effectiveBranch);
      }
      if (!mounted) return;
      widget.onLoggedIn();
    } else {
      setState(() {
        _loading = false;
        _error = err;
      });
    }
  }

  Future<void> _biometricLogin() async {
    if (_loading || _bioLoading) return;
    setState(() {
      _bioLoading = true;
      _error = null;
    });
    final verified = await BiometricAuth.authenticate();
    if (!mounted) return;
    if (!verified) {
      setState(() {
        _bioLoading = false;
        _error = BiometricAuth.lastError ?? 'Fingerprint / Face verification was cancelled or failed.';
      });
      return;
    }
    final creds = await BiometricAuth.readCredentials();
    if (!mounted) return;
    if (creds == null) {
      setState(() {
        _bioLoading = false;
        _bioStatus = null;
        _error = 'Biometric login is not set up. Please sign in with your password first.';
      });
      return;
    }
    final branchForBio = creds.branchCode ?? (_branch.trim().isEmpty ? null : _branch.trim().toUpperCase());
    final err = await Api.login(creds.username, creds.password, branchCode: branchForBio);
    if (!mounted) return;
    if (err == null) {
      final effectiveBranch = Api.branchCode ?? branchForBio;
      await _rememberBranch(effectiveBranch);
      widget.onLoggedIn();
    } else {
      setState(() {
        _bioLoading = false;
        _error = err.toLowerCase().contains('invalid')
            ? 'Biometric login expired. Please sign in with your password once to re-enable it.'
            : err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    final text = AppColors.text(dark);
    final muted = AppColors.muted(dark);
    return Scaffold(
      backgroundColor: AppColors.scaffold(dark),
      body: Stack(
        children: [
          Container(
            height: MediaQuery.of(context).size.height * 0.46,
            decoration: BoxDecoration(gradient: AppColors.gradient),
          ),
          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      IconButton(
                        onPressed: widget.onToggleDark,
                        icon: Icon(dark ? Icons.light_mode_rounded : Icons.dark_mode_rounded, color: Colors.white),
                        tooltip: tr('Toggle theme'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: Container(
                      width: 84,
                      height: 84,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 22, offset: Offset(0, 10))],
                      ),
                      child: Image.asset(logoSchool, fit: BoxFit.contain),
                    ),
                  ),
                  const SizedBox(height: 14),
                  T(
                    appTitle,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w900, letterSpacing: 0.3),
                  ),
                  const SizedBox(height: 5),
                  T(
                    '$appSchoolLine · Finance & Super Finance Portal',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Color(0xFFDDEAF0), fontSize: 12.5),
                  ),
                  const SizedBox(height: 34),
                  Container(
                    padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
                    decoration: BoxDecoration(
                      color: AppColors.card(dark),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: AppColors.line(dark)),
                      boxShadow: [BoxShadow(color: dark ? const Color(0x66000000) : const Color(0x220F172A), blurRadius: 30, offset: const Offset(0, 14))],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        T('Welcome back', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: text)),
                        const SizedBox(height: 4),
                        T(
                          'Sign in with your Finance or Super Finance account.',
                          style: TextStyle(fontSize: 12.5, color: muted, height: 1.4),
                        ),
                        const SizedBox(height: 18),
                        if (widget.notice != null) ...[
                          Container(
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: const Color(0x22D97706),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: const Color(0x55D97706)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.timer_off_rounded, color: Color(0xFFD97706), size: 18),
                                const SizedBox(width: 8),
                                Expanded(child: T(widget.notice!, style: const TextStyle(color: Color(0xFFB45309), fontSize: 12.5, fontWeight: FontWeight.w600))),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (_error != null) ...[
                          Container(
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: const Color(0x22D64545),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: const Color(0x55D64545)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.error_outline_rounded, color: Color(0xFFD64545), size: 18),
                                const SizedBox(width: 8),
                                Expanded(child: T(_error!, style: const TextStyle(color: Color(0xFFD64545), fontSize: 12.5))),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (!_loadingBranches && _branches.isNotEmpty) ...[
                          DropdownButtonFormField<String>(
                            key: ValueKey('login-branch-$_branch-${_branches.length}'),
                            initialValue: _branch,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: tr('Branch'),
                              prefixIcon: const Icon(Icons.account_tree_rounded),
                              helperText: tr('Choose your branch if the same username is used in more than one branch'),
                              helperMaxLines: 2,
                            ),
                            items: [
                              DropdownMenuItem<String>(
                                value: '',
                                child: T('Auto / Super Finance', style: TextStyle(fontSize: 13.5)),
                              ),
                              ..._branches.map((b) {
                                final code = (b['branchCode'] ?? '').toUpperCase();
                                final name = (b['branchName'] ?? code).toString();
                                return DropdownMenuItem<String>(
                                  value: code,
                                  child: Text('$code · $name', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: text)),
                                );
                              }),
                            ],
                            onChanged: (v) => setState(() => _branch = (v ?? '').toUpperCase()),
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextField(
                          controller: _user,
                          textInputAction: TextInputAction.next,
                          autocorrect: false,
                          style: TextStyle(color: text),
                          decoration: InputDecoration(
                            hintText: tr('Username'),
                            prefixIcon: Icon(Icons.person_outline_rounded),
                          ),
                          onSubmitted: (_) => _passFocus.requestFocus(),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _pass,
                          focusNode: _passFocus,
                          obscureText: _obscure,
                          textInputAction: TextInputAction.done,
                          style: TextStyle(color: text),
                          decoration: InputDecoration(
                            hintText: tr('Password'),
                            prefixIcon: const Icon(Icons.lock_outline_rounded),
                            suffixIcon: IconButton(
                              onPressed: () => setState(() => _obscure = !_obscure),
                              icon: Icon(_obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                            ),
                          ),
                          onSubmitted: (_) => _submit(),
                        ),
                        const SizedBox(height: 18),
                        SizedBox(
                          height: 52,
                          child: FilledButton(
                            onPressed: _loading ? null : _submit,
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            ),
                            child: _loading
                                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                                : const T('Sign In', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                          ),
                        ),
                        if (_bioStatus?.available == true) ...[
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 52,
                            child: OutlinedButton.icon(
                              onPressed: (_loading || _bioLoading) ? null : _biometricLogin,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.primary,
                                side: BorderSide(color: AppColors.primary.withValues(alpha: 0.55), width: 1.3),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                              icon: _bioLoading
                                  ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.primary))
                                  : const Icon(Icons.fingerprint_rounded, size: 25),
                              label: T(_bioStatus!.label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
                            ),
                          ),
                        ] else if (_bioStatus?.supported == true) ...[
                          const SizedBox(height: 10),
                          T(
                            'After signing in once, you can use Fingerprint / Face to login next time.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 10.8, color: muted, height: 1.35),
                          ),
                        ],
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.verified_user_rounded, size: 14, color: muted),
                            const SizedBox(width: 6),
                            Expanded(
                              child: T(
                                'Super Finance: all pages & all branches · Finance: granted pages only',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 10.5, color: muted, height: 1.35),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  T(
                    'Need help? Contact your school finance administrator',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.85)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
