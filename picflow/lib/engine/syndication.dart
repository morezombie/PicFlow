import 'media_fields.dart';
import 'chapter_order.dart';
import 'feed_body.dart';
import 'package:xml/xml.dart';
import 'addresses.dart';
import 'layout.dart';
import 'model.dart';
import 'renditions.dart';
import 'streams.dart';

/// RSS, Media RSS and Atom are input formats. They all produce the same
/// occurrences, directory entries and explicit continuations as an HTML page.
class Syndication {
  static const formats = {
    'application/rss+xml',
    'application/atom+xml',
    'application/feed+json',
    'application/rdf+xml'
  };
  static final _feed = RegExp(
      r'^(?:\uFEFF?\s*)(?:<\?[^>]*>\s*|<!--[\s\S]*?-->\s*)*<(?:[\w.-]+:)?(?:rss|feed|rdf)\b',
      caseSensitive: false);
  static final _dtd =
      RegExp(r'<!\s*(?:DOCTYPE|ENTITY)\b', caseSensitive: false);
  final Uri here;
  final _nodes = <Occurrence>[];
  final _pages = <Uri, PageLink>{};
  final _seen = <(String, Kind, Uri)>{};
  final _body = FeedBody();
  MediaSection? _section;
  bool _truncated = false;
  Syndication._(this.here);

  static Source? document(Uri url, String text) {
    final start = text.length <= 4096 ? text : text.substring(0, 4096);
    if (!_feed.hasMatch(start)) return null;
    if (_dtd.hasMatch(text)) throw const FormatException('不支持带外部声明的订阅源。');
    try {
      return Syndication._(url)._read(XmlDocument.parse(text).rootElement);
    } on XmlException {
      throw const FormatException('订阅源格式不完整，请改选网站的栏目页。');
    }
  }

  static String _tag(XmlElement el) => el.name.local.toLowerCase();
  static Iterable<XmlElement> _children(XmlElement el, String tag) =>
      el.children.whereType<XmlElement>().where((e) => _tag(e) == tag);
  static String _label(XmlElement el, String name) =>
      compact(_children(el, name).firstOrNull?.innerText);
  Uri? _link(Uri base, String? value) {
    final url = resolveWeb(base, value);
    return url != null && pageAllowed(url) ? url : null;
  }

  Uri _base(XmlElement el, Uri parent) {
    final candidate = _link(parent, el.getAttribute('xml:base'));
    return candidate != null && candidate.origin == here.origin
        ? candidate
        : parent;
  }

  Source _read(XmlElement root) {
    final channel = _children(root, 'channel').firstOrNull ?? root;
    final title = _label(channel, 'title');
    final rootBase = _base(root, here);
    final base = identical(channel, root) ? rootBase : _base(channel, rootBase);
    for (final link in _children(channel, 'link')) {
      if (link.getAttribute('rel')?.toLowerCase() != 'next') continue;
      final uri = _link(_base(link, base), link.getAttribute('href'));
      if (uri == null || uri == here || uri.origin != here.origin) continue;
      _pages[uri] = PageLink(uri, '下一页', Landmark.next, 100,
          const {'nav:cursor', 'nav:rel', 'nav:forward', 'axis:feed'});
    }
    final parent = _tag(root) == 'rdf' ? root : channel;
    for (final item in parent.children.whereType<XmlElement>()) {
      if (!const {'item', 'entry'}.contains(_tag(item))) continue;
      if (_nodes.length >= 32000) {
        _truncated = true;
        break;
      }
      _entry(item, _base(item, identical(parent, root) ? rootBase : base));
    }
    if (_nodes.isEmpty) throw const FormatException('订阅源没有可读取的本站作品或媒体附件。');
    return Source(here,
        title: title.isEmpty ? here.host : title,
        surface: Surface.structured,
        form: PageForm.feed,
        nodes: _nodes,
        navigation: _pages.values,
        truncated: _truncated || _body.truncated);
  }

  void _emit(Entry entry, String role, {int quality = 36}) {
    if (_nodes.length >= 32000) {
      _truncated = true;
      return;
    }
    if (!_seen.add((role, entry.kind, entry.url))) return;
    entry = entry.inSection(_section);
    final shape = RouteShape(entry.url);
    final ordinal =
        entry.kind == Kind.album ? ChapterNumber.parse(entry.label) : null;
    _nodes.add(Occurrence(_nodes.length, entry, Area.main, quality, {
      'origin:$role',
      'area:main',
      'hint:structured',
      'hint:syndicated',
      if (ordinal != null && ordinal.unit != 'number') 'hint:chapter',
      if (entry.topic case final topic?) topic.token,
      if (entry.cover != entry.url) 'hint:cover',
      if (entry.kind == Kind.album && shape.family.isNotEmpty)
        'family:${shape.family}',
      if (entry.kind == Kind.album) 'path:${shape.pattern}',
    }));
  }

