import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'library.dart';
import 'pages.dart';
import 'parser.dart';

part 'reading_position.dart';
part 'directory_scan.dart';
part 'catalog_refresh.dart';

enum ReadingPhase { ready, loading, refreshing, paging, collecting, locating }

enum LoadOutcome { delivered, stale, preserved, failed, cancelled, ignored }

class _Request {
  final Uri target;
  final ReadingPhase phase;
  final cancel = Cancellation();
  _Request(this.target, this.phase);
}

/// Owns both the cursor and the accumulated result. Views can open a child or
/// request a continuation, but never choose a branch for the next page.
class ReadSession extends ChangeNotifier {
  final _position = _ReadingPosition();
  final _catalog = _CatalogRefresh();
  CatalogUpdate get catalogUpdate => _catalog.state;
  void _progress() => notifyListeners();
  final PageStore store;
  final Library preferences;
  final Uri entry;
  final bool detail;
  final ValueChanged<ReadReport>? report;
  ReadPlan _plan;
  ReadPlan get plan => _plan;
  FeedSequence _feed = FeedSequence();
  FeedSequence get feed => _feed;
  // One page may satisfy more than one explicitly taught reading. Keep
  // independent page cursors so turning an album cannot advance its films.
  List<AlbumPage> _formats = const [];
  List<AlbumPage> get formats => _formats;
  List<ReadPlan> _unavailable = const [];
  List<ReadPlan> get unavailable => _unavailable;
  ReadPlan? _missingPreferred;
  ReadPlan? get missingPreferred => _missingPreferred;
  ReadPlan? _loadedBy;
  PageKey get firstRequest => (url: entry, plan: _loadedBy ?? _plan);
  final _held = <int, FeedSequence>{};
  int? _preferred;
  final _counts = Expando<int>();
  int count(AlbumPage option) {
    final held = _held[option.resolved?.branch];
    if (held != null) return held.length;
    final rule = option.resolved?.current.titles;
    if (rule == null || rule.empty) return option.entries.length;
    return _counts[option] ??=
        option.entries.where((e) => rule.accepts(e.label)).length;
  }

  void choose(AlbumPage option) {
    final plan = option.resolved;
    if (busy ||
        _closed ||
        plan == null ||
        !_formats.contains(option) ||
        plan == _plan) return;
    stopSeeking();
    _preferred = plan.branch;
    _plan = plan;
    _feed = _held.putIfAbsent(
        plan.branch, () => FeedSequence()..append(entry, option, _arrange));
    _error = null;
    _moreFailed = false;
    notifyListeners();
  }

  void _publish(AlbumPage first, ReadPlan plan, FeedSequence sequence) {
    final requested = _missingPreferred ?? _plan;
    _loadedBy = requested;
    _unavailable = first.unavailable;
    _missingPreferred =
        _unavailable.where((p) => p.branch == requested.branch).firstOrNull;
    _plan = plan;
    _feed = sequence;
    _held.clear();
    _formats = first.alternatives.isEmpty
        ? const []
        : List.unmodifiable([first, ...first.alternatives]);
    if (_formats.isNotEmpty) _held[plan.branch] = sequence;
    if (_preferred != plan.branch) _preferred = null;
  }

  _Request? _active;
  bool _closed = false;
  Object? _error;
  Object? get error => _error;
  bool _moreFailed = false;
  bool get moreFailed => _moreFailed;
  ReadingPhase get phase => _active?.phase ?? ReadingPhase.ready;
  bool get busy => _active != null;
  bool get fetching => busy && phase != ReadingPhase.collecting;
  bool get appending => phase == ReadingPhase.paging;

  Entry? get entrance {
    if (busy ||
        error != null ||
        !_plan.current.autoEnter ||
        !_plan.current.entrance ||
        _formats.isNotEmpty ||
        _unavailable.isNotEmpty ||
        _feed.length != 1 ||
        _feed.pagesRead != 1 ||
        _feed.next != null ||
        _feed.notes.isNotEmpty ||
        _plan.child.needsVisiblePage) return null;
    final item = _feed.entries.single;
    return item.readerLink &&
            item.kind == Kind.album &&
            !item.chapter &&
            item is! PanelLink &&
            !clientRoute(item.url) &&
            pageAllowed(item.url, from: entry)
        ? item
        : null;
  }

  ReadSession(
    this.entry,
    this._plan, {
    required this.detail,
    required this.store,
    required this.preferences,
    this.report,
  });

  PageKey _key(Uri target, {bool paging = false}) =>
      (url: target, plan: paging ? _plan.turnPage : _missingPreferred ?? _plan);

