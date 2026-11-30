import 'app_flavor.dart';

/// Per-school visual assets. The Noble build uses the Noble Academy logo,
/// while the IQRA build keeps the existing logo.
class AppBrand {
  static const String logo =
      kNoble ? 'assets/images/noble_logo.png' : 'assets/images/logo.png';
}
