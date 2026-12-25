/// Lightweight registry so the currently visible native page can handle the
/// Android system back button before the shell changes page or exits.
class AppBack {
  static int _nextId = 0;
  static final Map<int, Future<bool> Function()> _handlers = {};

  static int register(Future<bool> Function() handler) {
    final id = ++_nextId;
    _handlers[id] = handler;
    return id;
  }

  static void unregister(int? id) {
    if (id != null) _handlers.remove(id);
  }

  /// Runs handlers from newest to oldest. Returns true when a page consumed
  /// the back press (for example closing a class detail view).
  static Future<bool> invoke() async {
    final ids = _handlers.keys.toList().reversed.toList();
    for (final id in ids) {
      final h = _handlers[id];
      if (h == null) continue;
      try {
        if (await h()) return true;
      } catch (_) {}
    }
    return false;
  }
}
