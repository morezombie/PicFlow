part of 'editor.dart';

/// Only projected items are retained. The first proposal and every
/// subsequent occurrence ID stay in their original, separate documents.
class _StudyWindow {
  final FeedSequence feed = FeedSequence();
  final StudyCursor cursor;
  DateTime? expiry;
  final bool reusable;
  Cancellation? job;
  Object? issue;
  String? status;
  bool _equivalent = false;
  _StudyWindow(Journey route, ReadSource? reader)
      : cursor = StudyCursor(route, reader: reader),
        expiry = route.page.source.expires,
        reusable = route.page.cacheable &&
            route.page.source.surface != Surface.rendered {
    final page = route.page.source;
    final group = route.choice!;
    feed.setTitles(group.level.titles);
    feed.append(
        page.url,
        AlbumPage(page.url, group.result.next, group.result.entries,
            notes: group.result.notes),
        _preserve);
  }
  static List<Entry> _preserve(List<Entry> items) => items;
  bool get retain =>
      reusable && (expiry == null || DateTime.now().isBefore(expiry!));

  void stop() {
    cursor.forget();
    job?.cancel();
    job = null;
  }

  void _append(StudyPortion part) {
    _equivalent = part.notes.contains(Advisory.equivalent);
    final deadline = part.expires;
    if (deadline != null && (expiry == null || deadline.isBefore(expiry!))) {
      expiry = deadline;
    }
    if (!feed.hasVisited(part.url)) {
      feed.append(
          part.requested,
          AlbumPage(part.url, part.next, part.entries, notes: part.notes),
          _preserve);
    } else {
      feed.next = null;
      feed.stop = StopReason.repeated;
    }
  }

  void _describe(int previous) {
    final count = feed.length - previous;
    status = [
      if (count > 0) '新增 $count 项' else '没有新项目',
      if (_equivalent) Advisory.equivalent.label,
      if (feed.duplicates > 0) '共去重 ${feed.duplicates} 项',
      if (feed.hidden > 0) '关键词隐藏 ${feed.hidden} 项',
      if (feed.stop case final reason?) reason.label,
    ].join(' · ');
  }

  void adopt(FollowingChoice choice) {
    final previous = feed.length;
    _append(cursor.adopt(choice));
    issue = null;
    _describe(previous);
  }

  Future<void> more(DirectorySeed? examples, {bool cachedOnly = false}) async {
    if (job != null || feed.next == null) return;
    final cancel = Cancellation();
    job = cancel;
    issue = null;
    final previous = feed.length;
    try {
      do {
        final next = feed.next!;
        final cached = examples?.snapshot(next);
        if (cachedOnly && cached == null) break;
        final part = await cursor.advance(next, cancel, snapshot: cached);
        cancel.check();
        _append(part);
      } while (cachedOnly && feed.next != null);
      _describe(previous);
    } on Abandoned {
      return;
    } catch (e) {
      if (!cancel.cancelled) issue = e;
    } finally {
      if (identical(job, cancel)) job = null;
    }
  }
}

class _StudyWindows {
  final _items = <Proposal, _StudyWindow>{};
  _StudyWindow? operator [](Proposal? selection) => _items[selection];
  void leave(Proposal? current) {
    var stored = 0;
    final remove = <Proposal>[];
    for (final group in _items.keys.toList().reversed) {
      final window = _items[group]!;
      if (identical(group, current)) continue;
      window.stop();
      if (!window.retain || stored + window.feed.unfiltered.length > 4500) {
        remove.add(group);
      } else {
        stored += window.feed.unfiltered.length;
      }
    }
    for (final key in remove) {
      _items.remove(key);
    }
  }

  void trim(Proposal? current) {
    _items.removeWhere((group, window) {
      if (identical(group, current) || window.job != null) return false;
      window.stop();
      return true;
    });
  }

  _StudyWindow forRoute(Journey route, ReadSource? reader) {
    final group = route.choice!;
    final window = _items.remove(group) ?? _StudyWindow(route, reader);
    _items[group] = window;
    leave(group);
    return window;
  }

  void adopt(Journey route, ReadSource? reader, FollowingChoice choice) {
    final initial = choice.request.number == 2;
    final current =
        initial ? _StudyWindow(route, reader) : _items[route.choice];
    if (current == null || current.job != null) {
      throw const FormatException('页面已更新，请重新选择。');
    }
    current.adopt(choice);
    if (!initial) _items.remove(route.choice);
    _items[choice.result] = current;
    leave(choice.result);
  }

  void close() {
    for (final item in _items.values) {
      item.stop();
    }
    _items.clear();
  }
}

class _MarkedItems {
  final Set<String> selected;
  List<Entry> items = <Entry>[];
  bool only = false;
  List<Entry>? _last;
  int seen = 0;
  _MarkedItems(this.selected);
  void release() {
    items = [];
    _last = null;
    seen = 0;
  }

  void append(List<Entry> page) {
    if (!identical(_last, page)) {
      items = <Entry>[];
      _last = page;
      seen = 0;
    }
    for (; seen < page.length; seen++) {
      final item = page[seen];
      if (selected.contains(item.identity)) items.add(item);
    }
  }
}
