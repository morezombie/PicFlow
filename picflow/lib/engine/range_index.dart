part of 'study.dart';

/// Selection is independent of rank. Labels are ephemeral UI metadata, while
/// every row maps to an exact proposal the interpreter can run again.
class RangeIndex {
  final _byTitle = <String, List<Proposal>>{};
  final _titles = <Proposal, String>{};
  final _keywords = <Proposal, String>{};
  final _kinds = <Stage>{};
  final List<Proposal> groups;
  late final titles = List<String>.unmodifiable(_byTitle.keys);
  final _byStage = <Stage, List<String>>{};
  List<String> titlesFor(Stage? stage) => stage == null
      ? titles
      : _byStage.putIfAbsent(
          stage,
          () => [
                for (final row in _byTitle.entries)
                  if (row.value.any((group) => group.stage == stage)) row.key
              ]);
  late final canSearch =
      groups.length >= 10 || groups.any((group) => group.items.length > 3);
  Iterable<Stage> get stages => _kinds;
  String? title(Proposal? group) => _titles[group];

  RangeIndex(this.groups) {
    for (final group in groups) {
      _kinds.add(group.stage);
      final nodes = group.result.hits;
      final heading = nodes.firstOrNull?.heading;
      if (heading != null && nodes.every((node) => node.heading == heading)) {
        _titles[group] = heading;
        (_byTitle[heading] ??= []).add(group);
      }
      _keywords[group] = [
        group.stage.label,
        group.reason,
        if (_titles[group] case final name?) name
      ].join(' ').toLowerCase();
    }
  }

  List<Proposal> matching({String? section, Stage? stage, String query = ''}) {
    final source =
        section == null ? groups : _byTitle[section] ?? const <Proposal>[];
    final phrase = query.trim().toLowerCase();
    if (stage == null && phrase.isEmpty) return source;
    return [
      for (final group in source)
        if ((stage == null || stage == group.stage) &&
            (phrase.isEmpty ||
                _keywords[group]!.contains(phrase) ||
                group.items.any((entry) => entry.searchTitle.contains(phrase))))
          group
    ];
  }

  /// A high-ranked aggregate can cover two entirely separate, named
  /// content rails. In that case do not silently approve it in batch.
  bool spansSections(Proposal group) {
    if (_byTitle.length < 2 || _titles.containsKey(group)) return false;
    final labels = <String>{};
    for (final hit in group.result.hits) {
      final name = hit.heading;
      if (name == null ||
          labels.contains(name) ||
          !(_byTitle[name]?.any((part) =>
                  part.stage == group.stage && part.items.length >= 2) ??
              false)) continue;
      labels.add(name);
      if (labels.length > 1) return true;
    }
    return false;
  }
}

/// Owned by one open picker. A longer phrase can only remove earlier
/// matches. Start at the first matching row of each remaining range and
/// show that row's thumbnail. Never reorder the saved reading selection.
class RangeQuery {
  final RangeIndex index;
  RangeQuery(this.index);
  String? _section;
  Stage? _stage;
  String _phrase = '';
  List<Proposal>? _result;
  final _rows = <Proposal, int>{};

  Entry sample(Proposal group) => group.items[_rows[group] ?? 0];

  List<Proposal> search({String? section, Stage? stage, required String text}) {
    final phrase = text.trim().toLowerCase();
    final last = _result;
    final refine = last != null &&
        section == _section &&
        stage == _stage &&
        phrase.startsWith(_phrase);
    if (refine && phrase == _phrase) return last;
    final candidates =
        refine ? last : index.matching(section: section, stage: stage);
    if (!refine) _rows.clear();
    _section = section;
    _stage = stage;
    _phrase = phrase;
    if (phrase.isEmpty) return _result = candidates;
    final hits = <Proposal>[];
    for (final group in candidates) {
      final position = group.items.indexWhere(
          (entry) => entry.searchTitle.contains(phrase), _rows[group] ?? 0);
      if (position >= 0) {
        _rows[group] = position;
        hits.add(group);
      } else if (index._keywords[group]!.contains(phrase)) {
        _rows.remove(group);
        hits.add(group);
      }
    }
    return _result = hits;
  }
}
