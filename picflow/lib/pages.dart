import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'parser.dart';
import 'inline_contents.dart';
import 'engine/workers.dart';

part 'segment_buffer.dart';
part 'preview_handoff.dart';

typedef PageKey = ({Uri url, ReadPlan plan});

class AlbumPage {
  final Uri url;
  final Uri? next;
  final TurnOptions? directions;
  final List<Entry> entries;
  final Set<Advisory> notes;
  final bool stale;
  final ReadPlan? resolved;
  final Entry? poster;
  final List<AlbumPage> alternatives;
  final List<ReadPlan> unavailable;
  final SelectionCounts? counts;
  final Inventory? inventory;
  // One unit for a normal card. Long signed links, extra image sizes,
  // stream menus and alternate branches all contribute to retention.
  int get cost {
    var units = directions?.links.fold<int>(
            0, (n, link) => n + 1 + link.url.toString().length ~/ 512) ??
        0;
    for (final entry in entries) {
      var length = entry.label.length + entry.url.toString().length;
      if (entry.cover != entry.url) length += entry.cover.toString().length;
      length += entry.original?.toString().length ?? 0;
      length += entry.linkedThumbnail?.toString().length ?? 0;
      for (final rendition in entry.renditions.choices) {
        length += rendition.url.toString().length + 64;
      }
      for (final stream in entry.streams) {
        length += stream.url.toString().length + 64;
      }
      units += 1 + length ~/ 512;
    }
    for (final page in alternatives) {
      units += page.cost;
    }
    return units;
  }

  const AlbumPage(this.url, this.next, this.entries,
      {this.directions,
      this.notes = const {},
      this.stale = false,
      this.resolved,
      this.poster,
      this.counts,
      this.inventory,
      this.unavailable = const [],
      this.alternatives = const []});
  AlbumPage asStale() => AlbumPage(url, next, entries,
      notes: notes,
      stale: true,
      counts: counts,
      inventory: inventory,
      resolved: resolved,
      poster: poster,
      unavailable: unavailable,
      alternatives: alternatives);
}

class PageMismatch implements Exception {
  final String message;
  final int depth;
  final bool needsBrowser;
  final SelectionCounts? counts;
  final Inventory? inventory;
  const PageMismatch(this.message, this.depth,
      {this.needsBrowser = false, this.counts, this.inventory});
  @override
  String toString() => '第 ${depth + 1} 层 · $message';
}

AlbumPage buildPage(PageKey key, Source source, {bool onlySelected = false}) {
  if (!pageAllowed(source.url, from: key.url)) {
    throw const FormatException('已停止跨站跳转');
  }
  final resolution =
      const Interpreter().resolve(source, key.plan, onlySelected: onlySelected);
  final stage = resolution.plan.layoutFor(source);
  final result = resolution.content;
  if (result.entries.isEmpty) {
    if (result.notes.contains(Advisory.unrecognized)) {
      throw PageMismatch(Advisory.unrecognized.label, key.plan.cursor,
          counts: result.counts, inventory: source.inventory);
    }
    final embedded = source.embeddedPlayer && stage.stage == Stage.films;
    final dynamicPage = source.interactive || stage.rendered;
    throw PageMismatch(
        embedded
            ? '需要在原网页中打开播放器。'
            : dynamicPage
                ? '需要网页加载后再读取，请打开原网页选取。'
                : '没有找到已选的${stage.stage.label}，可以只重选这一层。',
        key.plan.cursor,
        counts: result.counts,
        inventory: source.inventory,
        needsBrowser: embedded || dynamicPage);
  }
  return AlbumPage(source.url, result.next, result.entries,
      directions: TurnOptions.forPage(source, result),
      notes: result.notes,
      resolved: resolution.plan,
      unavailable: resolution.unavailable,
      poster: source.poster,
      counts: result.counts,
      inventory: source.inventory,
      alternatives: List.unmodifiable([
        for (final other in resolution.others)
          AlbumPage(source.url, other.content.next, other.content.entries,
              directions: TurnOptions.forPage(source, other.content),
              notes: other.content.notes,
              resolved: other.plan,
              counts: other.content.counts,
              inventory: source.inventory,
              poster: source.poster),
      ]));
}

