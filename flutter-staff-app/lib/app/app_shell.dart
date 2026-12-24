import 'package:flutter/material.dart';
import 'package:flutter_floating_bottom_bar/flutter_floating_bottom_bar.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/theme/app_theme.dart';
import '../core/config/app_brand.dart';
import '../core/config/app_flavor.dart';
import '../core/l10n/app_localizations.dart';
import '../core/services/update_service.dart';
import '../core/services/play_update_service.dart';
import '../core/services/offline_service.dart';
import '../widgets/offline_banner.dart';
import 'app_provider.dart';
import '../screens/posts/posts_tab.dart';
import '../screens/schedule/schedule_tab.dart';
import '../screens/marks/marks_tab.dart';
import '../screens/attendance/attendance_tab.dart';
import '../screens/profile/profile_tab.dart';
import '../screens/messages/messages_tab.dart';
import '../screens/discipline/discipline_tab.dart';
import '../screens/eval_book/eval_book_tab.dart';
import '../screens/evaluations/evaluations_tab.dart';
import '../screens/settings/settings_tab.dart';
import '../screens/notifications/notifications_tab.dart';
import '../screens/smart_report/smart_report_screen.dart';
import '../screens/homework/homework_tab.dart';
import '../screens/permissions/permissions_tab.dart';
import '../screens/attendance/staff_scan_attendance_screen.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  static void Function(int tabIndex)? switchTab;
  static void Function()? openUpdateDialog;
  static void Function()? openMessages;
  static void Function()? openDiscipline;
  static void Function()? openEvalBook;
  static void Function()? openProfile;
  static void Function()? openPermission;
  static void Function()? openHomework;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  int _currentIndex = 0;
  bool _isFabExpanded = false;
  late TabController _tabController;
  bool _updateAvailable = false;
  Map<String, dynamic>? _pendingUpdate;
  bool _refreshing = false;
  int _refreshTick = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabController = TabController(length: 4, vsync: this);

    AppShell.switchTab = (i) {
      if (i >= 0 && i < 4) {
        _tabController.animateTo(i);
        if (mounted) setState(() => _currentIndex = i);
      }
    };

    AppShell.openUpdateDialog = () {
      if (mounted) _checkForUpdate();
    };

    AppShell.openMessages = () {
      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => const MessagesTab()));
    };

    AppShell.openDiscipline = () {
      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => const DisciplineTab()));
    };

    AppShell.openEvalBook = () {
      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => const EvalBookTab()));
    };

    AppShell.openProfile = () {
      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => const Scaffold(body: SafeArea(child: ProfileTab()))));
    };

    AppShell.openPermission = () {
      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => const PermissionsTab()));
    };

    AppShell.openHomework = () {
      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => const HomeworkTab()));
    };

    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        setState(() => _currentIndex = _tabController.index);
      }
    });

    _silentUpdateCheck();
  }

  Future<void> _silentUpdateCheck() async {
    // The mandatory Finance-style ForceUpdateGate handles updates on every
    // device. Do not call the old native Google Play in-app update prompt here.
    if (!mounted) return;
    setState(() {
      _pendingUpdate = null;
      _updateAvailable = false;
    });
  }

  /// Header refresh: re-fetch provider data (profile/assignments/posts) and
  /// remount the tabs so their initState fetches run again.
  Future<void> _handleRefresh() async {
    if (_refreshing) return;
    setState(() {
      _refreshing = true;
      _refreshTick++;
    });
    try {
      await Provider.of<AppProvider>(context, listen: false).silentRefresh();
      await _silentUpdateCheck();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _refreshing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr(context, 'refreshed')),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      Provider.of<AppProvider>(context, listen: false).silentRefresh();
      OfflineService.flush();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppShell.switchTab = null;
    AppShell.openUpdateDialog = null;
    AppShell.openMessages = null;
    AppShell.openDiscipline = null;
    AppShell.openEvalBook = null;
    AppShell.openProfile = null;
    AppShell.openPermission = null;
    AppShell.openHomework = null;
    _tabController.dispose();
    super.dispose();
  }

  void _showExpandableMenu(BuildContext context) {
    setState(() => _isFabExpanded = true);
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => _ExpandableMenu(
        onClose: () => Navigator.pop(ctx),
      ),
    ).then((_) {
      if (mounted) setState(() => _isFabExpanded = false);
    });
  }

  Future<void> _checkForUpdate() async {
    // Only Google Play is used for updates — no browser download any more.
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(context, 'update_available')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Updates are installed from Google Play. Open the Play Store and tap Update if one is available for this app.',
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr(context, 'later')),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              _openPlayStore();
            },
            child: const Text('Open Play Store'),
          ),
        ],
      ),
    );
  }

  Future<void> _openPlayStore() async {
    final market = Uri.parse('market://details?id=${UpdateService.packageName}');
    final web = Uri.parse(
        'https://play.google.com/store/apps/details?id=${UpdateService.packageName}');
    try {
      final ok = await launchUrl(market, mode: LaunchMode.externalApplication);
      if (!ok) await launchUrl(web, mode: LaunchMode.externalApplication);
    } catch (_) {
      try {
        await launchUrl(web, mode: LaunchMode.externalApplication);
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final prov = Provider.of<AppProvider>(context);

    // Tab 1: Schedule for teachers, Profile for non-teachers
    final Widget tab1 = prov.isTeacher ? const ScheduleTab() : const ProfileTab();
    final String label1 = prov.isTeacher ? tr(context, 'schedule') : tr(context, 'profile');
    final IconData icon1 = prov.isTeacher ? Icons.calendar_month : Icons.person_outline;

    // Tab 2: Marks for teachers, Messages for non-teachers
    final Widget tab2 = prov.isTeacher ? const MarksTab() : const MessagesTab();
    final String label2 = prov.isTeacher ? tr(context, 'marks') : tr(context, 'messages');
    final IconData icon2 = prov.isTeacher ? Icons.assignment : Icons.chat_bubble_outline;

    // Tab 3: Attendance for class teachers, Profile/Reviews for others
    final Widget tab3 = prov.isClassTeacher ? const AttendanceTab() : const ProfileTab();
    final String label3 = prov.isClassTeacher ? tr(context, 'attendance') : tr(context, 'profile');
    final IconData icon3 = prov.isClassTeacher ? Icons.how_to_reg : Icons.badge_outlined;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            // Floating Top Header
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
                  ),
                ],
              ),
              child: Row(
                children: [
                  Image.asset(AppBrand.logo, width: 32, height: 32),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Row(
                      children: [
                        Text(
                          kFixedSchool ? kAppName : tr(context, 'app_title'),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (prov.user != null)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.2),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              prov.user!.branchCode,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),

                  // Refresh
                  GestureDetector(
                    onTap: _handleRefresh,
                    child: CircleAvatar(
                      radius: 16,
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
                          : const Icon(Icons.refresh, size: 20, color: AppColors.primary),
                    ),
                  ),
                  const SizedBox(width: 8),

                  // Notifications Bell
                  GestureDetector(
                    onTap: () {
                      Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationsTab()));
                    },
                    child: const CircleAvatar(
                      radius: 16,
                      backgroundColor: AppColors.primaryLight,
                      child: Icon(Icons.notifications_none, size: 20, color: AppColors.primary),
                    ),
                  ),
                  const SizedBox(width: 8),

                  // Settings / Profile avatar
                  GestureDetector(
                    onTap: () {
                      Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsTab()));
                    },
                    child: const CircleAvatar(
                      radius: 16,
                      backgroundColor: AppColors.primaryLight,
                      child: Icon(Icons.settings_outlined, size: 20, color: AppColors.primary),
                    ),
                  ),
                ],
              ),
            ),

            // Offline Banner
            const OfflineBanner(),

            // Update Available Banner (FIX 10)
            if (_updateAvailable && _pendingUpdate != null)
              GestureDetector(
                onTap: _checkForUpdate,
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.warningSoft,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.warning.withOpacity(0.5)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.system_update_alt,
                          size: 16, color: AppColors.warning),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${tr(context, 'update_available')} — v${_pendingUpdate!['version']}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: AppColors.warning,
                          ),
                        ),
                      ),
                      Text(
                        tr(context, 'download'),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Floating Bottom Bar Layout (hidden while the keyboard is open)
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
                  key: ValueKey(_refreshTick),
                  controller: _tabController,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    const PostsTab(),
                    tab1,
                    tab2,
                    tab3,
                  ],
                ),
                child: Container(
                  height: 65,
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: isDark
                          ? (kHadraawi
                              ? [const Color(0xFF2B0D55), const Color(0xFF140A2B)]
                              : (kNoble
                                  ? [const Color(0xFF0B2E36), const Color(0xFF08191E)]
                                  : [const Color(0xFF3A1613), const Color(0xFF1E0D0B)]))
                          : [AppColors.primary, AppColors.primaryDark],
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
                      _buildNavItem(Icons.article, tr(context, 'posts'), 0, isDark),
                      _buildNavItem(icon1, label1, 1, isDark),
                      _buildNavItem(icon2, label2, 2, isDark),
                      _buildNavItem(icon3, label3, 3, isDark),
                      // Expandable + FAB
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
                            turns: _isFabExpanded ? 0.125 : 0,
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

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.82,
      ),
      child: Container(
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
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    tr(context, 'more_options'),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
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
                  _MenuTile(tr(context, 'smart_report'), Icons.insights, Colors.indigo, () => _nav(context, const SmartReportScreen())),
                  _MenuTile(tr(context, 'homework'), Icons.menu_book_rounded, Colors.deepOrange, () => _nav(context, const HomeworkTab())),
                  _MenuTile(tr(context, 'permission_requests'), Icons.event_available_rounded, AppColors.warning, () => _nav(context, const PermissionsTab())),
                  _MenuTile(tr(context, 'scan_attendance'), Icons.qr_code_scanner_rounded, Colors.teal, () => _openScan(context)),
                  _MenuTile(tr(context, 'messages'), Icons.chat_bubble_outline, AppColors.info, () => _nav(context, const MessagesTab())),
                  _MenuTile(tr(context, 'eval_book'), Icons.menu_book_outlined, Colors.teal, () => _nav(context, const EvalBookTab())),
                  _MenuTile(tr(context, 'discipline'), Icons.gavel_outlined, Colors.deepPurple, () => _nav(context, const DisciplineTab())),
                  _MenuTile(tr(context, 'profile'), Icons.badge_outlined, Colors.orange, () => _nav(context, const Scaffold(body: SafeArea(child: ProfileTab())))),
                  _MenuTile(tr(context, 'settings'), Icons.settings_outlined, Colors.blueGrey, () => _nav(context, const SettingsTab())),
                ],
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  void _nav(BuildContext context, Widget page) {
    onClose();
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }

  Future<void> _openScan(BuildContext context) async {
    onClose();
    final done = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const StaffScanAttendanceScreen()),
    );
    if (done == true) AppShell.switchTab?.call(0);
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
