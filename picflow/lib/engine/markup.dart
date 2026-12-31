import 'media_fields.dart';
import 'card_links.dart';
import 'mark_bindings.dart';
import 'players.dart';
import 'work_presentation.dart';
import 'anchor_target.dart';
import 'link_attributes.dart';
import 'access_page.dart';
import 'syndication.dart';
import 'fallback_media.dart';
import 'renditions.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart';
import 'addresses.dart';
import 'illustrations.dart';
import 'layout.dart';
import 'reading_links.dart';
import 'model.dart';
import 'navigation.dart';
import 'parent_links.dart';
import 'structured.dart';

final _taxonomy = RegExp(
    r'(?:^|[/_?&=-])(?:category|categories|cat|tag|genre|series|channel|topic|group|collection|archive|section|browse|sort|type|fid|forum)s?(?:$|[/_?&=.-])',
    caseSensitive: false);
final _ignoreLink = RegExp(
    r'^(?:首页|主页|返回|返回顶部|更多|联系我们|帮助|关于我们|注册|登录|分享|搜索|广告|语言|home|support|read more|back|contact(?: us)?|about(?: us)?|sign in|privacy|terms|feedback|settings|help|rss|share|search|download|menu|close|join|account|authors?)$',
    caseSensitive: false);
final _utility = RegExp(
    r'(?:^|/)(?:privacy|settings|terms|profile|about|account|cookies|contact|copyright|donate|disclaimer|comments?|reply|report|dmca|share|help|faq|sitemap|author|user|members?)(?:$|[./_-])',
    caseSensitive: false);
final _badHref = RegExp(r'^(?:#|javascript:|data:|mailto:|tel:|blob:)',
    caseSensitive: false);
final _poster = RegExp(
    r'(?:^|[ _-])(?:poster|cover|hero|featured-image|thumbnail)(?:$|[ _-])',
    caseSensitive: false);
final _hasNoscript = RegExp(r'<noscript\b', caseSensitive: false);
final _numeric = RegExp(r'^(?:#?\d+|[页頁]\s*\d+)$');

/// HTML and a user-requested browser snapshot enter through this same builder.
/// The returned value has no DOM objects, request headers or script bodies.
Source indexMarkup(Uri url, String html, {bool rendered = false}) {
  final doc = parse(html);
  final fallback = FallbackMedia();
  if (!rendered && html.contains(_hasNoscript)) fallback.recover(doc);
  final builder = _Builder(url, doc, rendered);
  final source = builder.build(partial: fallback.truncated);
  AccessPage.inspect(doc, source, builder.layout.metadata);
  return source;
}

class _Builder {
  final Uri url;
  final Document doc;
  final bool rendered;
  _Builder(this.url, this.doc, this.rendered);
  late final layout = Layout(doc, rendered: rendered, page: url);
  late final marks = rendered ? MarkBindings(doc) : null;
  late final parents = ParentLinks(url);
  late final navigation = NavigationIndex(url, layout.elements);
  late final Uri base = _documentBase();
  final _addresses = <String, Uri?>{};
  final _art = <Element, Artwork>{};
  final _covers = <Element, Artwork>{};
  final _titles = <Element, String>{};
  final _nodes = <Occurrence>[];
  final _cards = CardLinks();
  final _categories = <Element>{};
  final _movieCards = <Element>{};
  final _parts = <String, MediaSection>{};
  final _sections = <Uri, (int, String)>{};
  bool unresolvedVideo = false;

  Uri _documentBase() {
    final candidate = resolveWeb(url, layout.metadata.base);
    return candidate != null && candidate.origin == url.origin
        ? candidate
        : url;
  }

  Uri? resolve(String? raw) {
    if (raw == null || raw.length > 8192 || _badHref.hasMatch(raw.trimLeft())) {
      return null;
    }
    return _addresses.putIfAbsent(raw, () => resolveWeb(base, raw));
  }

  late final _links = AnchorIndex(base);
  Uri? _target(Element? anchor) => _links[anchor]?.url;

