import 'app_variant.dart';

/// Per-school visual assets. Noble builds use the Noble Academy logo.
class AppBrand {
  static const String logo =
      AppVariant.isNoble ? 'assets/images/noble_logo.png' : 'assets/images/logo.png';
}
