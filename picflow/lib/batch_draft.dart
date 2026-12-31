part of 'batch_planner.dart';

/// One in-memory draft per open directory. The picker owns it, never the
/// home screen. Rows are keyed by the exact requested address; changing a
/// selection cannot transfer a manual decision to another directory.
class BatchDraft {
  final _rows = <String, _Decision>{};
  final _blocked = <String>{};
  final _pending = <String, ReadPlan>{};
  final _pendingFrom = <String, String>{};
  bool _autoSelect = true;
  bool _paused = false;
  int _revision = 0;
  ReadingGoal? _goal;

  bool get paused => _paused;
  int available(Iterable<String> keys) => keys.where(_rows.containsKey).length;

  int _restore(BatchPlanner next) {
    if (_goal != next.goal) {
      clear();
      _goal = next.goal;
    }
    next._selectNew = _autoSelect;
    final wanted = next.keys.toSet();
    for (final key in next.keys) {
      final origin = Uri.parse(key).origin;
      if (_blocked.contains(origin)) next._queue.paused.add(origin);
      final row = _rows[key];
      if (row == null) {
        final example = _pendingFrom[key];
        final plan = _pending[key];
        if (example != null && wanted.contains(example) && plan != null) {
          next._instructions[key] = plan;
          next._instructor[key] = example;
        }
        continue;
      }
      next._summaries[key] = row.summary;
      next._index.put(key, row.bucket);
      if (row.retry) next._index._retry.add(key);
      if (row.uncertain) next._uncertain.add(key);
      if (row.item case final item?) {
        next._results[key] = item;
        if (row.selected) next._selected.add(key);
        if (row.guided) next._guided.add(key);
      }
    }
    return ++_revision;
  }

  void _capture(BatchPlanner source, int ticket) {
    if (ticket != _revision) return;
    _autoSelect = source._selectNew;
    _paused = source.stopped;
    _blocked.addAll(source._queue.paused);
    // Keep only the most recent set. An explicitly removed directory can
    // never be silently added back by restoring a checkbox.
    _rows.clear();
    _pending
      ..clear()
      ..addAll(source._instructions);
    _pendingFrom
      ..clear()
      ..addAll(source._instructor);
    for (final pair in source._summaries.entries) {
      final key = pair.key;
      final bucket = source._index._state[key];
      if (bucket == null) continue;
      _rows[key] = (
        bucket: bucket,
        summary: pair.value,
        item: source._results[key],
        retry: source._index._retry.contains(key),
        uncertain: source._uncertain.contains(key),
        guided: source._guided.contains(key),
        selected: source._selected.contains(key),
      );
    }
  }

  void clear() {
    _revision++;
    _rows.clear();
    _blocked.clear();
    _pending.clear();
    _pendingFrom.clear();
    _autoSelect = true;
    _paused = false;
  }
}

typedef _Decision = ({
  BatchFilter bucket,
  String summary,
  BatchItem? item,
  bool retry,
  bool uncertain,
  bool guided,
  bool selected,
});