  ReadPlan routeFor(Entry item) {
    if (item.kind == Kind.album) return plan.child;
    return feed.following(feed.originOf(item)) ? plan.turnPage : plan;
  }

  bool canShuffle(List<Entry> items, {ReadPlan? using}) =>
      preferences.random &&
      !detail &&
      (using ?? _plan).current.stage == Stage.works &&
      items.isNotEmpty &&
      items.every((item) =>
          item.kind == Kind.album && !item.chapter && item is! PanelLink);

  List<Entry> _arrange(List<Entry> items) =>
      canShuffle(items) ? preferences.order(items) : items;

  bool get shuffleAvailable =>
      preferences.random &&
      !detail &&
      plan.current.stage == Stage.works &&
      feed.worksOnly;
  FeedSequence? _counted;
  int _history = -1, _count = 0, _unseen = 0;
  int get unread {
    if (_counted != feed || _history != preferences.historyRevision) {
      _history = preferences.historyRevision;
      _counted = feed;
      _count = _unseen = 0;
    }
    while (_count < feed.length) {
      if (!preferences.seen(feed.entries[_count++])) _unseen++;
    }
    return _unseen;
  }

  void shuffle() {
    final items = feed.entries;
    if (busy || items.length < 2 || !shuffleAvailable) return;
    stopSeeking();
    final next = preferences.order(items);
    if (next.first == items.first &&
        preferences.seen(next.first) == preferences.seen(next[1])) {
      next.insert(1, next.removeAt(0));
    }
    items
      ..clear()
      ..addAll(next);
    notifyListeners();
  }

  void _replace(AlbumPage page) {
    final plan = page.resolved ?? _plan;
    _publish(
        page,
        plan,
        FeedSequence()
          ..append(
              entry,
              page,
              (items) => canShuffle(items, using: plan)
                  ? preferences.order(items)
                  : items));
  }

  bool restore({EditorPreview? preview}) {
    if (busy || _closed) return false;
    final rendered = preview?.lookup(_key(entry));
    final page = rendered ?? store.peek(_key(entry));
    if (page == null) return false;
    _replace(page);
    return true;
  }

  bool applyCatalog() {
    if (_closed || busy || _catalog.state != CatalogUpdate.available) {
      return false;
    }
    final current = store.peek(_key(entry));
    if (current == null) return false;
    stopSeeking();
    _catalog.clear();
    _replace(current);
    _error = null;
    _moreFailed = false;
    notifyListeners();
    return true;
  }

  /// A descendant repair updates the shared program only. A local repair
  /// invalidates this list; never interpret old entries using new rules.
  void revise(ReadPlan next, {bool local = false, AlbumPage? preview}) {
    if (_closed) return;
    _abort();
    _catalog.clear();
    if (!local) {
      _remap(next, sameIndices: false);
    } else {
      _plan = next;
      _held.clear();
      _formats = const [];
      _unavailable = const [];
      _missingPreferred = null;
      _loadedBy = null;
      _preferred = null;
      _feed = FeedSequence();
      _error = null;
      _moreFailed = false;
      if (preview != null) {
        _replace(preview.resolved == next
            ? preview
            : AlbumPage(preview.url, preview.next, preview.entries,
                resolved: next,
                directions: preview.directions,
                notes: preview.notes,
                counts: preview.counts,
                inventory: preview.inventory,
                poster: preview.poster));
      }
    }
    notifyListeners();
  }

  void changeTitles(ReadPlan revised) {
    if (_closed || busy || revised.current.stage != Stage.works) return;
    stopSeeking();
    _catalog.clear();
    _remap(revised, sameIndices: true);
    feed.setTitles(revised.current.titles);
    _counted = null;
    notifyListeners();
  }

  bool chooseDirection(TurnOptions options, PageLink link) {
    if (_closed || busy || !feed.chooseNext(options, link, plan)) return false;
    holdOrder();
    stopSeeking();
    _error = null;
    _moreFailed = false;
    notifyListeners();
    return true;
  }

  void applyDirection(ReadPlan expected, ReadPlan changed) {
    if (_closed || expected != plan) return;
    _abort();
    _catalog.clear();
    _remap(changed, sameIndices: true);
    notifyListeners();
  }

  void resumeWith(Uri target, ReadPlan nextPlan, AlbumPage sample) {
    if (_closed ||
        feed.next != target ||
        busy ||
        nextPlan.current.stage != plan.current.stage) return;
    stopSeeking();
    _remap(nextPlan, sameIndices: true);
    _error = null;
    _moreFailed = false;
    feed.append(target, sample, _arrange);
    notifyListeners();
  }