AlbumPage Function(Source) _extract(PageKey key, {bool onlySelected = false}) =>
    (source) => buildPage(key, source, onlySelected: onlySelected);

/// The transport applies cache headers after projection. Return a typed
/// mismatch so a short-lived repair sample can obey the same cache policy.
/// Do not send failed HTML, acquired bytes or an entire study to the UI.
bool _canImprove(AlbumPage page) => page.notes.any(const {
      Advisory.sparse,
      Advisory.linked,
      Advisory.uncertain,
      Advisory.changed
    }.contains);

typedef _PageReading = ({
  AlbumPage? page,
  PageMismatch? mismatch,
  Source? sample
});

_PageReading Function(Source) _view(PageKey key, bool interactive) => (source) {
      final reusable = interactive &&
          source.url == key.url &&
          source.nodes.isNotEmpty &&
          source.nodes.length <= _RepairWindow._budget &&
          !source.truncated &&
          source.surface != Surface.rendered;
      try {
        final page = buildPage(key, source);
        return (
          page: page,
          mismatch: null,
          sample: reusable &&
                  (page.unavailable.isNotEmpty ||
                      _canImprove(page) ||
                      page.alternatives.any(_canImprove))
              ? source
              : null
        );
      } on PageMismatch catch (issue) {
        if (!reusable) rethrow;
        return (page: null, mismatch: issue, sample: source);
      }
    };

class _Reproject implements PageTask<AlbumPage> {
  final ReadPlan plan;
  final Source source;
  const _Reproject(this.plan, this.source);
  @override
  AlbumPage execute() => buildPage((url: source.url, plan: plan), source);
}

/// A one-layer edit may coexist with other previously saved formats.
Future<AlbumPage?> projectRepair(
    Source source, ReadPlan plan, Cancellation life) async {
  if (!source.reusable) return null;
  final task = _Reproject(plan, source);
  final page = source.nodes.length < 160
      ? task.execute()
      : await runPageTask(source.url, Priority.opened, task,
          label: '还原全部读法', cancel: life);
  life.check();
  return source.reusable ? page : null;
}

class _RepairWindow {
  static const _budget = 4200, _limit = 4;
  final _samples = <PageKey, ({Source page, Timer expires})>{};
  int _used = 0;

  Source? forPage(PageKey key) {
    final row = _samples.remove(key);
    if (row == null) return null;
    if (!row.page.reusable) {
      _used -= row.page.nodes.length;
      row.expires.cancel();
      return null;
    }
    _samples[key] = row;
    return row.page;
  }

  void forget([PageKey? key]) {
    if (key == null) {
      for (final row in _samples.values) {
        row.expires.cancel();
      }
      _samples.clear();
      _used = 0;
      return;
    }
    final row = _samples.remove(key);
    if (row == null) return;
    row.expires.cancel();
    _used -= row.page.nodes.length;
  }

  void offer(PageKey key, Source source, CacheHint policy) {
    forget(key);
    final count = source.nodes.length;
    if (policy.noStore || count > _budget) return;
    const ceiling = Duration(seconds: 75);
    final ttl = policy.freshness;
    final duration = ttl == null || ceiling < ttl ? ceiling : ttl;
    if (duration <= Duration.zero) return;
    while (_samples.length >= _limit || _used + count > _budget) {
      forget(_samples.keys.first);
    }
    _used += count;
    _samples[key] = (
      page: source.withExpiry(duration),
      expires: Timer(duration, () => forget(key)),
    );
  }
}

AlbumPage _previewPage(Hop hop, ReadPlan selected) {
  final result = hop.group.result;
  return AlbumPage(hop.url, result.next, result.entries,
      directions: TurnOptions.forPage(hop.page.source, result),
      notes: result.notes,
      resolved: selected,
      counts: result.counts,
      inventory: hop.page.source.inventory,
      poster: hop.page.source.poster);
}

typedef _PageCache = ({
  int cost,
  DateTime expires,
  AlbumPage page,
  CacheHint policy
});