  void _collectArt() {
    for (final el in layout.targets) {
      if (layout.isFrame(el)) continue;
      if (layout.imagesOnly(el)) {
        if (el.localName != 'img') continue;
        final parent = layout.anchor(el);
        final link = _links[parent];
        if (link != null && !link.image) continue;
        final art = artwork(el, resolve, linked: link, anchor: parent);
        if (art != null && art.quality >= -40) _art[el] = art;
        continue;
      }
      if (PlayerHints.declared(el)) {
        final row = layout.card(el);
        if (row != null) {
          _movieCards.add(row);
          final poster =
              resolve(el.attributes['poster'] ?? el.attributes['data-poster']);
          if (poster != null && !directVideo(poster) && pageAllowed(poster)) {
            _covers.putIfAbsent(
                row,
                () => Artwork(poster, poster,
                    quality: 1, renditions: const Renditions.empty()));
          }
        }
      }
      if (el.localName == 'video') continue;
      if (LinkAttributes.gettable(el)) {
        final container = layout.card(el);
        final destination = _links[el];
        if (el.localName == 'option' && destination?.url == url) {
          navigation.currentOption(el, elementLabel(el));
        }
        if (destination != null &&
            destination.url != url &&
            destination.document &&
            destination.url.origin == url.origin) {
          final address = destination.url;
          final rel = (el.attributes['rel'] ?? '').toLowerCase().split(' ');
          final category =
              _taxonomy.hasMatch('${address.path}?${address.query}') ||
                  rel.contains('category') ||
                  rel.contains('tag');
          if (category) _categories.add(el);
          if (!layout.publication(el).auxiliary) {
            _cards.observe(el, container, address,
                directory: category || _utility.hasMatch(address.path));
          }
        }
      }
      final parent = layout.anchor(el);
      final art = artwork(el, resolve,
          linked: el == parent ? null : _links[parent], anchor: parent);
      if (art == null || art.quality < -40 && layout.marker(el) == null) {
        continue;
      }
      _art[el] = art;
      final label = compact(el.attributes['alt'] ?? el.attributes['title']);
      final card = layout.card(el);
      final owned = !layout.publication(el).auxiliary &&
          (parent == null ||
              !_categories.contains(parent) && !_cards.secondary(parent));
      if (owned) _cards.associate(parent, card, _target(parent));
      for (final slot in {parent, if (owned) card}.whereType<Element>()) {
        if ((_covers[slot]?.quality ?? -100) < art.quality) _covers[slot] = art;
        if (label.isNotEmpty) _titles.putIfAbsent(slot, () => label);
      }
    }
  }

  void _add(
      Element el, Entry entry, String origin, int quality, Set<String> evidence,
      {Uri? destination}) {
    final title = layout.topology.title(el);
    final features = layout.describe(el)
      ..add('origin:$origin')
      ..addAll(evidence);
    final publication = layout.publication(el);
    if (publication.auxiliary) {
      if (!features.contains('hint:auxiliary')) quality -= 30;
      features.add('hint:auxiliary');
    }
    if (entry.kind != Kind.album &&
        publication.body &&
        !features.contains('hint:auxiliary') &&
        !features.contains('hint:linked-card') &&
        !features.contains('hint:teaser') &&
        !features.contains('hint:artwork-only')) {
      features.add('section:body');
      entry = entry.inSection(publication.section(url));
    }
    if (title != null) {
      features.add(title.token);
      if (entry.kind != Kind.album && entry.section == null) {
        final section = _parts.putIfAbsent(
            title.token,
            () => MediaSection(title.caption,
                chapter:
                    ReadingLink.inspect(url, title.caption, chapterGroup: false)
                        .chapter));
        entry = entry.inSection(section);
      }
    }
    if (entry.topic case final type?) features.add(type.token);
    if (entry.chapter) features.add('hint:chapter');
    final marker = marks?.take(el, entry.kind);
    navigation.regions.record(el);
    _nodes.add(Occurrence(
        _nodes.length,
        entry,
        layout.area(el),
        quality,
        features
            .where((token) => token.length <= 192)
            .map(layout.intern)
            .toSet(),
        marker: marker,
        destination: destination,
        heading: title?.caption));
  }

  static final _coverFile =
      RegExp(r'(?:^|[-_.])cover(?:[-_.]|$)', caseSensitive: false);
  bool _bodyStarted = false;
  late final _title = compact(layout.metadata.title?.text ??
      (layout.metadata.heading == null
          ? null
          : elementLabel(layout.metadata.heading!)));
  late final _posterEntry = _sharingArt(_title);

