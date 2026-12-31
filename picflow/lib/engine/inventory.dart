part of 'model.dart';

/// Counts describe observed elements before selecting a region. They are not
/// site totals. Keep this value small enough to attach to a failed read,
/// without retaining a DOM, selectors, request details or private URLs.
class Inventory {
  final Surface surface;
  final int links, pictures, movies, previews, chapters, controls;
  final bool partial, interactive, embedded;
  final int teasers, players;
  const Inventory._(
      this.surface,
      this.links,
      this.pictures,
      this.movies,
      this.previews,
      this.chapters,
      this.controls,
      this.partial,
      this.interactive,
      this.embedded,
      this.teasers,
      this.players);

  factory Inventory.of(Source page) {
    var links = 0, pictures = 0, movies = 0, previews = 0, chapters = 0;
    var teasers = 0, players = 0;
    for (final node in page.nodes) {
      switch (node.entry.kind) {
        case Kind.album:
          links++;
          if (node.has('hint:chapter')) chapters++;
          if (node.has('hint:frame')) players++;
          break;
        case Kind.image:
          pictures++;
          if (!node.has('hint:original') &&
              (node.has('hint:linked-card') ||
                  node.has('hint:artwork-only') ||
                  node.has('schema:thumbnailurl'))) previews++;
          break;
        case Kind.video:
          if (node.has('hint:teaser')) {
            teasers++;
          } else {
            movies++;
          }
          break;
      }
    }
    return Inventory._(
        page.surface,
        links,
        pictures,
        movies,
        previews,
        chapters,
        page.navigation.length,
        page.truncated,
        page.interactive,
        page.embeddedPlayer,
        teasers,
        players);
  }

  String get sourceName => switch (surface) {
        Surface.html => '网页文档',
        Surface.rendered => '浏览器中的页面',
        Surface.structured => '结构化订阅源',
        Surface.direct => '媒体直链',
      };

  String get description => [
        '$links 个链接',
        '$pictures 个图片元素',
        '$movies 个视频条目',
        if (teasers > 0) '$teasers 个视频预览',
        if (players > 0) '$players 个站内播放入口',
        if (controls > 0) '$controls 个翻页候选',
      ].join(' · ');

  String? get caution {
    if (partial) return '页面较大，只读取了部分内容。';
    if (movies == 0 && players > 0) return '可进入本站播放页继续寻找视频。';
    if (movies == 0 && teasers > 0) return '只看到视频预览，可选择作品进入播放页。';
    if (movies == 0 && embedded) return '网页内有嵌入内容，未找到独立的视频地址。';
    if (pictures > 0 && pictures == previews) return '目前看到的图片都像封面。可以再进入一件作品。';
    if (chapters > 0 && pictures == 0) return '这里有章节链接。进入其中一章后再选正文。';
    if (interactive) return '原网页可能还会加载其他内容。';
    return null;
  }
}