  /// A splice below this page can renumber siblings. Preserve the visible
  /// cursor and each held list only if its complete parent prefix survived.
  void _remap(ReadPlan next, {required bool sameIndices}) {
    final alternatives = <AlbumPage>[];
    final held = <int, FeedSequence>{};
    for (final option in _formats) {
      final route = option.resolved;
      if (route == null) continue;
      final id = route.branch == _plan.branch
          ? next.branch
          : sameIndices
              ? route.branch
              : next.paths.indexWhere((path) =>
                  path.agrees(route.paths[route.branch], route.cursor + 1));
      if (id < 0 || alternatives.any((value) => value.resolved?.branch == id)) {
        continue;
      }
      alternatives.add(AlbumPage(option.url, option.next, option.entries,
          resolved: next.prefer(id),
          directions: option.directions,
          notes: option.notes,
          stale: option.stale,
          poster: option.poster,
          counts: option.counts,
          inventory: option.inventory));
      final old = _held[route.branch];
      if (old != null) held[id] = old;
    }
    final missing = _missingPreferred;
    ReadPlan? remap(ReadPlan old) {
      final id = sameIndices
          ? old.branch
          : next.paths.indexWhere(
              (path) => path.agrees(old.paths[old.branch], old.cursor + 1));
      return id >= 0 && id < next.paths.length ? next.prefer(id) : null;
    }

    _unavailable = _unavailable.map(remap).whereType<ReadPlan>().toList();
    _missingPreferred = missing == null ? null : remap(missing);
    _loadedBy = null;
    _plan = next;
    _held
      ..clear()
      ..addAll(held);
    _formats =
        alternatives.length < 2 ? const [] : List.unmodifiable(alternatives);
    _preferred = _formats.isEmpty ? null : next.branch;
  }

  _Request _begin(Uri url, ReadingPhase phase) {
    stopSeeking();
    final task = _Request(url, phase);
    _active = task;
    if (phase != ReadingPhase.collecting) {
      _error = null;
      _moreFailed = false;
    }
    notifyListeners();
    return task;
  }

  void _finish(_Request task) {
    if (!identical(_active, task)) return;
    _active = null;
    notifyListeners();
  }

  void _abort() {
    stopSeeking();
    final task = _active;
    _active = null;
    task?.cancel.cancel();
  }

  Future<LoadOutcome> load({bool more = false, bool refresh = false}) async {
    if (_closed || busy || more && feed.next == null) {
      return LoadOutcome.ignored;
    }
    if (!more && !detail && !refresh && feed.pagesRead == 0) {
      final starting = _catalog.begin(store, _key(entry));
      if (starting != null) _replace(starting);
    }
    final task = _begin(
        more ? feed.next! : entry,
        more
            ? ReadingPhase.paging
            : feed.length > 0
                ? ReadingPhase.refreshing
                : ReadingPhase.loading);
    try {
      final stale = more ? await _extend(task) : await _first(task, refresh);
      task.cancel.check();
      if (stale) {
        report?.call(ReadReport.now(Evidence.stale, depth: _plan.cursor));
      }
      return stale ? LoadOutcome.stale : LoadOutcome.delivered;
    } on Abandoned {
      return LoadOutcome.cancelled;
    } catch (e) {
      if (task.cancel.cancelled) return LoadOutcome.cancelled;
      if (!more &&
          (_catalog.active || _catalog.state == CatalogUpdate.offline)) {
        // Transient errors with a permitted fallback were already handled
        // by PageStore. An incompatible result must retire the preview.
        _catalog.clear();
        _feed = FeedSequence();
        _loadedBy = null;
      }
      _error = e;
      _moreFailed = more;
      if (!more && feed.pagesRead > 0) return LoadOutcome.preserved;
      if (!more) {
        final reason = e is PageMismatch
            ? (e.needsBrowser ? Evidence.browser : Evidence.changed)
            : Evidence.of(e);
        report?.call(ReadReport.now(reason, depth: _plan.cursor));
      }
      return LoadOutcome.failed;
    } finally {
      _finish(task);
    }
  }

  Future<bool> _first(_Request task, bool refresh) async {
    final first = await store.load(_key(task.target),
        refresh: refresh, cancel: task.cancel);
    task.cancel.check();
    if (_catalog.retain(first, touched: _touched)) {
      if (first.stale) {
        feed.usedStale = true;
        if (feed.next != null && feed.stop == null) {
          feed.stop = StopReason.stale;
        }
      }
      return first.stale;
    }
    final page = first.alternatives
            .where((a) => a.resolved?.branch == _preferred)
            .firstOrNull ??
        first;
    final selected = page.resolved ?? _plan;
    final staged = FeedSequence();
    staged.append(
        entry,
        page,
        (items) => canShuffle(items, using: selected)
            ? preferences.order(items)
            : items);
    _publish(first, selected, staged);
    return first.stale || page.stale;
  }

