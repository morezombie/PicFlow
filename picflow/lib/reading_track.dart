import 'dart:async';
import 'pages.dart';
import 'storage/reading_journal.dart';
import 'parser.dart';

part 'frame_index.dart';

/// The gallery owns an ordered list of links. The reader expands a link into
/// any number of frames without editing that list, even across page turns.
class ReadingSlot {
  final Entry owner, media;
  final Uri origin;
  final int group;
  final ReadPlan? plan;
  final Uri? continuation;
  const ReadingSlot(this.group, this.owner, this.media, this.origin,
      {this.plan, this.continuation});
  bool get expanded => owner is PanelLink && !identical(owner, media);
  bool get pending => owner is PanelLink && !expanded;
  Uri get target => continuation ?? owner.url;
  PageKey key(ReadPlan fallback) {
    // A pending placeholder may predate a local correction. Use the new
    // table while preserving the branch that started this panel.
    final route = continuation == null
        ? fallback
        : fallback.prefer(plan?.branch ?? fallback.branch).turnPage;
    return (url: target, plan: route);
  }
}

class ReadingTrack {
  final _slots = _FrameIndex();
  final _links = <String>{};
  final _consumed = <String>{};
  final _panels = <int, Set<String>>{};
  int _groups = 0;
  int get length => _slots.length;
  ReadingSlot operator [](int index) => _slots[index];
  int get groups => _groups;
  int unresolved = 0;

  void append(List<Entry> entries, Uri Function(Entry) originOf) {
    for (var i = _groups; i < entries.length; i++) {
      final entry = entries[i];
      if (entry is PanelLink) {
        // A continuation might already have been read before the parent
        // fetched its next grid of thumbnails.
        final id = entry.identity;
        if (!_links.add(id) || _consumed.contains(id)) continue;
        unresolved++;
      }
      _slots.add(ReadingSlot(i, entry, entry, originOf(entry)));
    }
    _groups = entries.length;
  }

  /// A browser segment can insert missing thumbnails ahead of the reader.
  /// Preserve the existing frame runs only for an insertion-only update.
  /// A deletion or a different URL may be a replacement subscription.
  ({ReadingTrack track, int index})? reconcile(
      List<Entry> previous,
      List<Entry> entries,
      Uri Function(Entry) originOf,
      ReadingSlot anchor,
      void Function(ReadingSlot, ReadingSlot) carry) {
    if (entries.length < previous.length || previous.length != groups) {
      return null;
    }
    var i = 0;
    for (final item in entries) {
      if (i < previous.length &&
          item.url == previous[i].url &&
          (item is PanelLink) == (previous[i] is PanelLink)) i++;
    }
    if (i != previous.length) return null;

    final next = ReadingTrack();
    next._links.addAll(_links);
    next._consumed.addAll(_consumed);
    final runs = _slots.runs.iterator;
    var more = runs.moveNext();
    var from = 0, target = 0;
    for (final (group, entry) in entries.indexed) {
      final old = from < previous.length && previous[from].url == entry.url;
      if (!old) {
        if (entry is PanelLink && !next._available(entry.url)) continue;
        if (entry is PanelLink) {
          next._links.add(entry.identity);
          next.unresolved++;
        }
        next._slots.add(ReadingSlot(group, entry, entry, originOf(entry)));
        continue;
      }
      final oldGroup = from++;
      if (!more || runs.current.first.group != oldGroup) continue;
      final frames = <ReadingSlot>[];
      for (final frame in runs.current) {
        final replacement =
            frame.group == group && identical(entry, frame.owner)
                ? frame
                : ReadingSlot(
                    group,
                    entry,
                    frame.expanded ? frame.media : entry,
                    frame.expanded || frame.continuation != null
                        ? frame.origin
                        : originOf(entry),
                    plan: frame.plan,
                    continuation: frame.continuation);
        if (identical(frame, anchor)) target = next.length + frames.length;
        if (replacement.pending) next.unresolved++;
        carry(frame, replacement);
        frames.add(replacement);
      }
      final seen = _panels[oldGroup];
      if (seen != null) next._panels[group] = seen;
      final start = next.length;
      next._slots.add(frames.first);
      if (frames.length > 1) next._slots.expand(start, frames);
      more = runs.moveNext();
    }
    next._groups = entries.length;
    return (track: next, index: target);
  }

