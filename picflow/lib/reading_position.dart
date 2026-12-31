part of 'read_session.dart';

/// Incremental position lookup. The index is a hint, never permission to
/// jump to a different item when an author inserts or removes pages.
class _ReadingPosition {
  Level? _layer;
  String _key = '';
  String scope(Level level) {
    if (!identical(_layer, level)) {
      _layer = level;
      _key = jsonEncode([
        level.stage.name,
        level.match.toJson(),
        for (final extra in level.also) extra.toJson()
      ]);
    }
    return _key;
  }

  ReadingPlace? _marker;
  List<Entry>? _list;
  int _searched = 0, _found = -1;

  int index(ReadingPlace? marker, FeedSequence list) {
    if (marker == null || list.entries.isEmpty) return -1;
    if (!identical(_marker, marker) ||
        !identical(_list, list.entries) ||
        _searched > list.length) {
      _marker = marker;
      _list = list.entries;
      _searched = 0;
      _found = -1;
    }
    if (_found < 0 &&
        _searched == 0 &&
        marker.hint < list.length &&
        marker.includes(list.entries[marker.hint])) {
      _found = marker.hint;
    }
    while (_found < 0 && _searched < list.length) {
      final candidate = _searched++;
      if (marker.includes(list.entries[candidate])) _found = candidate;
    }
    return _found;
  }
}

enum ResumeOutcome { found, paused, missed, cancelled, error }

extension ReadingPositions on ReadSession {
  bool get locating => phase == ReadingPhase.locating;

  ReadingPlace? get place {
    final level = plan.current;
    if (feed.length == 0 ||
        !const {Stage.chapters, Stage.panels, Stage.pictures}
            .contains(level.stage)) return null;
    return preferences.position(entry, _position.scope(level));
  }

  int get resumeIndex => _position.index(place, feed);

  void readAt(Entry owner, int index, {Entry? image}) {
    if (_closed ||
        index < 0 ||
        index >= feed.length ||
        feed.entries[index].identity != owner.identity) return;
    preferences.locate(entry, owner, index, _position.scope(plan.current),
        image: image);
  }

  bool get canLocate =>
      place != null &&
      resumeIndex < 0 &&
      feed.automatic &&
      !feed.usedStale &&
      !plan.turnPage.needsVisiblePage;

  void stopLocating() {
    if (locating) _active?.cancel.cancel();
  }

  /// Only follow already eligible next links from the selected path. An
  /// interrupted search leaves every complete page available to the reader.
  Future<ResumeOutcome> locate() async {
    if (busy || _closed) return ResumeOutcome.cancelled;
    final marker = place;
    if (marker == null) return ResumeOutcome.missed;
    if (resumeIndex >= 0) return ResumeOutcome.found;
    if (!canLocate) return ResumeOutcome.missed;
    final task = _begin(feed.next!, ReadingPhase.locating);
    var expired = false;
    final limit = Timer(const Duration(seconds: 18), () {
      expired = true;
      task.cancel.cancel();
    });
    try {
      for (var i = 0; i < 8 && canLocate; i++) {
        final step =
            await _advance(task.cancel, allow: (_) => identical(marker, place));
        final page = step.page;
        _progress();
        if (resumeIndex >= 0) return ResumeOutcome.found;
        if (page.stale ||
            page.notes.contains(Advisory.uncertain) ||
            page.notes.contains(Advisory.changed)) break;
      }
      return canLocate ? ResumeOutcome.paused : ResumeOutcome.missed;
    } on Abandoned {
      return expired ? ResumeOutcome.paused : ResumeOutcome.cancelled;
    } catch (e) {
      if (task.cancel.cancelled) {
        return expired ? ResumeOutcome.paused : ResumeOutcome.cancelled;
      }
      _error = e;
      _moreFailed = true;
      return ResumeOutcome.error;
    } finally {
      limit.cancel();
      _finish(task);
    }
  }
}
