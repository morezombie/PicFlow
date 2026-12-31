part of 'batch_planner.dart';

enum BatchFilter {
  all('全部'),
  ready('已识别'),
  original('原站直读'),
  manual('需手选'),
  failed('未读取'),
  guided('按示例'),
  selected('已选');

  final String label;
  const BatchFilter(this.label);
}

typedef BatchVisible = ({List<String> keys, bool some, bool all});

/// Keep a single appendable projection for the visible search. A background
/// completion need only consider its own key. The unfiltered list uses the
/// planner's original order and counters directly.
class _BatchWindow {
  final BatchFilter type;
  final String query;
  final keys = <String>[];
  int ready = 0, checked = 0;
  _BatchWindow(this.type, this.query);

  bool accepts(BatchPlanner planner, String key) => switch (type) {
        BatchFilter.all => true,
        BatchFilter.selected => planner._selected.contains(key),
        BatchFilter.guided => planner._guided.contains(key),
        _ => planner._index._state[key] == type
      };

  bool matches(BatchPlanner planner, String key) =>
      query.isEmpty ||
      (planner._results[key]?.name ?? planner.feeds[key]!)
          .toLowerCase()
          .contains(query) ||
      planner.location(key).toLowerCase().contains(query);

  void add(BatchPlanner planner, String key, {bool initial = false}) {
    if (!accepts(planner, key) || !matches(planner, key)) return;
    // The "all" projection included unfinished rows from its first frame.
    if (initial || type != BatchFilter.all) keys.add(key);
    if (planner._results.containsKey(key)) ready++;
    if (planner.selected(key)) checked++;
  }

  BatchVisible get result =>
      (keys: keys, some: ready > 0, all: ready > 0 && ready == checked);
}

/// Primary dispositions are disjoint. Ordered sets make a bulk retry or
/// promotion of a large group linear in the affected rows.
class _BatchIndex {
  final Map<String, BatchFilter> _state = {};
  final _buckets = <BatchFilter, Set<String>>{};
  final _retry = <String>{};
  _BatchWindow? _shown;
  final _labels = <String, String>{};
  int _remaining = 512 * 1024;

  Set<String> _bucket(BatchFilter filter) => _buckets[filter] ??= {};
  void remove(String key) {
    _retry.remove(key);
    final old = _state.remove(key);
    if (old == null) return;
    _bucket(old).remove(key);
    invalidate();
  }

  void put(String key, BatchFilter type) {
    if (_state[key] == type) return;
    remove(key);
    _state[key] = type;
    _bucket(type).add(key);
  }

  void issue(String key, Evidence reason) {
    final failed = reason.transient ||
        reason.pause ||
        const {Evidence.missing, Evidence.redirected, Evidence.deferred}
            .contains(reason);
    put(key, failed ? BatchFilter.failed : BatchFilter.manual);
    if (reason.transient && !reason.pause) _retry.add(key);
  }

  void trim() {
    _labels.clear();
    _remaining = 512 * 1024;
    invalidate();
  }

  void invalidate() => _shown = null;
  void finished(BatchPlanner planner, String key) => _shown?.add(planner, key);
  void toggled(BatchPlanner planner, String key, bool selected) {
    final window = _shown;
    if (window == null) return;
    if (window.type == BatchFilter.selected) {
      invalidate();
    } else if (window.accepts(planner, key) && window.matches(planner, key)) {
      window.checked += selected ? 1 : -1;
    }
  }

  String location(String key) {
    final saved = _labels[key];
    if (saved != null) return saved;
    final text = locationLabel(Uri.parse(key));
    final cost = text.length + 32;
    if (cost <= _remaining) {
      _remaining -= cost;
      _labels[key] = text;
    }
    return text;
  }

  BatchVisible view(BatchPlanner planner, BatchFilter type, String search) {
    final query = search.trim().toLowerCase();
    if (query.isEmpty && type == BatchFilter.all) {
      invalidate();
      return (
        keys: planner.keys,
        some: planner.ready > 0,
        all: planner.allSelected
      );
    }
    final shown = _shown;
    if (shown != null && shown.type == type && shown.query == query) {
      return shown.result;
    }
    final Iterable<String> rows = switch (type) {
      BatchFilter.all => planner.keys,
      BatchFilter.guided => planner._guided,
      BatchFilter.selected => planner._selected,
      _ => _bucket(type),
    };
    final window = _BatchWindow(type, query);
    _shown = window;
    for (final key in rows) {
      window.add(planner, key, initial: true);
    }
    return window.result;
  }
}

extension BatchReview on BatchPlanner {
  String location(String key) => _index.location(key);
  BatchVisible window(BatchFilter filter, String query) =>
      _index.view(this, filter, query);
  List<String> visible(BatchFilter filter, String query) =>
      window(filter, query).keys;
  int count(BatchFilter filter) => switch (filter) {
        BatchFilter.all => keys.length,
        BatchFilter.selected => selectedCount,
        BatchFilter.guided => _guided.length,
        _ => _index._bucket(filter).length,
      };

  /// Never include login, throttling or unsupported URLs. Explicit
  /// invocation only after the current pass has finished.
  int get retryable => _index._retry.length;
  void retryTransient() {
    if (_closed || !complete || running || _mode != BatchMode.complete) return;
    var changed = false;
    for (final key in _index._retry.toList()) {
      if (_queue.paused.contains(Uri.parse(key).origin)) continue;
      _summaries.remove(key);
      _index.remove(key);
      changed = true;
    }
    if (changed) start();
  }
}
