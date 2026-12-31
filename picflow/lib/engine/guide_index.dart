part of 'study.dart';

/// Evidence is computed once with the candidate groups in the parsing
/// isolate. Switching goals consults the small discovery index, not every
/// image, chapter or URL in the page. No limit applies to displayed items.
class _GuideIndex {
  final _evidence = <Proposal, ContentEvidence>{};
  final _examples = <Proposal, _SampleSet>{};
  final RangeIndex ranges;
  final StudyLabels labels;
  final bool ambiguous;
  _GuideIndex(Source source, List<Proposal> groups)
      : labels = StudyLabels(source),
        ranges = RangeIndex(groups),
        ambiguous = _overlap(source, groups) {
    final cache = <Entry, _Sample>{};
    for (final group in groups) {
      _evidence[group] = ContentEvidence.of(source, group);
      if (group.branches) _examples[group] = _SampleSet(group, cache);
    }
  }

  Iterable<Entry> examples(
          ReadingGoal goal, Proposal proposal, Set<String> visited) =>
      (_examples[proposal] ?? _SampleSet(proposal, {}, only: goal))
          .choose(goal, visited);

  ContentEvidence facts(Source source, Proposal group, Entry? parent) {
    final known = _evidence[group];
    // Only a possible single image can be the parent's cover. A new
    // manually taught proposal was not present in the original index.
    if (known == null || parent != null && known.oneImage) {
      return ContentEvidence.of(source, group, parent: parent);
    }
    return known;
  }

  static bool _overlap(Source source, List<Proposal> groups) {
    if (groups.length < 2) return false;
    final lead = groups.first;
    late final contrast = RangeContrast(source, lead);
    for (final other in groups.skip(1)) {
      if (lead.score - other.score > 12) break;
      if (other.stage != lead.stage) return true;
      if (contrast.compare(source, other)?.divergent == true) return true;
    }
    return false;
  }
}
