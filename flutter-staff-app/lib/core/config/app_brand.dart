import 'app_flavor.dart';

/// Per-school visual assets. Each school build uses its own logo.
class AppBrand {
  static const String logo = kHadraawi
      ? 'assets/images/hadraawi_logo.png'
      : (kNoble ? 'assets/images/noble_logo.png' : 'assets/images/logo.png');
}
