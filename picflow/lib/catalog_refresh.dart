part of 'read_session.dart';

enum CatalogUpdate { none, updating, available, offline }

/// Coordinates an opt-in, short cache window with the visible catalog.
/// A response belongs to the exact plan and first page that started it.
/// Only retain a reference while the network request is running.
class _CatalogRefresh {
  AlbumPage? _prior;
  CatalogUpdate state = CatalogUpdate.none;
  bool get active => _prior != null;

  AlbumPage? begin(PageStore store, PageKey key) {
    final plan = key.plan;
    if (!plan.root ||
        plan.pinned ||
        plan.paths.length != 1 ||
        plan.current.stage != Stage.works ||
        plan.current.autoEnter ||
        plan.current.rendered ||
        plan.needsVisiblePage) return null;
    final page = store.updating(key);
    if (page == null ||
        page.entries.isEmpty ||
        page.alternatives.isNotEmpty ||
        page.unavailable.isNotEmpty ||
        page.resolved != null && page.resolved != plan ||
        !page.entries.every((row) =>
            row.kind == Kind.album && row is! PanelLink && !row.readerLink)) {
      return null;
    }
    state = CatalogUpdate.updating;
    return _prior = page;
  }

  /// A conditional 304 returns the same object. Preserve the user's
  /// shuffled order, even if the server replied before the first touch.
  bool retain(AlbumPage incoming, {required bool touched}) {
    final before = _prior;
    clear();
    if (before == null) return false;
    if (incoming.stale) {
      state = CatalogUpdate.offline;
      return true;
    }
    if (_unchanged(before, incoming)) return true;
    if (!touched) return false;
    state = CatalogUpdate.available;
    return true;
  }

  static bool _unchanged(AlbumPage a, AlbumPage b) {
    if (identical(a, b)) return true;
    if (a.url != b.url ||
        a.next != b.next ||
        a.entries.length != b.entries.length ||
        !setEquals(a.notes, b.notes)) {
      return false;
    }
    for (var i = 0; i < a.entries.length; i++) {
      final l = a.entries[i], r = b.entries[i];
      if (l.url != r.url ||
          l.label != r.label ||
          l.cover != r.cover ||
          l.original != r.original ||
          l.topic != r.topic ||
          l.renditions.choices.length != r.renditions.choices.length) {
        return false;
      }
      for (var j = 0; j < l.renditions.choices.length; j++) {
        if (l.renditions.choices[j].url != r.renditions.choices[j].url) {
          return false;
        }
      }
    }
    return true;
  }

  void clear() {
    state = CatalogUpdate.none;
    _prior = null;
  }
}