class PageStore {
  final int maxPages, maxEntries;
  final Duration ttl;
  PageStore(
      {this.maxPages = 24,
      this.maxEntries = 6000,
      this.ttl = const Duration(minutes: 4)});
  final _cache = <PageKey, _PageCache>{};
  final _pending = InFlight<(PageKey, bool), AlbumPage>();
  final _writers = <PageKey, Object>{};
  final _repairs = _RepairWindow();
  Source? repairSample(PageKey key) => _repairs.forPage(key);
  int _entries = 0;
  int _epoch = 0;
  static const _grace = Duration(minutes: 30);

  void clear() {
    _repairs.forget();
    _pending.detach();
    documents.detach();
    _cache.clear();
    _writers.clear();
    _entries = 0;
    _epoch++;
  }

  /// Inspecting a cover must not keep its complete gallery hot.
  AlbumPage? inspect(PageKey key) {
    final row = _cache[key];
    if (row == null || !DateTime.now().isBefore(row.expires)) return null;
    return row.page;
  }

  /// A short, explicit bridge for a returning user. Never use the longer
  /// network-error grace period as permission to display an expired page.
  AlbumPage? updating(PageKey key) {
    final row = _cache[key];
    if (row == null ||
        row.policy.noStore ||
        !row.policy.allowStale ||
        row.policy.whileUpdating <= Duration.zero ||
        row.policy.freshness == Duration.zero) return null;
    final now = DateTime.now();
    if (now.isBefore(row.expires) ||
        !now.isBefore(row.expires.add(row.policy.whileUpdating))) return null;
    return row.page;
  }

  AlbumPage? peek(PageKey key) {
    final hit = _cache.remove(key);
    if (hit == null) return null;
    final now = DateTime.now();
    if (now.isAfter(hit.expires.add(_grace))) {
      _entries -= hit.cost;
      return null;
    }
    _cache[key] = hit;
    return now.isBefore(hit.expires) ? hit.page : null;
  }

  void _remember(PageKey key, AlbumPage page, CacheHint policy) {
    final freshness = policy.freshness;
    if (page.stale || page.entries.isEmpty) return;
    _repairs.forget(key);
    _writers.remove(key);
    _entries -= _cache.remove(key)?.cost ?? 0;
    if (policy.noStore || page.entries.length > maxEntries) return;
    final cost = page.cost;
    if (cost > maxEntries) return;
    final duration = freshness == null || ttl < freshness ? ttl : freshness;
    _cache[key] = (
      cost: cost,
      expires: DateTime.now().add(duration),
      page: page,
      policy: policy
    );
    _entries += cost;
    while (_cache.isNotEmpty &&
        (_cache.length > maxPages || _entries > maxEntries)) {
      _entries -= _cache.remove(_cache.keys.first)!.cost;
    }
  }

  Future<AlbumPage> load(PageKey key,
      {bool refresh = false,
      bool unconditional = false,
      Priority priority = Priority.opened,
      Cancellation? cancel}) {
    cancel?.check();
    final fresh = refresh || unconditional ? null : peek(key);
    if (fresh != null) return Future.value(fresh);
    if (clientRoute(key.url)) {
      return Future.error(PageMismatch(
          '这一页需要原网页加载，请点「从原网页读取」。', key.plan.cursor,
          needsBrowser: true));
    }
    return _pending.join((key, unconditional), priority, (signal) async {
      final epoch = _epoch;
      final token = Object();
      _writers[key] = token;
      try {
        final previous = unconditional ? null : _cache[key];
        _repairs.forget(key);
        final response = await documents.transform<_PageReading>(
            key.url, _view(key, priority == Priority.opened),
            priority: priority,
            cancel: signal,
            previous: previous?.policy,
            fallback: previous == null
                ? null
                : (page: previous.page, mismatch: null, sample: null));
        signal.check();
        final current = epoch == _epoch && identical(_writers[key], token);
        final result = response.value;
        if (result.mismatch case final issue?) {
          if (current && result.sample != null) {
            _repairs.offer(key, result.sample!, response.cache);
          }
          throw issue;
        }
        final page = result.page!;
        if (current) {
          _remember(key, page, response.cache);
          if (result.sample case final source?) {
            _repairs.offer(key, source, response.cache);
          }
        }
        return page;
      } on Exception catch (e) {
        // A fresh denial, removal or incompatible layout must invalidate
        // a prior success even if the old freshness interval is still open.
        final reason = Evidence.of(e);
        if ((e is PageMismatch ||
                reason == Evidence.missing ||
                reason == Evidence.redirected ||
                reason == Evidence.denied ||
                reason == Evidence.challenge) &&
            epoch == _epoch &&
            identical(_writers[key], token)) {
          _entries -= _cache.remove(key)?.cost ?? 0;
        }
        final transient = e is SiteCooldown ||
            e is SocketException ||
            e is TimeoutException ||
            e is HttpException &&
                (e.message.startsWith('HTTP 5') || e.message == 'HTTP 429');
        final old = _cache[key];
        if (unconditional ||
            !transient ||
            old == null ||
            !old.policy.allowStale ||
            old.policy.freshness == Duration.zero ||
            DateTime.now().isAfter(old.expires.add(_grace))) rethrow;
        return old.page.asStale();
      } finally {
        if (identical(_writers[key], token)) _writers.remove(key);
      }
    }, cancel: cancel);
  }

