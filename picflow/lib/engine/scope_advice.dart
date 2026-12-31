part of 'study.dart';

/// A local comparison of already extracted choices. Never open a guessed
/// work address and never replace a user's selection without a tap.
class PictureAdvice {
  final Proposal? landing, wider;
  final Entry? example, extra;
  final bool partial, interactive;
  const PictureAdvice._(this.landing, this.example, this.wider, this.extra,
      this.partial, this.interactive);

  factory PictureAdvice.forPage(StudyPage page, Proposal choice) {
    final source = page.source;
    final hit = choice.result.hits.first;
    final destination = hit.destination;
    final targets = source.targets;
    final id = targets.of(choice.items.single);
    Proposal? landing, wider;
    Entry? example, extra;
    for (final candidate in page.groups) {
      if (candidate == choice || candidate.items.isEmpty) continue;
      final evidence = page.facts(candidate);
      if (evidence.incidental) continue;
      if (destination != null &&
          landing == null &&
          (candidate.branches || candidate.stage == Stage.films)) {
        final owner =
            candidate.items.where((row) => row.url == destination).firstOrNull;
        if (owner != null) {
          landing = candidate;
          example = owner;
        }
      }
      if (wider != null ||
          candidate.stage != Stage.pictures ||
          candidate.items.length <= 1 ||
          page.ranges.spansSections(candidate)) continue;
      if (!candidate.result.hits.any((h) =>
          h.area == hit.area &&
          targets.target(h) == id &&
          (hit.heading == null || hit.heading == h.heading))) continue;
      final different =
          candidate.items.where((e) => targets.of(e) != id).firstOrNull;
      if (different == null) continue;
      wider = candidate;
      extra = different;
    }
    return PictureAdvice._(
        landing, example, wider, extra, source.truncated, source.interactive);
  }
}
