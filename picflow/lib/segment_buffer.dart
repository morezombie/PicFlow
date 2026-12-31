part of 'pages.dart';

typedef OpenCapture = Future<bool> Function(Uri, CaptureSegment);

/// The gallery and comic reader share the same atomic boundary. A cancel,
/// navigation away or an incomplete native read never expands a placeholder.
Future<AlbumPage?> readVisiblePage(
    PageKey key, OpenCapture open, Cancellation signal,
    {bool extending = false}) async {
  signal.check();
  final draft = SegmentBuffer(key, extending: extending);
  final detach = signal.listen(draft.close);
  try {
    if (!await open(key.url, draft.stage) || signal.cancelled) return null;
    return draft.finish();
  } finally {
    detach();
    draft.close();
  }
}

/// Staging is scoped to one visible browser. If the user is resuming an
/// existing sequence, its pinned branch is the only allowed destination.
/// Otherwise retain each taught format separately even for virtual lists
/// that remove old rows while the reader scrolls.
class SegmentBuffer {
  final PageKey key;
  final cancel = Cancellation();
  final _ranges = <int, _RangeBuffer>{};
  final _missing = <int, ReadPlan>{};
  int _size = 0;
  final bool extending;
  SegmentBuffer(this.key, {this.extending = false});

  Future<CaptureStep> stage(Uri url, String html, Cancellation request) async {
    cancel.check();
    if (pageIdentity(url) != pageIdentity(key.url)) {
      throw const FormatException('只能追加同一页面的内容');
    }
    final detach = cancel.listen(request.cancel);
    try {
      final page = await projectRendered(
          url, html, _extract(key, onlySelected: extending),
          cancel: request);
      cancel.check();
      final changes = <(_RangeBuffer, AlbumPage, _SegmentDelta)>[];
      var total = _size;
      for (final option in [page, ...page.alternatives]) {
        final selected = option.resolved!;
        final range = _ranges[selected.branch] ?? _RangeBuffer(selected);
        final delta = range.collect(option);
        total += delta.newCount;
        if (total > 30000) {
          throw const FormatException('当前批次已很大，请先完成本次读取。');
        }
        changes.add((range, option, delta));
      }
      return CaptureStep(total, () {
        cancel.check();
        for (final unavailable in page.unavailable) {
          if (!_ranges.containsKey(unavailable.branch)) {
            _missing[unavailable.branch] = unavailable;
          }
        }
        for (final (range, part, delta) in changes) {
          _missing.remove(range.route.branch);
          _ranges[range.route.branch] = range..append(part, delta);
        }
        _size = total;
      });
    } finally {
      detach();
    }
  }

  AlbumPage? finish() {
    if (_ranges.isEmpty) return null;
    final preferred = _ranges[key.plan.branch];
    final first =
        key.plan.root && preferred != null ? preferred : _ranges.values.first;
    return first
        .finish(unavailable: List.unmodifiable(_missing.values), others: [
      for (final range in _ranges.values)
        if (!identical(range, first)) range.finish(),
    ]);
  }

  void close() {
    cancel.cancel();
    _ranges.clear();
    _missing.clear();
  }
}

class _RangeBuffer {
  final ReadPlan route;
  final _rows = _AnchoredEntries();
  final _notes = <Advisory>{Advisory.dynamic};
  late AlbumPage _last;
  _RangeBuffer(this.route);
  _SegmentDelta collect(AlbumPage page) {
    return _rows.collect(page.entries);
  }

  void append(AlbumPage page, _SegmentDelta delta) {
    _rows.apply(delta);
    _notes.addAll(page.notes);
    _last = page;
  }

  AlbumPage finish(
          {List<AlbumPage> others = const [],
          List<ReadPlan> unavailable = const []}) =>
      AlbumPage(_last.url, _last.next, _rows.materialize(),
          directions: _last.directions,
          notes: _notes,
          resolved: route,
          counts: _last.counts,
          inventory: _last.inventory,
          poster: _last.poster,
          unavailable: unavailable,
          alternatives: others);
}

/// Shared by staged snapshots and the final commit into the visible feed.
/// Index old items only when the user explicitly requests a segment merge.
/// Ordinary HTTP page turns stay append-only.
class _AnchoredEntries {
  final _index = <String, _StagedItem>{};
  final _order = LinkedList<_StagedItem>();

  _AnchoredEntries([Iterable<Entry> base = const []]) {
    for (final entry in base) {
      final row = _StagedItem(entry);
      _index[entry.identity] = row;
      _order.add(row);
    }
  }

  List<Entry> materialize() => [for (final row in _order) row.item];

  _SegmentDelta collect(Iterable<Entry> entries) {
    final visited = <String>{};
    var added = 0;
    final sequence = <_StagedItem>[];
    final upgrades = <(_StagedItem, Entry)>[];
    for (final entry in entries) {
      final id = entry.identity;
      if (!visited.add(id)) continue;
      final old = _index[id];
      if (old == null) {
        added++;
        sequence.add(_StagedItem(entry));
      } else {
        sequence.add(old);
        if (old.improves(entry)) {
          final oldSection = old.item.section;
          upgrades.add(
              (old, oldSection == null ? entry : entry.inSection(oldSection)));
        }
      }
    }
    return _SegmentDelta(sequence, added, upgrades);
  }

  void apply(_SegmentDelta delta) {
    for (final (row, entry) in delta.upgrades) {
      row.item = entry;
    }
    if (delta.newCount > 0) {
      // Old entries anchor both the prefix and any missing internal runs.
      // Never move an existing item, even if a carousel duplicates its ends.
      _StagedItem? previous;
      for (var i = 0; i < delta.sequence.length;) {
        final row = delta.sequence[i];
        if (row.list != null) {
          previous = row;
          i++;
          continue;
        }
        final start = i;
        while (i < delta.sequence.length && delta.sequence[i].list == null) {
          i++;
        }
        final next = i < delta.sequence.length ? delta.sequence[i] : null;
        for (var pos = start; pos < i; pos++) {
          final fresh = delta.sequence[pos];
          if (previous != null) {
            previous.insertAfter(fresh);
          } else if (next != null) {
            next.insertBefore(fresh);
          } else {
            // No overlap means there is no evidence for a different order.
            _order.add(fresh);
          }
          previous = fresh;
          _index[fresh.item.identity] = fresh;
        }
      }
    }
  }
}

/// Reconcile one snapshot in linear time. Compute the entire delta before
/// touching the buffers so a rejected batch cannot half-apply its changes.
class _SegmentDelta {
  final List<_StagedItem> sequence;
  final int newCount;
  final List<(_StagedItem, Entry)> upgrades;
  const _SegmentDelta(this.sequence, this.newCount, this.upgrades);
}

final class _StagedItem extends LinkedListEntry<_StagedItem> {
  Entry item;
  _StagedItem(this.item);
  bool improves(Entry next) {
    if (next.kind != item.kind ||
        next.url != item.url ||
        (next is PanelLink) != (item is PanelLink) ||
        next.chapter != item.chapter ||
        next.readerLink != item.readerLink) return false;
    if (item.needsCover != next.needsCover) return item.needsCover;
    if (item.original != null && next.original == null) return false;
    if (item.original == null && next.original != null) return true;
    return next.streams.length > item.streams.length ||
        next.renditions.choices.length > item.renditions.choices.length;
  }
}
