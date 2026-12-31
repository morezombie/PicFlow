part of 'study.dart';

/// Only links actually present in the selected group may enter discovery.
/// Reuse the URL and title analysis when several scopes share a work.
class _Sample {
  final Entry item;
  final (String, String, WorkTopic?, bool) family;
  final List<int> preferences;
  _Sample(this.item)
      : family = _family(item),
        preferences = [
          for (final goal in ReadingGoal.values) goal.preference(item)
        ];
  int score(ReadingGoal goal) => preferences[goal.index];
  static (String, String, WorkTopic?, bool) _family(Entry item) {
    final shape = RouteShape(item.url);
    return (shape.family, shape.pattern, item.topic, item.chapter);
  }
}

/// One representative per structure and preference tier. Reserve a second
/// item even for homogeneous lists so a single failed work is not conclusive.
class _Stratum {
  _Sample first;
  _Sample? second;
  int count = 1;
  _Stratum(this.first);

  void add(_Sample sample, ReadingGoal goal) {
    count++;
    if (sample.score(goal) > first.score(goal)) {
      second = first;
      first = sample;
    } else if (second == null || sample.score(goal) > second!.score(goal)) {
      second = sample;
    }
  }
}

class _SampleSet {
  static const _goals = [
    ReadingGoal.automatic,
    ReadingGoal.pictures,
    ReadingGoal.films,
    ReadingGoal.comics,
  ];
  final _plans = <ReadingGoal, List<_Sample>>{};

  _SampleSet(Proposal proposal, Map<Entry, _Sample> cache,
      {ReadingGoal? only}) {
    final observations = [
      for (final item in proposal.items)
        cache.putIfAbsent(item, () => _Sample(item)),
    ];
    for (final goal in only == null ? _goals : [only]) {
      _plans[goal] = _plan(observations, goal);
    }
  }

  static const _limit = 8;
  static List<_Sample> _plan(List<_Sample> rows, ReadingGoal goal) {
    final groups = <(String, String, WorkTopic?, bool), _Stratum>{};
    for (final row in rows) {
      final key = row.family;
      final stratum = groups[key];
      if (stratum == null) {
        groups[key] = _Stratum(row);
      } else {
        stratum.add(row, goal);
      }
    }
    // Stable top-k. An unusually heterogeneous page cannot trigger an
    // unbounded sort. At equal preference, favour repeated link structures.
    final best = <_Stratum>[];
    int rank(_Stratum family) =>
        family.first.score(goal) * 2 + (family.count > 1 ? 1 : 0);
    for (final family in groups.values) {
      final weight = rank(family);
      if (best.length == _limit && rank(best.last) >= weight) continue;
      final before = best.indexWhere((other) => rank(other) < weight);
      best.insert(before < 0 ? best.length : before, family);
      if (best.length > _limit) best.removeLast();
    }
    return [
      for (final family in best) ...[
        family.first,
        if (family.second case final other?) other,
      ],
    ];
  }

  Iterable<Entry> choose(ReadingGoal goal, Set<String> visited) =>
      _representatives(_plans[goal] ?? const <_Sample>[], visited, goal);
}

/// Prefer a different approach if it agrees with the user's intent. An
/// explicit video request must not end up probing an unrelated gallery
/// while another movie is still available.
Iterable<Entry> _representatives(
    Iterable<_Sample> examples, Set<String> visited, ReadingGoal goal) sync* {
  _Sample? first;
  _Sample? sibling;
  _Sample? alternative;
  for (final row in examples) {
    if (visited.contains(row.item.identity)) continue;
    if (first == null) {
      first = row;
      yield row.item;
    } else if (first.family == row.family) {
      sibling ??= row;
    } else {
      alternative ??= row;
    }
    if (sibling != null && alternative != null) break;
  }
  if (first == null) return;
  if (sibling == null || alternative == null) {
    if (sibling != null) yield sibling.item;
    if (alternative != null) yield alternative.item;
    return;
  }
  if (sibling.score(goal) > alternative.score(goal)) {
    yield sibling.item;
    if (alternative.score(goal) >= 0) yield alternative.item;
  } else {
    yield alternative.item;
    yield sibling.item;
  }
}