  bool _smallLead(Element first) {
    int width(Element e) => int.tryParse(e.attributes['width'] ?? '') ?? 0;
    final size = width(first);
    if (size <= 0 || size > 640) return false;
    final following = _art.keys
        .skipWhile((e) => e != first)
        .skip(1)
        .where((e) => layout.publication(e).body)
        .take(3)
        .toList();
    if (following.length != 3) return false;
    if (following.every((e) => width(e) >= 2 * size)) return true;
    // A sharing image by itself is not proof of a cover. Require a
    // distinct increase in both dimensions across the next three frames.
    final height = dimension(first.attributes['height']);
    return _posterEntry?.url == _art[first]?.full &&
        height > 0 &&
        following.every((e) {
          final w = width(e), h = dimension(e.attributes['height']);
          // Compare the short and long edges across orientation changes.
          return w >= size * 1.65 && h >= height * 1.65 ||
              h >= size * 1.65 && w >= height * 1.65;
        });
  }

  void _picture(Element el, Artwork art) {
    final link = _links[layout.anchor(el)];
    final nested = link != null && link.url != url && !link.image;
    final caption = compact(el.attributes['alt'] ?? el.attributes['title']);
    final entry = Entry(
        art.full, art.cover, caption.isEmpty ? '图片' : caption, Kind.image,
        renditions: art.renditions,
        original: art.full != art.cover ? art.full : art.alternative,
        linkedThumbnail: art.linked ? art.cover : null);
    final first = !_bodyStarted && !nested && layout.publication(el).body;
    if (first) _bodyStarted = true;
    final parent = layout.anchor(el);
    final accessory = parent != null && _cards.secondary(parent);
    final owner =
        accessory || art.linked || !nested && layout.publication(el).body
            ? null
            : nested
                ? link.url
                : _cards.owner(layout.card(el));
    _add(
        el,
        entry,
        accessory ? 'accessory' : 'picture',
        art.quality + (nested ? -21 : 9),
        {
          if (first &&
              (_coverFile.hasMatch(art.full.pathSegments.lastOrNull ?? '') ||
                  _smallLead(el)))
            'hint:front-cover',
          if (accessory) 'hint:auxiliary',
          if (nested) 'hint:linked-card' else 'hint:standalone',
          if (_cards.hasWork(layout.card(el)) &&
              !art.linked &&
              (nested || !layout.publication(el).body))
            'hint:in-work',
          if (_poster.hasMatch(el.className) ||
              el.attributes['itemprop'] == 'thumbnailUrl')
            'hint:artwork-only',
          if (art.linked) 'hint:original',
          if (art.full.path.toLowerCase().endsWith('.gif')) 'hint:gif',
          if (art.width >= 640) 'hint:large',
          if (el.localName == 'figure' || el.parent?.localName == 'figure')
            'hint:figure',
        },
        destination: owner);
  }

  void _video(Element el) {
    final card = layout.card(el);
    final teaser = PlayerHints.teaser(el, card: _cards.hasWork(card));
    final sources = videoSources(el, resolve)
        .where((source) => source.url != url)
        .toList(growable: false);
    if (sources.isEmpty) {
      if (!teaser) unresolvedVideo = true;
      return;
    }
    final target = sources.first.url;
    final poster =
        resolve(el.attributes['poster'] ?? el.attributes['data-poster']);
    final thumbnail =
        poster != null && pageAllowed(poster) && !directVideo(poster)
            ? poster
            : _covers[card]?.cover;
    final label =
        compact(el.attributes['title'] ?? el.attributes['aria-label']);
    _add(
        el,
        Entry(target, thumbnail ?? target,
            label.isEmpty ? (teaser ? '视频预览' : '视频') : label, Kind.video,
            streams: sources),
        teaser ? 'teaser' : 'video',
        teaser ? -35 : 48,
        {
          if (thumbnail != null) 'hint:cover',
          if (teaser) 'hint:teaser',
        });
  }

  void _frame(Element el) {
    final target = PlayerHints.playerPage(el, url, resolve);
    if (target == null) return;
    final title = compact(el.attributes['title']);
    if (directVideo(target)) {
      _add(el, Entry(target, target, title.isEmpty ? '视频' : title, Kind.video),
          'video', 42, {'hint:frame'});
      return;
    }
    final shape = RouteShape(target);
    _add(
        el,
        Entry(target, target, title.isEmpty ? '本站播放页' : title, Kind.album,
            topic: WorkTopic.films, readerLink: true),
        'player',
        32,
        {
          'hint:reader',
          'hint:frame',
          'path:${shape.pattern}',
          if (shape.family.isNotEmpty) 'family:${shape.family}'
        });
  }

  // Some cover links contain only a status badge. Prefer the associated
  // image title so the work remains identifiable without its thumbnail.
  static final _statusOnly = RegExp(
      r'^(?:已完[结結]|[连連][载載]中|更新中|完[结結]|ongoing|completed|new)$',
      caseSensitive: false);

