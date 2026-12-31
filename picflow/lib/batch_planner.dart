import 'dart:async';
import 'package:flutter/foundation.dart';
import 'engine/origin_queue.dart';
import 'pages.dart';
import 'parser.dart';

part 'batch_index.dart';
part 'batch_draft.dart';

/// An original-page bookmark is an explicit selection, never a successful
/// extraction and never a source of templates for other subscriptions.
sealed class BatchItem {
  final String name;
  final ReadReport status;
  const BatchItem(this.name, this.status);
  ReadPlan? get plan;
}

final class BatchReading extends BatchItem {
  @override
  final ReadPlan plan;
  const BatchReading(super.name, this.plan, super.status);
}

final class BatchOriginal extends BatchItem {
  const BatchOriginal(String name)
      : super(name, const ReadReport(Evidence.original));
  @override
  ReadPlan? get plan => null;
}

typedef BatchResult = Map<String, BatchItem>;

enum BatchMode { running, reviewing, stopped, complete, saving }

/// One user selection over many independent subscription proposals. A
/// manual edit takes ownership of the list until the editor returns. Only
/// the current generation can publish a proposal or change a checkbox.
class BatchPlanner extends ChangeNotifier {
  final Map<String, String> feeds;
  final Map<String, Source> snapshots;
  final ReadSource? read;
  final ReadingGoal goal;
  final String Function(Object, String) issue;
  final BatchDraft? draft;
  int? _ticket;
  int restored = 0;
  BatchPlanner(this.feeds, this.snapshots,
      {this.read, required this.issue, required this.goal, this.draft}) {
    _ticket = draft?._restore(this);
    restored = finished;
  }

  void trim() {
    _previews.clear();
    _cost = 0;
    _index.trim();
    for (final session in _active.values) {
      session.trim();
    }
  }

  void park() {
    final ticket = _ticket;
    if (_closed || ticket == null) return;
    _ticket = null;
    if (_mode == BatchMode.saving) {
      draft?.clear();
    } else {
      draft?._capture(this, ticket);
    }
    _stop(BatchMode.stopped);
  }

  late final keys = feeds.keys.toList(growable: false);
  final _index = _BatchIndex();
  final _queue = OriginQueue(concurrency: 2);
  final _active = <String, StudySession>{};
  final _results = <String, BatchItem>{};
  final _selected = <String>{};
  final _summaries = <String, String>{};
  final _previews = <String, ({Recommendation match, int cost})>{};
  final _uncertain = <String>{};
  final _clearMatches = <String>{};
  // Only the first, unedited pass can complete a directory subscription.
  // Explicit previews, restored drafts and ambiguous results need review.
  bool get canSubscribeDirectly =>
      complete &&
      restored == 0 &&
      selectedCount == keys.length &&
      _clearMatches.length == keys.length;
  final _instructions = <String, ReadPlan>{};
  final _instructor = <String, String>{};

  void _releaseExample(String key) {
    _instructions.remove(key);
    _instructor.remove(key);
  }

  final _guided = <String>{};
  var _cost = 0;
  bool guided(String key) => _guided.contains(key);

  List<String> eligible(String example) {
    final item = _results[example];
    if (item is! BatchReading || !GuidedPath.supported(item.plan)) {
      return const [];
    }
    final origin = Uri.parse(example).origin;
    if (_queue.paused.contains(origin)) return const [];
    return [
      for (final key in keys)
        if (key != example &&
            !_results.containsKey(key) &&
            (!_summaries.containsKey(key) || _uncertain.contains(key)) &&
            Uri.parse(key).origin == origin &&
            !clientRoute(Uri.parse(key)))
          key
    ];
  }

  void useExample(String key) {
    if (_closed || _mode != BatchMode.reviewing) return;
    final selected = _results[key];
    if (selected is! BatchReading) return;
    for (final destination in eligible(key)) {
      _instructions[destination] = selected.plan;
      _instructor[destination] = key;
      _summaries.remove(destination);
      _index.remove(destination);
      _uncertain.remove(destination);
      _cost -= _previews.remove(destination)?.cost ?? 0;
    }
  }

