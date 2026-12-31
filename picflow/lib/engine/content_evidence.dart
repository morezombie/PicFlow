import 'induction.dart';
import 'model.dart';
import 'plan.dart';

/// Facts about a projected group before it competes with the other groups.
/// The search, editor and batch planner interpret the same evidence.
class ContentEvidence {
  final bool inferred;
  final bool supporting, navigation, repeatedWorks, artwork, oneImage;
  final bool direct, declared, player, chapters, continuous, reader;
  final bool matchesCover, weakLocation, teaser;
  const ContentEvidence._({
    required this.supporting,
    required this.inferred,
    required this.teaser,
    required this.navigation,
    required this.repeatedWorks,
    required this.artwork,
    required this.oneImage,
    required this.direct,
    required this.declared,
    required this.player,
    required this.chapters,
    required this.reader,
    required this.continuous,
    required this.matchesCover,
    required this.weakLocation,
  });

  // Some article galleries wrap every full-sized picture in a link to
  // its attachment page. They are still a sequence of inline images.
  static bool inlineGallery(Proposal group) =>
      group.stage == Stage.pictures &&
      group.items.length >= 3 &&
      group.result.hits.every((hit) =>
          (hit.area == Area.main || hit.area == Area.article) &&
          hit.has('schema:articlebody') &&
          hit.has('schema:contenturl') &&
          hit.has('hint:large') &&
          !hit.has('hint:artwork-only') &&
          !hit.has('schema:thumbnailurl'));

  factory ContentEvidence.of(Source source, Proposal group, {Entry? parent}) {
    final hits = group.result.hits;
    final images = group.stage == Stage.pictures;
    final single = images && group.items.length == 1;
    final picture = single ? group.items.single : null;
    final ownerImages = <Uri>{
      if (parent != null && !parent.needsCover) parent.cover,
      if (parent?.original != null) parent!.original!,
      if (parent != null)
        for (final other in parent.renditions.choices) other.url,
    };
    final cardOnly = images &&
        !inlineGallery(group) &&
        hits.every((hit) =>
            !hit.has('hint:original') &&
            (hit.has('hint:linked-card') ||
                hit.has('hint:artwork-only') ||
                hit.has('schema:thumbnailurl') ||
                hit.has('hint:in-work') && !hit.has('hint:standalone')));
    final matched = picture != null &&
        (ownerImages.contains(picture.url) ||
            ownerImages.contains(picture.cover) ||
            picture.linkedThumbnail != null &&
                ownerImages.contains(picture.linkedThumbnail));
    return ContentEvidence._(
      inferred: hits.any((node) => node.has('hint:column')),
      teaser: hits.every((node) => node.has('hint:teaser')),
      supporting: hits.every((h) =>
          h.has('hint:auxiliary') ||
          const {Area.sidebar, Area.related, Area.footer}.contains(h.area) ||
          h.area == Area.menu &&
              !(group.branches &&
                  (h.has('hint:chapter') || h.has('hint:reader')))),
      reader: group.branches && hits.every((h) => h.has('hint:reader')),
      navigation: group.branches && hits.every((h) => h.has('hint:section')),
      repeatedWorks: group.branches &&
          group.items.length >= 2 &&
          (group.score >= 37 || hits.every((n) => n.has('hint:cover'))),
      artwork: cardOnly,
      oneImage: single,
      direct: source.surface == Surface.direct,
      declared: hits.any((h) => h.has('hint:structured')),
      player: source.embeddedPlayer,
      chapters: group.stage == Stage.chapters,
      continuous: group.result.next != null,
      matchesCover: matched,
      weakLocation: single &&
          source.poster?.url == picture?.url &&
          !hits.any((h) => h.has('hint:original') || h.has('hint:figure')),
    );
  }

  bool get incidental => supporting || navigation || artwork || teaser;
  bool get sparse => oneImage && !continuous && !direct;
  bool get suspectPoster =>
      oneImage &&
      !direct &&
      !continuous &&
      (matchesCover || weakLocation || artwork || player);

  String? get warning {
    if (inferred) return '从同一列地址推测出这组媒体。请确认是正文，若看见缩略图，可换一组。';
    if (teaser) return '这组视频更像卡片的预览短片，可尝试进入作品找正片。';
    if (supporting) return '这组内容在推荐区或导航区，请确认范围。';
    if (artwork) return '这里更像作品封面。可回到栏目并进入一件作品。';
    if (matchesCover && sparse) return '这张图与入口封面相同，可能还需要进入正文。';
    if (weakLocation && sparse) return '只找到与分享海报相同的图片，请确认是否还有正文。';
    if (player && sparse) return '这张图可能是播放器海报。可尝试选视频或打开原网页。';
    if (sparse) return '仅找到一张图。如果这是图集，可进入作品、重选范围或设置翻页。';
    return null;
  }
}