  Cancellation? _search;
  bool get seeking => _search != null;
  bool _touched = false;
  void holdOrder() {
    _touched = true;
  }

  void stopSeeking() {
    final request = _search;
    _search = null;
    request?.cancel();
  }

  /// Only from a newly opened works list, after its first frame. A manual
  /// request takes precedence. Never hold the entry page behind speculative
  /// requests, nor reorder a list the reader has touched.
  Future<void> seekUnseen() async {
    if (_closed ||
        busy ||
        seeking ||
        _touched ||
        !shuffleAvailable ||
        !feed.automatic ||
        feed.usedStale ||
        feed.pagesRead != 1 ||
        unread > 0 ||
        plan.turnPage.needsVisiblePage) return;
    final signal = Cancellation();
    _search = signal;
    final limit = Timer(const Duration(seconds: 10), signal.cancel);
    notifyListeners();
    try {
      while (!signal.cancelled &&
          feed.automatic &&
          feed.pagesRead < 4 &&
          unread == 0 &&
          shuffleAvailable) {
        await _advance(signal,
            priority: Priority.speculative,
            allow: (page) => !page.stale && canShuffle(page.entries));
        if (unread > 0 && !_touched) {
          final order = preferences.order(feed.entries);
          feed.entries
            ..clear()
            ..addAll(order);
        }
        notifyListeners();
      }
    } on Exception {
      // Keep the failed continuation for a manual retry at normal priority.
    } finally {
      limit.cancel();
      if (identical(_search, signal)) {
        _search = null;
        if (!_closed) notifyListeners();
      }
    }
  }

  /// Every network continuation goes through this single commit point.
  /// A completed request belongs to the exact list, plan and cursor that
  /// issued it, even when a prior screen is still mounted underneath.
  Future<({int added, AlbumPage page})> _advance(
    Cancellation cancel, {
    Priority priority = Priority.opened,
    bool Function(AlbumPage)? allow,
  }) async {
    cancel.check();
    final source = feed;
    final recipe = plan;
    final url = source.next;
    if (_closed || url == null) throw const Abandoned();
    final key = _key(url, paging: true);
    final page = await store.load(key, cancel: cancel, priority: priority);
    cancel.check();
    if (_closed ||
        !identical(source, feed) ||
        !identical(recipe, plan) ||
        source.next != url ||
        allow != null && !allow(page)) throw const Abandoned();
    final added = source.append(url, page, _arrange);
    return (added: added, page: page);
  }

  Future<bool> _extend(_Request task) async {
    final manual = feed.stop == StopReason.chosen;
    while (true) {
      final result = await _advance(task.cancel);
      if (manual && result.added == 0 && feed.automatic) {
        feed.stop = StopReason.unchanged;
      }
      if (manual || result.added > 0 || result.page.stale || !feed.automatic) {
        return result.page.stale;
      }
    }
  }

  Future<({int total, int added, int hidden, bool updated})?> collect(
      Uri target, OpenCapture open) async {
    if (_closed || busy) return null;
    // Lock the active list when appending the first page of a mixed root.
    // Pinning turnPage here would instead select its *continuation* layout.
    final extending = feed.pagesRead > 0;
    final key = extending
        ? (url: target, plan: feed.following(target) ? _plan.turnPage : _plan)
        : _key(target);
    final task = _begin(target, ReadingPhase.collecting);
    try {
      final page =
          await readVisiblePage(key, open, task.cancel, extending: extending);
      if (page == null) return null;
      final initial = feed.pagesRead == 0;
      final oldItems = feed.entries;
      final originalCount = feed.unfiltered.length;
      final hidden = feed.hidden;
      if (initial) {
        _replace(page);
      } else {
        feed.append(target, page, (items) => items,
            segment: true, preserveOrder: shuffleAvailable);
      }
      final changed = !identical(oldItems, feed.entries);
      if (changed) _counted = null;
      // Rendered content is private to the open view. Never promote a
      // browser snapshot into the shared HTTP response cache.
      _error = null;
      _moreFailed = false;
      return (
        total: feed.length,
        added: feed.unfiltered.length - originalCount,
        hidden: feed.hidden - hidden,
        updated: changed,
      );
    } finally {
      _finish(task);
    }
  }

  @override
  void dispose() {
    _closed = true;
    _catalog.clear();
    _abort();
    super.dispose();
  }
}