  void clearExamples() {
    _instructions.clear();
    _instructor.clear();
    notifyListeners();
  }

  int get waitingForExample => _instructions.length;
  var _epoch = 0;
  var _closed = false;
  bool _selectNew = true;
  BatchMode _mode = BatchMode.stopped;

  BatchMode get mode => _mode;
  int get selectedCount => _selected.length;
  int get finished => _summaries.length;
  bool get complete => finished == keys.length;
  bool get running => _mode == BatchMode.running;
  bool get stopped => _mode == BatchMode.stopped;
  bool selected(String key) => _selected.contains(key);
  BatchItem? item(String key) => _results[key];
  String summary(String key) =>
      _summaries[key] ??
      (_active.containsKey(key)
          ? '正在识别'
          : stopped
              ? '已暂停'
              : '等待识别');
  int get ready => _results.length;
  bool get allSelected => ready > 0 && ready == selectedCount;

  void select(String key, bool chosen) {
    if (!_results.containsKey(key)) return;
    if (chosen ? _selected.add(key) : _selected.remove(key)) {
      _index.toggled(this, key, chosen);
      notifyListeners();
    }
  }

  void selectGroup(Iterable<String> group, bool choose) {
    if (_closed || _mode == BatchMode.saving) return;
    for (final key in group) {
      if (!_results.containsKey(key)) continue;
      if (choose) {
        _selected.add(key);
      } else {
        _selected.remove(key);
      }
    }
    _index.invalidate();
    notifyListeners();
  }

  void toggleAll() {
    _index.invalidate();
    _selectNew = !allSelected;
    if (!_selectNew) {
      _selected.clear();
    } else {
      _selected.addAll(_results.keys);
    }
    notifyListeners();
  }

  void _stop(BatchMode next) {
    _epoch++;
    _mode = next;
    for (final session in _active.values) {
      session.close();
    }
    _active.clear();
    if (!_closed) notifyListeners();
  }

  void stop() => _stop(complete ? BatchMode.complete : BatchMode.stopped);

  void start() {
    if (running || _closed) return;
    if (complete) {
      _mode = BatchMode.complete;
      notifyListeners();
      return;
    }
    final run = ++_epoch;
    _mode = BatchMode.running;
    notifyListeners();
    unawaited(_identify(run));
  }

  bool _live(int run) => !_closed && run == _epoch && running;
  Future<void> _identify(int run) async {
    await _queue.drain(keys.where((key) => !_summaries.containsKey(key)),
        process: (key) => _scan(key, run),
        defer: (key) {
          if (!_live(run)) return;
          _releaseExample(key);
          _index.issue(key, Evidence.deferred);
          _summaries[key] = '同站暂停，可单独打开';
          _index.finished(this, key);
        },
        stopped: () => !_live(run));
    if (_live(run)) {
      _index._retry
          .removeWhere((key) => _queue.paused.contains(Uri.parse(key).origin));
      _mode = BatchMode.complete;
      notifyListeners();
    }
  }

  Source? initial(String key) {
    final source = snapshots[key];
    return source != null && source.reusable && source.url.toString() == key
        ? source
        : null;
  }