  bool canExpand(ReadingSlot slot, AlbumPage page) => page.entries.any((item) =>
      item.kind == Kind.image &&
      _panels[slot.group]?.contains(item.identity) != true);

  bool _available(Uri next) {
    final id = sequenceIdentity(next);
    return !_links.contains(id) && !_consumed.contains(id);
  }

  /// Only when resuming an explicitly chosen panel. Stage continuations
  /// away from the displayed track and abandon the entire seek on a swipe.
  Future<List<AlbumPage>> followMarker(
      AlbumPage first, ReadingPlace place, Cancellation life) async {
    if (first.entries.any(place.shows) || first.next == null) return const [];
    final pagesAhead = <AlbumPage>[];
    final visited = {sequenceIdentity(first.url)};
    final signal = Cancellation();
    final detach = life.listen(signal.cancel);
    final timeout = Timer(const Duration(seconds: 9), signal.cancel);
    try {
      var current = first;
      for (var i = 0; i < 3; i++) {
        final target = current.next;
        final plan = current.resolved?.turnPage;
        if (current.stale ||
            target == null ||
            plan == null ||
            plan.needsVisiblePage ||
            current.notes.contains(Advisory.uncertain) ||
            !_available(target) ||
            !pageAllowed(target, from: current.url) ||
            !visited.add(sequenceIdentity(target))) break;
        final page =
            await pages.load((url: target, plan: plan), cancel: signal);
        signal.check();
        if (page.stale ||
            page.url != target && !visited.add(sequenceIdentity(page.url))) {
          break;
        }
        pagesAhead.add(page);
        if (page.entries.any(place.shows)) return pagesAhead;
        current = page;
      }
    } on Exception {
      life.check();
      // The first page remains usable even if a later page is unavailable.
    } finally {
      detach();
      timeout.cancel();
    }
    return const [];
  }

  /// Only the on-screen placeholder can grow. Late responses can fill the
  /// page cache, but cannot move a reader who has already swiped elsewhere.
  int expand(int index, ReadingSlot placeholder, AlbumPage page) {
    if (!identical(_slots[index], placeholder) || !placeholder.pending) {
      return index;
    }
    final group = placeholder.group, owner = placeholder.owner;
    final seen = _panels[group] ??= <String>{};
    final frames = [
      for (final photo in page.entries)
        if (photo.kind == Kind.image && seen.add(photo.identity))
          ReadingSlot(group, owner, photo, page.url, plan: page.resolved)
    ];
    if (frames.isEmpty) {
      throw FormatException(placeholder.continuation == null
          ? '未找到正文图片。可打开原网页或调整范围。'
          : '这一页没有新图片，已停止翻页。可滑到下一项。');
    }
    _consumed.addAll(
        [sequenceIdentity(placeholder.target), sequenceIdentity(page.url)]);
    final after = index + frames.length;
    unresolved--;
    final next = page.next;
    final route = page.resolved;
    if (next != null &&
        route != null &&
        pageAllowed(next, from: page.url) &&
        _available(next)) {
      // A pending continuation is materialized only when reached. Pin it to
      // the selected branch so a video elsewhere on the page cannot win.
      _links.add(sequenceIdentity(next));
      frames.add(ReadingSlot(group, owner, owner, page.url,
          continuation: next, plan: route.turnPage));
      unresolved++;
    } else {
      _panels.remove(group);
    }
    _slots.expand(index, frames);
    return after;
  }
}