  void _entry(XmlElement item, Uri base) {
    final title = _label(item, 'title');
    final label = title.isEmpty ? '作品' : title;
    _section = title.isEmpty ? null : MediaSection(title);
    Uri? landing, poster;
    var landingScore = 0, posterScore = -1000000;
    void considerPoster(XmlElement? image, Uri parent) {
      if (image == null) return;
      final artBase = _base(image, parent);
      final child = _children(image, 'url').firstOrNull;
      final url = _link(
          child == null ? artBase : _base(child, artBase),
          image.getAttribute('url') ??
              image.getAttribute('href') ??
              image.getAttribute('src') ??
              child?.innerText);
      if (url == null || directVideo(url)) return;
      final w = dimension(image.getAttribute('width'));
      final score = w == 0
          ? -2500
          : w >= 640
              ? 100000 - w
              : w;
      if (score > posterScore) {
        poster = url;
        posterScore = score;
      }
    }

    // Keep attachment order even when an entry mixes grouped encodings
    // with single enclosures. Relative links belong to the declaring node.
    final attachments = <XmlElement>[];
    final descriptions = <({String body, Uri? base})>[];
    for (final child in item.children.whereType<XmlElement>()) {
      switch (_tag(child)) {
        case 'link':
          final rel =
              (child.getAttribute('rel') ?? 'alternate').trim().toLowerCase();
          if (rel == 'enclosure') {
            attachments.add(child);
            break;
          }
          if (rel != 'alternate') break;
          final candidate = _link(_base(child, base),
              child.getAttribute('href') ?? child.innerText);
          if (candidate == null || candidate == here) break;
          final type = mediaType(child.getAttribute('type'));
          if (imageMime(type) || videoMime(type)) {
            attachments.add(child);
            break;
          }
          if (type != null &&
              type.isNotEmpty &&
              type != 'text/html' &&
              type != 'application/xhtml+xml') break;
          final score =
              candidate.origin == here.origin && documentLink(candidate)
                  ? 3
                  : directVideo(candidate) || directPicture(candidate)
                      ? 2
                      : 1;
          if (score > landingScore) {
            landing = candidate;
            landingScore = score;
          }
          break;
        case 'enclosure':
          attachments.add(child);
          break;
        case 'thumbnail':
        case 'image':
          considerPoster(child, base);
          break;
        case 'group':
          attachments.add(child);
          final groupBase = _base(child, base);
          for (final preview in _children(child, 'thumbnail')) {
            considerPoster(preview, groupBase);
          }
          break;
        case 'content':
          if (child.getAttribute('url') != null ||
              child.getAttribute('src') != null) {
            attachments.add(child);
            break;
          }
          _collectText(child, descriptions, base);
          break;
        case 'description':
        case 'summary':
        case 'encoded':
          _collectText(child, descriptions, base);
          break;
      }
    }
    if (landingScore < 2) {
      final identifier = _children(item, 'guid').firstOrNull;
      if (identifier != null &&
          identifier.getAttribute('isPermaLink') != 'false' &&
          identifier.innerText.trim().startsWith('https://')) {
        landing =
            _link(_base(identifier, base), identifier.innerText) ?? landing;
      }
    }
    final owner = _tag(item) != 'entry' &&
            landing != null &&
            landing.origin == here.origin
        ? landing
        : base;
    Entry? artwork;
    for (final description in descriptions) {
      for (final entry in _body.extract(
          description.body, description.base ?? owner, label, poster)) {
        if (entry.kind == Kind.image) {
          artwork ??= entry;
          poster ??= entry.cover;
        }
        _emit(entry, 'feed-body',
            quality: entry.kind == Kind.video
                ? 36
                : landing == null
                    ? 32
                    : 11);
      }
    }
    for (final asset in attachments) {
      final group = _tag(asset) == 'group';
      final parts = group ? _children(asset, 'content') : [asset];
      final cover =
          _media(parts, group ? _base(asset, base) : base, poster, label);
      artwork ??= cover;
      poster ??= cover?.cover;
    }
    if (landing == null || landing == here) return;
    if (directVideo(landing) || directPicture(landing)) {
      _emit(
          Entry(landing, poster ?? landing, label,
              directVideo(landing) ? Kind.video : Kind.image),
          'feed-asset');
    } else if (landing.origin == here.origin && documentLink(landing)) {
      final visual = artwork?.cover == poster ? artwork : null;
      _emit(
          Entry(landing, poster ?? landing, label, Kind.album,
              topic: WorkTopic.observe(landing),
              original: visual?.original,
              renditions: visual?.renditions ?? const Renditions.empty()),
          'feed',
          quality: 32);
    }
  }

  void _collectText(XmlElement child,
      List<({String body, Uri? base})> descriptions, Uri base) {
    final text = child.children.whereType<XmlElement>().isEmpty
        ? child.innerText
        : child.innerXml;
    descriptions.add((
      body: text,
      base: child.getAttribute('xml:base') == null ? null : _base(child, base)
    ));
  }

  Entry? _media(
      Iterable<XmlElement> assets, Uri base, Uri? poster, String title) {
    final streams = <MovieSource>[];
    final images = <Rendition>[];
    for (final asset in assets) {
      final link = _link(
          _base(asset, base),
          asset.getAttribute('url') ??
              asset.getAttribute('href') ??
              asset.getAttribute('src'));
      if (link == null) continue;
      final type = asset.getAttribute('type')?.toLowerCase() ?? '';
      final medium = asset.getAttribute('medium')?.toLowerCase();
      if (videoMime(type) || medium == 'video' || directVideo(link)) {
        final stream = MovieSource.parse(link,
            type: type, height: dimension(asset.getAttribute('height')));
        if (stream != null) streams.add(stream);
      } else if (imageMime(type) || medium == 'image' || directPicture(link)) {
        final width = dimension(asset.getAttribute('width'));
        images
            .add(Rendition(link, width > 0 ? width : 720, declared: width > 0));
      }
    }
    if (streams.isNotEmpty) {
      final ranked = MovieSource.rank(streams);
      final best = ranked.first.url;
      _emit(Entry(best, poster ?? best, title, Kind.video, streams: ranked),
          'feed-asset',
          quality: 48);
    }
    if (images.isNotEmpty) {
      images.sort((a, b) => b.width.compareTo(a.width));
      final best = images.first.url;
      final image = Entry(best, best, title, Kind.image,
          original: best, renditions: Renditions.published(images, full: best));
      _emit(image, 'feed-asset', quality: 44);
      return image;
    }
    return null;
  }
}