  Future<bool> _scan(String key, int run) async {
    final url = Uri.parse(key);
    final session = StudySession(reader: read, priority: Priority.batch);
    _active[key] = session;
    notifyListeners();
    try {
      final snapshot = initial(key);
      final page = snapshot == null
          ? await session.open(url, parent: url)
          : await session.index(snapshot);
      if (!_live(run)) return false;
      final prior = _instructions[key];
      final match = prior == null
          ? await Explorer(session, documentBudget: 6, goal: goal)
              .suggest(Journey(page))
          : await GuidedPath(session, prior, url.origin).follow(page);
      if (!_live(run)) return false;
      final route = match.route;
      final cause = match.failure?.error;
      final pause = cause != null && Evidence.of(cause).pause;
      _retain(key, match);
      if (!match.automatic) {
        if (cause == null && !route.dynamicSource) _uncertain.add(key);
        _index.issue(
            key, cause == null ? Evidence.changed : Evidence.of(cause));
        _summaries[key] =
            cause == null ? match.caution ?? '需要手选内容' : issue(cause, '作品');
        return pause;
      }
      final plan = prior ?? route.compile();
      if (prior == null &&
          !plan.needsBrowser &&
          match.failure == null &&
          match.caution == null &&
          route.root == url) {
        _clearMatches.add(key);
      }
      pages.rememberPreview(route, program: plan);
      _results[key] =
          BatchReading(feeds[key]!, plan, const ReadReport(Evidence.draft));
      _index.put(key, BatchFilter.ready);
      if (prior == null) {
        _summaries[key] = route.summary;
        if (_selectNew) _selected.add(key);
      } else {
        _guided.add(key);
        _summaries[key] = '按示例 · ${route.summary}';
      }
      return pause;
    } catch (error) {
      if (!_live(run)) return false;
      _index.issue(key, Evidence.of(error));
      _summaries[key] = issue(error, '栏目');
      return Evidence.of(error).pause;
    } finally {
      session.close();
      if (_live(run)) {
        _releaseExample(key);
        _index.finished(this, key);
      }
      if (identical(_active[key], session)) _active.remove(key);
      if (_live(run)) notifyListeners();
    }
  }

  /// Reopen a recent proposal without rediscovering it. Retain neither
  /// restricted documents nor transient error objects or browser sessions.
  Iterable<StudyPage> _pages(Recommendation result) sync* {
    for (final path in [result.route, ...result.alternatives]) {
      yield path.page;
      for (final hop in path.prefix) {
        yield hop.page;
      }
    }
  }

  void _retain(String key, Recommendation match) {
    if (match.failure != null || match.route.root != Uri.parse(key)) return;
    final pages = _pages(match).toSet();
    if (pages.any((page) =>
        !page.cacheable ||
        !page.source.reusable ||
        page.source.surface == Surface.rendered)) return;
    final cost = pages.fold<int>(0, (n, page) => n + page.source.nodes.length);
    if (cost > 9000) return;
    _previews[key] = (match: match, cost: cost);
    _cost += cost;
    while (_cost > 9000 || _previews.length > 5) {
      _cost -= _previews.remove(_previews.keys.first)!.cost;
    }
  }

  Recommendation? review(String key) {
    _stop(BatchMode.reviewing);
    final match = _previews[key]?.match;
    if (match == null || _pages(match).any((p) => !p.source.reusable)) {
      return null;
    }
    return match;
  }

  bool canKeepOriginal(String key) {
    if (_closed || !feeds.containsKey(key) || _results[key] != null) {
      return false;
    }
    final url = Uri.parse(key);
    return pageAllowed(url) && documentLink(url);
  }

  bool keepOriginal(String key) {
    if (_mode != BatchMode.reviewing || !canKeepOriginal(key)) return false;
    manual(key, BatchOriginal(feeds[key]!));
    return true;
  }

  void manual(String key, BatchItem item) {
    _cost -= _previews.remove(key)?.cost ?? 0;
    _index.invalidate();
    _index.put(
        key, item is BatchOriginal ? BatchFilter.original : BatchFilter.ready);
    _results[key] = item;
    _releaseExample(key);
    _uncertain.remove(key);
    _guided.remove(key);
    _summaries[key] = switch (item) {
      BatchReading(:final plan) => '已手动选择 · ${plan.levels.length} 层',
      BatchOriginal() => '原站直读 · 只保存网页入口',
    };
    _selected.add(key);
  }

  BatchResult beginSave() {
    _stop(BatchMode.saving);
    return Map.unmodifiable({
      for (final key in keys)
        if (_selected.contains(key)) key: _results[key]!
    });
  }

  void resume({required bool wasRunning}) {
    if (_closed) return;
    if (wasRunning && !complete) {
      start();
    } else {
      stop();
    }
  }

  @override
  void dispose() {
    park();
    _closed = true;
    _stop(BatchMode.stopped);
    _previews.clear();
    super.dispose();
  }
}
