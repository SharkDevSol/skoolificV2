/// Build-time variant switch for the admin apps.
///
/// IQRA Admin keeps the branch-code login (IQRA1-IQRA5).
/// Bilal Admin is built with --dart-define=BILAL=true and only asks for
/// username + password; the branch is fixed to BILAL.
/// Noble Admin is built with --dart-define=NOBLE=true; branch is fixed to NOBLE
/// and talks only to noble.skoolific.com.
class AppVariant {
  static const bool isBilal = bool.fromEnvironment('BILAL', defaultValue: false);
  static const bool isNoble = bool.fromEnvironment('NOBLE', defaultValue: false);

  static const String appName = isNoble
      ? 'Noble Admin'
      : (isBilal ? 'Bilal Admin' : 'IQRA Admin');

  static const String defaultBranch =
      isNoble ? 'NOBLE' : (isBilal ? 'BILAL' : 'IQRA3');

  static const String adminLabel = isNoble
      ? 'Noble Administration'
      : (isBilal ? 'Bilal Administration' : 'School Administration Console');

  static const List<String> branches = isNoble
      ? ['NOBLE']
      : (isBilal
          ? ['BILAL']
          : ['IQRA1', 'IQRA2', 'IQRA3', 'IQRA4', 'IQRA5']);
}