  void _anchor(Element el) {
    final target = _links[el];
    if (target == null || target.url == url) return;
    final uri = target.url;
    if (el.localName == 'button') {
      if (pageAllowed(uri, from: url) && documentLink(uri)) {
        final label = elementLabel(el);
        navigation.add(el, uri, label.isEmpty ? '加载更多' : label, loadMore: true);
      }
      return;
    }
    final ownTitle = elementLabel(el);
    final row = layout.card(el);
    final primary = _cards.owns(row, uri);
    final auxiliary = _cards.secondary(el);
    final cover = _covers[el] ?? (primary ? _covers[row] : null);
    final caption = _titles[el] ?? (primary ? _titles[row] : null) ?? '';
    final title = ownTitle.isEmpty ||
            (caption.isNotEmpty && _statusOnly.hasMatch(ownTitle))
        ? caption
        : ownTitle;
    final movie = target.film;
    if (movie != null || target.image) {
      final film = movie != null;
      if (!film && cover?.full == uri && layout.marker(el) == null) return;
      _add(
          el,
          Entry(
              uri,
              cover?.cover ?? uri,
              title.isEmpty ? (film ? '视频' : '图片') : title,
              film ? Kind.video : Kind.image,
              streams: movie == null ? const [] : [movie],
              original: !film && cover != null ? uri : null,
              renditions: cover?.renditions ?? const Renditions.empty(),
              linkedThumbnail: cover?.cover),
          film ? 'video' : 'picture',
          film ? 37 : 21,
          {
            'hint:standalone',
            'hint:original',
            if (cover != null) 'hint:cover'
          });
      return;
    }
    if (!documentLink(uri) || uri.origin != url.origin) return;
    if (parents.record(el, uri, title)) {
      if (title.isNotEmpty) _sections[uri] = (5, title);
      return;
    }
    final reading = ReadingLink.inspect(uri, title,
        chapterGroup: layout.chapterGroup(el),
        illustratedCard: cover != null || primary);
    if (navigation.add(el, uri, title, chapter: reading.chapter)) return;
    final area = layout.area(el);
    if (_utility.hasMatch(uri.path) ||
        title.isEmpty && cover == null ||
        _ignoreLink.hasMatch(title) && cover == null) return;
    final chapter = reading.chapter;
    final tax = _categories.contains(el);
    final menu = area == Area.menu;
    final number = _numeric.hasMatch(title);
    final shape = RouteShape(uri);
    if (!chapter &&
        !reading.reader &&
        !number &&
        title.isNotEmpty &&
        area != Area.footer &&
        (menu || tax || area == Area.sidebar && cover == null)) {
      final score = menu
          ? 4
          : tax
              ? 3
              : 2;
      if ((_sections[uri]?.$1 ?? 0) < score) _sections[uri] = (score, title);
    }
    final label = title.isEmpty ? '作品' : title;
    _add(
        el,
        Entry(uri, cover?.cover ?? uri, label, Kind.album,
            chapter: chapter,
            readerLink: reading.reader,
            topic: WorkTopic.observe(uri,
                    declared: el.attributes['data-media-type'] ??
                        el.attributes['data-type'] ??
                        el.attributes['itemtype']) ??
                (primary && _movieCards.contains(row) ? WorkTopic.films : null),
            renditions: cover?.renditions ?? const Renditions.empty(),
            original:
                cover?.full != cover?.cover ? cover?.full : cover?.alternative),
        auxiliary && !reading.reader && !chapter ? 'accessory' : 'link',
        (cover != null ? 23 : 0) +
            (_cards.keyLink(row, uri) ? 10 : 0) +
            (auxiliary ? -36 : 0) +
            (chapter ? 35 : 0) +
            (reading.reader ? 54 : 0) +
            (number ? -8 : 4) +
            (tax ? -12 : 0),
        {
          if (cover != null) 'hint:cover',
          if (number) 'hint:number',
          if (auxiliary && !reading.reader && !chapter) 'hint:auxiliary',
          if (primary) 'hint:card-owner',
          if (clientRoute(uri)) 'hint:browser',
          if (tax && !chapter && !reading.reader) 'hint:section',
          if (reading.reader) 'hint:reader',
          if (shape.family.isNotEmpty) 'family:${shape.family}',
          'path:${shape.pattern}',
          if (el.parent?.localName?.startsWith('h') == true) 'hint:heading'
        });
  }