  /// Keep only the output of the exact selected plan, never a DOM or a
  /// competing proposal. Insert the landing page last so it survives eviction.
  void rememberPreview(Journey journey, {ReadPlan? program}) {
    final plan = program ?? journey.compile();
    if (!plan.paths.first.same(journey.branch)) return;
    for (final (depth, hop) in journey.hops.indexed.toList().reversed) {
      if (hop.page.source.surface == Surface.rendered ||
          !hop.page.cacheable ||
          !hop.page.source.reusable) continue;
      final key = (url: hop.url, plan: plan.at(depth));
      // Do not suppress the other learned readings on a multi-format page.
      if (key.plan.alternatives(hop.url).skip(1).isNotEmpty) continue;
      final remaining = hop.page.source.expires?.difference(DateTime.now());
      if (remaining != null && remaining <= Duration.zero) continue;
      final page = _previewPage(hop, key.plan);
      _remember(key, page, CacheHint(freshness: remaining, allowStale: false));
    }
  }
}

final pages = PageStore();

enum StopReason {
  complete('本次已加载到结尾'),
  visible('下一页需要在原网页中读取'),
  chosen('已指定下一页'),
  changed('此页与上次选取的内容有差异，已暂停自动翻页'),
  stale('此页来自之前的缓存，已暂停自动翻页'),
  repeated('已遇到读过的页面，停止自动翻页'),
  filtered('这一页没有符合关键词的新作品，可以继续翻页'),
  unchanged('连续两页没有新内容，可以手动继续'),
  uncertain('未确定下一页，点调整范围设置翻页'),
  dynamic('网页可能还有动态内容，可从原网页继续读取'),
  size('单页内容过大，请选择更小的栏目或从原页读取');

  final String label;
  const StopReason(this.label);
}

class FeedSequence {
  InlineContents contents = InlineContents();
  final _origins = <Uri, Uri>{};
  final _visited = <String>{};
  final _identities = <String>{};
  List<Entry> _all = [];
  List<Entry>? _matching;
  List<Entry> get entries => _matching ?? _all;
  List<Entry> get unfiltered => _all;
  TitleRule titles = const TitleRule.none();
  int get hidden => _all.length - length;
  void setTitles(TitleRule rule) {
    titles = rule;
    _matching = rule.empty
        ? null
        : _all.where((item) => rule.accepts(item.label)).toList();
    if (stop == StopReason.filtered && rule.empty) stop = null;
  }

  final notes = <Advisory>{};
  int _overlap = 0;
  bool _worksOnly = true;
  bool _noCovers = true;
  bool get worksOnly => length > 0 && _worksOnly;
  bool get noCovers => length > 0 && _noCovers;
  bool startsWithSinglePanel = false;
  Uri? next;
  StopReason? stop;
  TurnOptions? _directions;
  TurnOptions? get directions {
    final choices = _directions;
    if (choices == null ||
        stop != StopReason.uncertain &&
            stop != StopReason.chosen &&
            stop != StopReason.visible) return null;
    return choices;
  }

  bool chooseNext(TurnOptions options, PageLink link, ReadPlan plan) {
    if (!identical(options, directions) ||
        lastPage != options.page ||
        !options.permits(link) ||
        hasVisited(link.url)) return false;
    next = link.url;
    stop = plan.current.visibleLater || clientRoute(link.url)
        ? StopReason.visible
        : StopReason.chosen;
    notes.remove(Advisory.navigation);
    notes.remove(Advisory.endUnknown);
    return true;
  }

