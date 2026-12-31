part of 'study.dart';

/// A child can repeat a table of contents, its siblings or the home page
/// carousel without pointing back to a previously visited *document*.
/// Recognise these lateral moves by membership, independently of CSS.
class _VisitedList {
  final Set<String> links = {};
  final Set<Uri> posters = {};
  _VisitedList(Proposal group) {
    for (final item in group.items) {
      links.add(item.identity);
      if (!item.needsCover) posters.add(item.cover);
      if (item.linkedThumbnail case final thumbnail?) posters.add(thumbnail);
      for (final variant in item.renditions.choices) {
        if (!variant.original) posters.add(variant.url);
      }
    }
  }
}

class _PathMemory {
  final _groups = <Proposal, _VisitedList>{};
  _PathScope scope(Journey journey) => _PathScope([
        for (final hop in journey.prefix.reversed)
          _groups.putIfAbsent(hop.group, () => _VisitedList(hop.group))
      ]);
}

class _PathScope {
  final List<_VisitedList> ancestors;
  const _PathScope(this.ancestors);
  bool contains(Entry entry) =>
      ancestors.any((list) => list.links.contains(entry.identity));

  /// Compare a spread across the group so a long page of suggestions
  /// can't make this operation quadratic in the number of proposals.
  bool repeats(Proposal proposal) {
    if (ancestors.isEmpty || proposal.items.isEmpty) return false;
    final links = proposal.branches;
    if (!links &&
        (proposal.stage != Stage.pictures || proposal.items.length < 2)) {
      return false;
    }
    final items = proposal.items;
    final size = items.length > 32 ? 32 : items.length;
    var matches = 0;
    for (var i = 0; i < size; i++) {
      final item = items[i * items.length ~/ size];
      if (links
          ? contains(item)
          : ancestors.any((list) => list.posters.contains(item.url))) {
        matches++;
      }
    }
    return links ? matches * 2 > size : matches >= 2 && matches * 4 >= size * 3;
  }
}