  /// OpenGraph art represents a work. It must never enter the document as
  /// an extra page of the album or as proof that the body was extracted.
  Entry? _sharingArt(String title) {
    final images = <Uri, int>{};
    Uri? latest;
    for (final meta in layout.metadata.artwork) {
      final values = meta.attributes;
      final key = (values['property'] ?? values['name'] ?? values['rel'])
          ?.toLowerCase();
      if (key == 'og:image:width' && latest != null) {
        final width = dimension(values['content']);
        if (width > 0) images[latest] = width;
      }
      if (!const {
        'og:image',
        'og:image:url',
        'og:image:secure_url',
        'twitter:image',
        'twitter:image:src',
        'image_src'
      }.contains(key)) continue;
      final uri = resolve(values['content'] ?? values['href']);
      if (uri == null || !pageAllowed(uri) || directVideo(uri) || uri == url) {
        continue;
      }
      latest = uri;
      images.putIfAbsent(uri, () => 0);
      if (images.length >= 12) break;
    }
    if (images.isEmpty) return null;
    // Different og:image records can represent different photos. Use one
    // preview, never a srcset stitched together from unrelated images.
    final preferred = images.keys
        .firstWhere((u) => images[u]! >= 640, orElse: () => images.keys.first);
    return Entry(preferred, preferred, title, Kind.image);
  }

  Source build({bool partial = false}) {
    _collectArt();
    final metadata = layout.metadata;
    for (final link in metadata.links) {
      if (!link.rel.contains('next')) continue;
      final head = link.node;
      final uri = _target(head);
      if (uri != null &&
          uri.origin == url.origin &&
          uri != url &&
          documentLink(uri) &&
          !subscriptionAction(uri)) {
        navigation.add(head, uri, '下一页');
      }
    }
    for (final el in layout.targets) {
      // Ignore malformed individual links, retaining the rest of the page.
      try {
        if (layout.isFrame(el)) {
          _frame(el);
          continue;
        }
        if (layout.imagesOnly(el)) {
          if (_art[el] case final art?) _picture(el, art);
          continue;
        }
        if (PlayerHints.declared(el)) _video(el);
        if (LinkAttributes.gettable(el)) _anchor(el);
        if (_art[el] case final art?) _picture(el, art);
      } on FormatException {
        continue;
      }
    }
    marks?.complete();
    for (final cursor in layout.cursors.entries) {
      final destination = resolveNavigation(base, cursor.value);
      if (destination != null) navigation.collection(cursor.key, destination);
    }
    for (final declaration in metadata.links) {
      final item = declaration.node;
      final target = resolve(item.attributes['href']);
      if (target != null && target.origin == url.origin) {
        parents.record(item, target, item.attributes['title'] ?? '');
      }
    }
    final declared =
        StructuredReader(url, resolve, _nodes, parents: parents, base: base)
          ..read(layout);
    WorkPresentation.enrich(_nodes);
    final sections = <String, String>{...declared.directories};
    for (final declaration in metadata.links) {
      if (!declaration.rel.contains('alternate')) continue;
      final link = declaration.node;
      final mime =
          link.attributes['type']?.split(';').first.trim().toLowerCase();
      if (!Syndication.formats.contains(mime) && mime != 'application/json') {
        continue;
      }
      final uri = resolve(link.attributes['href']);
      if (uri == null || !pageAllowed(uri, from: url)) continue;
      final name = compact(link.attributes['title']);
      final label = switch (mime) {
        'application/rss+xml' || 'application/rdf+xml' => 'RSS',
        'application/atom+xml' => 'Atom',
        _ => 'JSON',
      };
      sections['$uri'] = name.isEmpty ? '站点订阅源 · $label' : '$name · $label';
    }
    for (final score in [5, 4, 3, 2]) {
      for (final entry in _sections.entries) {
        if (entry.value.$1 == score) sections['${entry.key}'] = entry.value.$2;
      }
    }
    return Source(url,
        title: _title.isEmpty ? url.host : _title,
        surface: rendered ? Surface.rendered : Surface.html,
        poster: _posterEntry,
        nodes: _nodes,
        navigation: [...navigation.links, ...declared.navigation],
        parents: parents.finish(),
        sections: sections,
        embeddedPlayer:
            unresolvedVideo || layout.embedded || declared.embeddedPlayer,
        interactive: declared.interactive ||
            layout.interactive ||
            (_nodes.isEmpty && metadata.hasScript),
        truncated: partial ||
            metadata.truncated ||
            layout.truncated ||
            declared.truncated);
  }
}
