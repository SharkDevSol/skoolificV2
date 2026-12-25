import 'package:flutter/material.dart';
import '../core/l10n/app_localizations.dart';
import 'package:flutter_floating_bottom_bar/flutter_floating_bottom_bar.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/theme/app_theme.dart';
import '../core/config/app_brand.dart';
import '../core/config/app_flavor.dart';
import '../core/services/update_service.dart';
import '../core/services/play_update_service.dart';
import '../widgets/first_launch_language.dart';
import '../widgets/offline_banner.dart';
import 'app_provider.dart';
import '../../screens/marks/marks_tab.dart';
import '../../screens/payments/payments_tab.dart';
import '../../screens/posts/posts_tab.dart';
import '../../screens/attendance/attendance_tab.dart';
import '../../screens/settings/settings_tab.dart';
import '../../screens/discipline/discipline_tab.dart';
import '../../screens/messages/messages_tab.dart';
import '../../screens/notifications/notifications_tab.dart';
import '../../screens/eval_book/eval_book_tab.dart';
import '../../screens/homework/homework_tab.dart';
import '../../screens/permissions/permission_tab.dart';
import '../core/services/payment_reminder_service.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  // T8: lets any page (e.g. notifications) switch the shell's tab —
  // set by the shell state at init, called with the tab index.
  static void Function(int tabIndex)? switchTab;

  // v4.7: lets the push service open the update popup when an update
  // notification is tapped (even from the system tray).
  static void Function()? openUpdateDialog;

  // v4.9: push tap deep-links to pushed pages (messages, discipline)
  static void Function()? openMessages;
  static void Function()? openDiscipline;
  static void Function()? openHomework;
  static void Function()? openPermission;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  int _currentIndex = 0;
  bool _isFabExpanded = false;
  late TabController _tabController;
  // FIX 11: update availability — drives the red badge on the update button
  bool _updateAvailable = false;
  bool _refreshing = false;
  Map<String, dynamic>? _pendingUpdate;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this); // T1: app resume detection
    _tabController = TabController(length: 4, vsync: this);
    // T8: expose tab switching for notification deep-links
    AppShell.switchTab = (i) {
      if (i >= 0 && i < 4) {
        _tabController.animateTo(i);
        if (mounted) setState(() => _currentIndex = i);
      }
    };
    // v4.7: expose update popup for update-notification taps
    AppShell.openUpdateDialog = () {
      if (mounted) _checkForUpdate();
    };
    // v4.9: expose pushed-page openers for notification deep-links
    AppShell.openMessages = () {
      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => const MessagesTab()));
    };
    AppShell.openDiscipline = () {
      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => const DisciplineTab()));
    };
    AppShell.openHomework = () {
      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => const HomeworkTab()));
    };
    AppShell.openPermission = () {
      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => const PermissionRequestTab()));
    };
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        setState(() => _currentIndex = _tabController.index);
      }
    });
    // FIX 11: check silently on start — badge shows only if a NEWER version
    // the user hasn't taken yet is available
    _silentUpdateCheck();
    // T8: one-time language picker on first launch (after login)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (FirstLaunchLanguageDialog.shouldShow() && mounted) {
        showDialog(
          context: context,
          barrierDismissible: false,
          builder: (_) => const FirstLaunchLanguageDialog(),
        );
      }
      // Check 3-day unpaid months payment reminder
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) {
          final prov = Provider.of<AppProvider>(context, listen: false);
          PaymentReminderService.checkAndRemind(context, prov);
        }
      });
    });
  }

  Future<void> _silentUpdateCheck() async {
    // await PlayStoreUpdate.check(); // server-side ForceUpdateGate handles all platforms
    final update = await UpdateService.checkForUpdate();
    if (mounted) {
      setState(() {
        _pendingUpdate = update;
        _updateAvailable = update != null;
      });
    }
  }

  // T1: when the app comes back to foreground, refresh data silently
  // (in place — no loading screen, no navigation jump)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final prov = Provider.of<AppProvider>(context, listen: false);
      prov.silentRefresh();
      PaymentReminderService.checkAndRemind(context, prov);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppShell.switchTab = null; // T8: clear on dispose
    AppShell.openUpdateDialog = null; // v4.7: clear on dispose
    AppShell.openMessages = null;
    AppShell.openDiscipline = null;
    AppShell.openHomework = null;
    AppShell.openPermission = null;
    _tabController.dispose();
    super.dispose();
  }

  void _showExpandableMenu(BuildContext context) {
    setState(() => _isFabExpanded = true);
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ExpandableMenu(
        onClose: () {
          Navigator.pop(ctx);
        },
      ),
    ).then((_) {
      if (mounted) setState(() => _isFabExpanded = false);
    });
  }

  // FIX 10/11: check server for update; if newer, offer download
  Future<void> _checkForUpdate() async {
    final update = await UpdateService.checkForUpdate();
    if (!mounted) return;
    if (update == null) {
      setState(() => _updateAvailable = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr(context, 'you_are_up_to_date')),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final url = update['url']?.toString() ?? '';
    final notes = update['notes']?.toString() ?? '';
    final version = update['version']?.toString() ?? '';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(context, 'update_available') + ' — v$version'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (notes.isNotEmpty) ...[
              Text(notes, style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 12),
            ],
            Text(
              tr(context, 'update_tap_note'),
              style: const TextStyle(fontSize: 13, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              // FIX 11: "Later" also hides the badge for THIS version
              UpdateService.markVersionSeen(version);
              setState(() => _updateAvailable = false);
            },
            child: Text(tr(context, 'later')),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              // FIX 11: remember this version is handled -> badge hides until
              // the server publishes an even newer one
              UpdateService.markVersionSeen(version);
              setState(() => _updateAvailable = false);
              if (url.isNotEmpty) {
                launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
              }
            },
            child: Text(tr(context, 'download')),
          ),
        ],
      ),
    );
  }

  Future<void> _manualRefresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await context.read<AppProvider>().silentRefresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Updated'),
            duration: Duration(seconds: 1),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final compact = MediaQuery.sizeOf(context).width < 380;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            // 10.4: Floating Top Header — gradient + glow
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              margin: EdgeInsets.symmetric(horizontal: compact ? 8 : 16, vertical: compact ? 4 : 8),
              padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 16, vertical: compact ? 8 : 12),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [AppColors.primary, AppColors.primaryDark],
                ),
                borderRadius: BorderRadius.circular(50),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withOpacity(isDark ? 0.5 : 0.35),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                    spreadRadius: isDark ? 0 : 1,
                  ),
                ],
              ),
              child: Row(
                children: [
                  Image.asset(AppBrand.logo, width: compact ? 26 : 32, height: compact ? 26 : 32),
                  SizedBox(width: compact ? 6 : 12),
                  Expanded(
                    child: Text(
                      kAppName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 15 : 18,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),

                  SizedBox(width: compact ? 4 : 8),
                  // T3: update button is COMPLETELY HIDDEN unless a newer
                  // version the user hasn't taken is available on the server
                  GestureDetector(
                    onTap: _manualRefresh,
                    child: CircleAvatar(
                      radius: compact ? 14 : 16,
                      backgroundColor: AppColors.primaryLight,
                      child: _refreshing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.primary,
                              ),
                            )
                          : Icon(Icons.refresh, size: compact ? 18 : 20, color: AppColors.primary),
                    ),
                  ),
                  SizedBox(width: compact ? 4 : 8),
                  if (_updateAvailable)
                    GestureDetector(
                      onTap: _checkForUpdate,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          CircleAvatar(
                            radius: compact ? 14 : 16,
                            backgroundColor: AppColors.primaryLight,
                            child: Icon(Icons.system_update, size: compact ? 18 : 20, color: AppColors.primary),
                          ),
                          Positioned(
                            right: -2,
                            top: -2,
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: const BoxDecoration(
                                color: Colors.red,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.circle,
                                  size: 5, color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (_updateAvailable) SizedBox(width: compact ? 4 : 8),
                  // 6.1: notification bell next to profile icon, always visible
                  GestureDetector(
                    onTap: () {
                      Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationsTab()));
                    },
                    child: CircleAvatar(
                      radius: compact ? 14 : 16,
                      backgroundColor: AppColors.primaryLight,
                      child: Icon(Icons.notifications_none, size: compact ? 18 : 20, color: AppColors.primary),
                    ),
                  ),
                  SizedBox(width: compact ? 4 : 8),
                  GestureDetector(
                    onTap: () {
                      Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsTab()));
                    },
                    child: CircleAvatar(
                      radius: compact ? 14 : 16,
                      backgroundColor: AppColors.primaryLight,
                      child: Icon(Icons.person, size: compact ? 18 : 20, color: AppColors.primary),
                    ),
                  ),
                ],
              ),
            ),
            // Main Content
            // T4 final: offline banner — shows when connectivity drops
            const OfflineBanner(),
            Expanded(
              child: BottomBar(
                layout: BottomBarLayout.adaptive(
                  maxWidth: 500,
                  offset: 24.0,
                  borderRadius: BorderRadius.circular(50),
                  respectSafeArea: true,
                ),
                motion: const BottomBarMotion.cupertino(),
                scrollBehavior: const BottomBarScrollBehavior(
                  hideOnScroll: true,
                  showAtStart: true,
                  deltaThreshold: 10.0,
                ),
                body: TabBarView(
                  controller: _tabController,
                  physics: const NeverScrollableScrollPhysics(), // disable swipe
                  children: const [
                    PostsTab(),   // 4.2: Posts is the first screen shown
                    MarksTab(),
                    PaymentsTab(),
                    AttendanceTab(),
                  ],
                ),
                child: Container(
                  height: 65,
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    // 10.4: gradient floating nav with glow
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [AppColors.primary, AppColors.primaryDark],
                    ),
                    borderRadius: BorderRadius.circular(50),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.primary.withOpacity(isDark ? 0.55 : 0.4),
                        blurRadius: 18,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _buildNavItem(Icons.article, tr(context, 'posts'), 0, isDark),   // 4.2: Posts first
                      _buildNavItem(Icons.assignment, tr(context, 'marks'), 1, isDark),
                      _buildNavItem(Icons.account_balance_wallet, tr(context, 'pay'), 2, isDark),
                      _buildNavItem(Icons.calendar_month, tr(context, 'attend'), 3, isDark),
                      // 5th Item: Expandable FAB
                      GestureDetector(
                        onTap: () => _showExpandableMenu(context),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            color: _isFabExpanded ? AppColors.accent : AppColors.primary,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: (_isFabExpanded ? AppColors.accent : AppColors.primary).withOpacity(0.4),
                                blurRadius: 8,
                                offset: const Offset(0, 4),
                              )
                            ],
                          ),
                          child: AnimatedRotation(
                            turns: _isFabExpanded ? 0.125 : 0, // 45 degrees
                            duration: const Duration(milliseconds: 200),
                            child: const Icon(Icons.add, color: Colors.white, size: 24),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNavItem(IconData icon, String label, int index, bool isDark) {
    final isSelected = _currentIndex == index;
    final color = isSelected ? Colors.white : Colors.white60;
    
    return Expanded(
      child: GestureDetector(
        onTap: () => _tabController.animateTo(index),
        behavior: HitTestBehavior.opaque,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 24, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                color: color,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _ExpandableMenu extends StatelessWidget {
  final VoidCallback onClose;
  const _ExpandableMenu({required this.onClose});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        borderRadius: BorderRadius.circular(32),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.2),
            blurRadius: 20,
            offset: const Offset(0, 10),
          )
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(tr(context, 'more_options'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              IconButton(icon: const Icon(Icons.close), onPressed: onClose),
            ],
          ),
          const SizedBox(height: 16),
          GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 16,
            crossAxisSpacing: 16,
            children: [
              _MenuTile(tr(context, 'messages'), Icons.chat_bubble_outline, AppColors.info, () => _nav(context, const MessagesTab())),
              _MenuTile(tr(context, 'homework'), Icons.menu_book_rounded, AppColors.success,
                  () => _nav(context, const HomeworkTab())),
              _MenuTile(tr(context, 'permission_request'), Icons.event_available_rounded, AppColors.warning,
                  () => _nav(context, const PermissionRequestTab())),
              _MenuTile(tr(context, 'eval_book'), Icons.menu_book_outlined, Colors.teal, () => _nav(context, const EvalBookTab())),
              _MenuTile(tr(context, 'discipline'), Icons.gavel_outlined, Colors.deepPurple, () => _nav(context, const DisciplineTab())),
              // FIX 5: Notifications REMOVED from menu — it lives in the header bell now
            ],
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  void _nav(BuildContext context, Widget page) {
    onClose();
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }
}

class _MenuTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _MenuTile(this.label, this.icon, this.color, this.onTap);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isDark ? color.withOpacity(0.2) : color.withOpacity(0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 28),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}






