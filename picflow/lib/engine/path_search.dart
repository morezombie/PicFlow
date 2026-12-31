part of 'study.dart';

/// Retain a short list of genuinely different end results. A gallery can
/// expose inline images, separate albums and a film on the same web page.
/// Candidates are existing observations, never additional network requests.
class _ReadingCandidate {
  final Journey path;
  final double base;
  final bool suspect;
  final Set<Uri> samples = {};
  final Set<String> images = {};
  bool get repeated => samples.length >= 2 && images.length >= 2;
  double get score => base + (repeated ? 18 : 0);
  _ReadingCandidate(this.path, this.base, this.suspect);

  /// Compare only independently reached pages from the same selected list.
  /// Two different sizes of the same picture do not confirm a reading path.
  bool supports(Journey other) {
    if (samples.isEmpty || other.prefix.isEmpty) return false;
    final parent = path.prefix.last, sibling = other.prefix.last;
    if (!identical(parent.group, sibling.group) ||
        parent.url != sibling.url ||
        other.page.source.url == path.page.source.url) return false;
    final left = path.choice!.level.match, right = other.choice!.level.match;
    return left.require.length == right.require.length &&
        left.require.containsAll(right.require) &&
        left.reject.length == right.reject.length &&
        left.reject.containsAll(right.reject);
  }

  void observe(Journey example) {
    final sample = example.prefix.last.sample;
    if (sample == null) return;
    final key = sequenceIdentity(example.choice!.items.single.url);
    if (samples.contains(sample.url) || images.contains(key)) return;
    samples.add(sample.url);
    images.add(key);
  }
}

class _Destinations {
  static const _limit = 6;
  final _ranked = <_ReadingCandidate>[];
  Journey? get first => _ranked.firstOrNull?.path;
  double get score => _ranked.firstOrNull?.score ?? -double.infinity;
  bool get confirmed => _ranked.firstOrNull?.repeated == true;
  bool get decisive =>
      _ranked.isNotEmpty && (!_ranked.first.suspect || confirmed);
  Iterable<Journey> get others => _ranked.skip(1).map((e) => e.path);
  bool get close => _ranked.length > 1 && score - _ranked[1].score <= 12;

  bool _same(Journey a, Journey b) {
    if (a.choice!.stage != b.choice!.stage ||
        a.prefix.length != b.prefix.length) return false;
    if (a.page.source.url != b.page.source.url) return false;
    final x = a.choice!.items, y = b.choice!.items;
    if (x.length != y.length) return false;
    for (var i = 0; i < x.length; i++) {
      if (x[i].url != y[i].url) return false;
    }
    return true;
  }

  void _insert(_ReadingCandidate item) {
    final before = _ranked.indexWhere((entry) => entry.score < item.score);
    _ranked.insert(before < 0 ? _ranked.length : before, item);
    if (_ranked.length > _limit) _ranked.removeLast();
  }

  void add(Journey path, double rating,
      {required bool suspect, required bool compareSingle}) {
    if (compareSingle) {
      final index = _ranked.indexWhere((entry) => entry.supports(path));
      if (index >= 0) {
        final item = _ranked.removeAt(index);
        item.observe(path);
        _insert(item);
        return;
      }
    }
    if (_ranked.length >= _limit && rating <= _ranked.last.score) return;
    final duplicate = _ranked.indexWhere((entry) => _same(entry.path, path));
    if (duplicate >= 0) {
      if (_ranked[duplicate].score >= rating) return;
      _ranked.removeAt(duplicate);
    }
    final item = _ReadingCandidate(path, rating, suspect);
    if (compareSingle) item.observe(path);
    _insert(item);
  }
}

class _ReadingContext {
  final Journey at;
  final ReadingGoal goal;
  final List<Proposal> options = [];
  final Map<Proposal, ContentEvidence> evidence = {};
  bool chapters = false, hasWorks = false;
  final _PathScope ancestors;
  bool repeated = false;
  _ReadingContext(this.at, this.goal, this.ancestors, {required bool locked}) {
    for (final group in locked ? [at.choice!] : at.page.groups) {
      if (group.items.isEmpty) continue;
      final facts = at.page.facts(group, parent: at.prefix.lastOrNull?.sample);
      if (!locked &&
          (goal == ReadingGoal.here ? group.branches : facts.incidental)) {
        continue;
      }
      if (!locked &&
          goal != ReadingGoal.here &&
          !facts.reader &&
          ancestors.repeats(group)) {
        repeated = true;
        continue;
      }
      evidence[group] = facts;
      options.add(group);
      chapters |= facts.chapters;
      hasWorks |= facts.repeatedWorks || facts.reader;
    }
  }

  void offer(Journey path, _Destinations results) {
    final group = path.choice!;
    if (!goal.accepts(group.stage)) return;
    if (at.prefix.lastOrNull?.stage == Stage.panels &&
        group.stage != Stage.pictures) return;
    final facts = evidence[group]!;
    var score = group.score + (at.prefix.isEmpty ? 0 : 16);
    if (facts.oneImage && !facts.direct) {
      if (chapters || hasWorks) score -= 90;
      if (facts.matchesCover) score -= 65;
      if (facts.player) score -= 35;
      if (facts.weakLocation) score -= 24;
    }
    if (group.stage == Stage.pictures && chapters) score -= 42;
    if (goal == ReadingGoal.comics) {
      if (at.prefix.any((hop) => hop.stage == Stage.chapters)) score += 30;
      if (facts.continuous) score += 15;
      if (hasWorks && at.prefix.isEmpty) score -= 18;
    }
    if (facts.artwork) score -= 36;
    if (facts.declared && group.items.length >= 2) {
      // A metadata preview can list only the first few images. Prefer the
      // full article if it starts with the same sequence in the same order.
      final excerpt = group.stage == Stage.pictures &&
          group.items.length <= 12 &&
          options.any((candidate) =>
              candidate.stage == Stage.pictures &&
              candidate.items.length >= group.items.length * 2 &&
              candidate.result.hits.first.area == Area.article &&
              group.items.indexed.every((pair) =>
                  pair.$2.identity == candidate.items[pair.$1].identity));
      score += excerpt ? -25 : 13;
    }
    final comparable = facts.sparse &&
        !facts.suspectPoster &&
        !facts.incidental &&
        !hasWorks &&
        !chapters &&
        path.prefix.isNotEmpty &&
        !at.page.source.interactive &&
        !at.page.source.truncated &&
        group.result.hits.length == 1 &&
        group.result.hits.single.features.any(const {
          'hint:original',
          'hint:large',
          'hint:figure',
          'schema:articlebody'
        }.contains);
    results.add(path, score,
        compareSingle: comparable,
        suspect: facts.sparse || facts.incidental || facts.suspectPoster);
  }
}
