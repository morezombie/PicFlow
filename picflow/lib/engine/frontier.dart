part of 'study.dart';

/// One candidate transition. The path carries the scope the reader would
/// actually save, even when several overlapping scopes lead to the same URL.
class _Transition {
  final Journey route;
  final Entry entry;
  final double priority;
  final bool secondary;
  _Transition(this.route, this.entry, this.priority, this.secondary);
  String get identity => entry.identity;
  bool betterThan(_Transition other) {
    if (priority != other.priority) return priority > other.priority;
    if (secondary != other.secondary) return !secondary;
    return route.prefix.length < other.route.prefix.length;
  }
}

/// Bounded best-first agenda. First compare all ways to reach a work, then
/// allocate navigation opportunities across the most promising groups.
/// Observing a URL in a candidate never consumes the document budget.
class _Frontier {
  final _visited = <String>{};
  final _pending = <String, _Transition>{};
  static const int _width = 6;
  bool get isNotEmpty => _pending.isNotEmpty;
  double get highest => _pending.values
      .reduce((best, item) => item.betterThan(best) ? item : best)
      .priority;

  void seed(Journey start) {
    for (final hop in start.prefix) {
      _visited.add(sequenceIdentity(hop.url));
      if (hop.sample != null) _visited.add(hop.sample!.identity);
    }
    _visited.add(sequenceIdentity(start.page.source.url));
  }

  void offer(_ReadingContext context, {required bool locked}) {
    final at = context.at;
    final goal = context.goal;
    if (goal == ReadingGoal.here ||
        at.prefix.lastOrNull?.stage == Stage.panels ||
        at.prefix.length + 1 >= ReadPlan.maxLevels) return;

    // The same work may be discovered through a URL-shaped subset and
    // through the whole shelf. A representative's rank determines which
    // document to fetch, not how much of its shelf should be saved.
    final shelves = <String, Proposal>{};
    if (!locked && goal == ReadingGoal.automatic) {
      for (final g in context.options.take(12)) {
        if (g.stage != Stage.works ||
            g.level.taught ||
            g.items.length < 3 ||
            !g.result.hits.every((hit) =>
                (hit.area == Area.main || hit.area == Area.article) &&
                !hit.has('hint:section') &&
                !hit.has('hint:auxiliary'))) continue;
        for (final item in g.items) {
          shelves.putIfAbsent(item.identity, () => g);
        }
      }
    }
    final pool = <String, _Transition>{};
    final specific = context.options.any(goal.specific);
    for (final group in context.options) {
      if (!group.branches) continue;
      if (!locked &&
          (group.score < 15 ||
              group.items.length == 1 &&
                  (group.score < 25 ||
                      group.result.hits.first.has('hint:section')))) {
        continue;
      }
      final facts = context.evidence[group]!;
      final parent = at.select(group);
      final base = group.score +
          (context.chapters && group.stage == Stage.chapters ? 28 : 0) +
          (specific && goal.specific(group) ? 32 : 0) +
          (facts.reader ? 20 : 0) +
          at.prefix.length * 9;
      var ordinal = 0;
      for (final item in at.page._guide.examples(goal, group, _visited)) {
        if (!locked && context.ancestors.contains(item)) continue;
        final priority = base +
            goal.preference(item) -
            (ordinal == 0 ? 0 : 22 + ordinal * 6);
        final shelf = shelves[item.identity];
        final useShelf = shelf != null &&
            group.stage == Stage.works &&
            shelf.items.length > group.items.length &&
            shelf.score >= group.score &&
            group.level.match.require.any((term) => term.startsWith('path:')) &&
            !group.level.match.require.any((term) =>
                term.startsWith('topic:') || term.startsWith('heading:')) &&
            group.result.hits
                .every((hit) => shelves[hit.entry.identity] == shelf);
        final option = useShelf
            ? _Transition(
                at.select(shelf),
                shelf.items.firstWhere((e) => e.identity == item.identity),
                priority,
                ordinal > 0)
            : _Transition(parent, item, priority, ordinal > 0);
        final current = pool[option.identity];
        if (current == null || option.betterThan(current)) {
          pool[option.identity] = option;
        }
        ordinal++;
      }
    }
    // Keep discovery deterministic on ties. No ordering change reaches
    // the displayed gallery or the user-selected chapter list.
    final ranked = pool.values.indexed.toList()
      ..sort((a, b) {
        final left = a.$2, right = b.$2;
        if (left.secondary != right.secondary) return left.secondary ? 1 : -1;
        final order = right.priority.compareTo(left.priority);
        return order == 0 ? a.$1.compareTo(b.$1) : order;
      });
    for (final pair in ranked.take(_width)) {
      final option = pair.$2;
      final previous = _pending[option.identity];
      if (previous == null || option.betterThan(previous)) {
        _pending[option.identity] = option;
      }
    }
  }

  Iterable<_Transition> _siblings(_Transition first) =>
      _pending.values.where((other) =>
          other.route.page == first.route.page &&
          identical(other.route.choice, first.route.choice) &&
          other.entry.url.origin == first.entry.url.origin &&
          !clientRoute(other.entry.url));

  bool hasSibling(_Transition first) => _siblings(first).isNotEmpty;
  _Transition takeSibling(_Transition first) => _reserve(_siblings(first));
  _Transition take() => _reserve(_pending.values);
  _Transition _reserve(Iterable<_Transition> options) {
    final next =
        options.reduce((best, item) => item.betterThan(best) ? item : best);
    _pending.remove(next.identity);
    _visited.add(next.identity);
    return next;
  }

  bool arrived(_Transition next, Journey visit) {
    final landed = sequenceIdentity(visit.page.source.url);
    _pending.remove(landed);
    return next.identity == landed || _visited.add(landed);
  }
}

/// Search owns its child deadline. A stalled representative cannot consume
/// the whole remaining window when other candidates are available.
class _VisitBudget {
  final StudySession session;
  final Duration duration;
  final Cancellation deadline;
  final Stopwatch _elapsed = Stopwatch()..start();
  _VisitBudget(this.session, this.duration, this.deadline);

  Duration get remaining => duration - _elapsed.elapsed;

  Future<Journey> enter(_Transition next,
      {required bool hasAlternative}) async {
    if (remaining <= Duration.zero) throw const Abandoned();
    if (!hasAlternative || remaining.inSeconds < 6) {
      return next.route.enter(session, next.entry, cancel: deadline);
    }
    final local = Cancellation();
    final detach = deadline.listen(local.cancel);
    final slice = Duration(
        milliseconds: (remaining.inMilliseconds * .65)
            .round()
            .clamp(4000, 10500)
            .toInt());
    final timeout = Timer(slice, local.cancel);
    try {
      return await next.route.enter(session, next.entry, cancel: local);
    } on Abandoned {
      deadline.check();
      throw TimeoutException('这件作品响应较慢，可单独重试');
    } finally {
      timeout.cancel();
      detach();
    }
  }
}