  int pagesRead = 0;
  bool usedStale = false;
  SelectionCounts? counts;
  Inventory? inventory;
  int received = 0;
  int get duplicates => received - _all.length;
  Uri? lastPage;
  Uri? _firstPage;
  bool following(Uri source) => _firstPage != null && _firstPage != source;
  bool get automatic => next != null && stop == null;
  Uri originOf(Entry item) => _origins[item.url]!;
  int get length => entries.length;
  bool includes(Entry item) => _identities.contains(item.identity);
  bool hasVisited(Uri url) => _visited.contains(sequenceIdentity(url));

  int append(
      Uri requested, AlbumPage page, List<Entry> Function(List<Entry>) arrange,
      {bool segment = false, bool preserveOrder = false}) {
    if (_visited.isEmpty) {
      final saved = page.resolved;
      if (saved != null && saved.levels[saved.cursor].stage == Stage.works) {
        setTitles(saved.levels[saved.cursor].titles);
      }
      startsWithSinglePanel = page.entries.length == 1 &&
          page.entries.single.kind == Kind.image &&
          page.next != null;
    }
    final duplicate = hasVisited(page.url);
    if (!duplicate) pagesRead++;
    _firstPage ??= page.url;
    lastPage = page.url;
    _directions = page.stale ? null : page.directions;
    counts = page.counts;
    inventory = page.inventory;
    received += page.entries.length;
    usedStale |= page.stale;
    final previousNext = next;
    _visited.addAll([sequenceIdentity(requested), sequenceIdentity(page.url)]);
    final fresh = <Entry>[];
    for (final item in page.entries) {
      if (!_identities.add(item.identity)) continue;
      _worksOnly &=
          item.kind == Kind.album && !item.chapter && item is! PanelLink;
      _noCovers &= item.needsCover;
      _origins[item.url] = page.url;
      fresh.add(item);
    }
    final previous = length;
    if (segment &&
        duplicate &&
        _all.isNotEmpty &&
        !preserveOrder &&
        fresh.length < page.entries.length) {
      final rows = _AnchoredEntries(_all);
      final delta = rows.collect(page.entries);
      if (delta.newCount > 0 || delta.upgrades.isNotEmpty) {
        rows.apply(delta);
        _all = rows.materialize();
        setTitles(titles);
        contents = InlineContents()..append(_all);
        if (_noCovers &&
            delta.upgrades.any((change) => !change.$2.needsCover)) {
          _noCovers = false;
        }
      }
    } else {
      final ordered = arrange(fresh);
      _all.addAll(ordered);
      _matching?.addAll(ordered.where((item) => titles.accepts(item.label)));
      contents.append(ordered);
    }
    notes.addAll(page.notes);
    _overlap = fresh.isEmpty && !segment ? _overlap + 1 : 0;
    next = page.next ?? (segment && duplicate ? previousNext : null);
    stop = null;
    if (duplicate && !segment || next != null && hasVisited(next!)) {
      next = null;
      stop = StopReason.repeated;
    } else if (next == null) {
      stop = page.notes.contains(Advisory.limited)
          ? StopReason.size
          : page.notes.contains(Advisory.navigation) ||
                  page.notes.contains(Advisory.endUnknown)
              ? StopReason.uncertain
              : page.notes.contains(Advisory.dynamic)
                  ? StopReason.dynamic
                  : StopReason.complete;
    } else if (page.resolved?.current.visibleLater == true ||
        clientRoute(next!)) {
      stop = StopReason.visible;
    } else if (page.notes.contains(Advisory.limited)) {
      stop = StopReason.size;
    } else if (page.stale) {
      stop = StopReason.stale;
    } else if (page.notes.contains(Advisory.uncertain)) {
      stop = StopReason.changed;
    } else if (_overlap >= 2) {
      stop = StopReason.unchanged;
    }
    if (stop == null &&
        previous == length &&
        fresh.isNotEmpty &&
        !titles.empty) {
      stop = StopReason.filtered;
    }
    return length - previous;
  }
}
