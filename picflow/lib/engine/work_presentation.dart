import 'model.dart';

/// Match repeated references to exactly the same work in one document.
/// Only presentation data travels between references. DOM evidence and
/// occurrence IDs stay local so a title link cannot become a second card.
class WorkPresentation {
  static const _generic = {'', '作品', '章节', '进入', '详情', '查看', '播放'};

  static bool _eligible(Occurrence item) =>
      item.entry.kind == Kind.album &&
      !item.has('hint:section') &&
      !item.has('hint:auxiliary') &&
      const {Area.main, Area.article, Area.unknown}.contains(item.area);

  static void enrich(List<Occurrence> nodes) {
    final first = <Uri, Occurrence>{};
    final shared = <Uri, _References>{};
    for (final node in nodes) {
      if (!_eligible(node)) continue;
      final key = node.entry.url;
      final prior = first[key];
      if (prior == null) {
        first[key] = node;
      } else {
        (shared[key] ??= _References()..observe(prior.entry))
            .observe(node.entry);
      }
    }
    if (shared.isEmpty) return;
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      if (!_eligible(node)) continue;
      final entry = shared[node.entry.url]?.decorate(node.entry);
      if (entry == null) continue;
      nodes[i] = Occurrence(
          node.id, entry, node.area, node.quality, node.features,
          marker: node.marker, heading: node.heading);
    }
  }
}

class _References {
  String? label;
  bool labelsConflict = false, picturesConflict = false;
  Entry? artwork;
  final _editions = <Uri>{};
  int _detail = 0;

  void observe(Entry item) {
    if (!WorkPresentation._generic.contains(item.label)) {
      if (label != null && label != item.label) labelsConflict = true;
      label ??= item.label;
    }
    if (item.needsCover || picturesConflict) return;
    final variants = {
      item.cover,
      if (item.original != null) item.original!,
      ...item.renditions.choices.map((r) => r.url)
    };
    if (_editions.isNotEmpty && !variants.any(_editions.contains)) {
      picturesConflict = true;
      return;
    }
    _editions.addAll(variants);
    final detail = _resolution(item);
    if (artwork == null || _detail < detail) {
      artwork = item;
      _detail = detail;
    }
  }

  int _resolution(Entry item) {
    var width = 0;
    for (final r in item.renditions.choices) {
      if (r.width > width) width = r.width;
    }
    return width * 64 +
        item.renditions.choices.length +
        (item.original != null && item.cover != item.original ? 24 : 0);
  }

  Entry? decorate(Entry item) {
    final title =
        !labelsConflict && WorkPresentation._generic.contains(item.label)
            ? label ?? item.label
            : item.label;
    final art = picturesConflict ? null : artwork;
    final better =
        art != null && (item.needsCover || _resolution(item) < _detail);
    if (!better && title == item.label) return null;
    final visual = better ? art : item;
    return Entry(item.url, visual.cover, title, Kind.album,
        chapter: item.chapter,
        readerLink: item.readerLink,
        topic: item.topic,
        original: visual.original ?? item.original,
        linkedThumbnail: visual.linkedThumbnail ?? item.linkedThumbnail,
        renditions: visual.renditions.choices.isEmpty
            ? item.renditions
            : visual.renditions);
  }
}
