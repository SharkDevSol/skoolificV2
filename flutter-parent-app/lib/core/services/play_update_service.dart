/// Native Google Play in-app update prompt is disabled.
///
/// All update checks now use the mandatory server-side, Finance-style
/// [ForceUpdateGate] screen, which opens Google Play only.
class PlayStoreUpdate {
  static Future<void> check() async {}
}
