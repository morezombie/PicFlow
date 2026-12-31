import 'media_fields.dart';
import 'public_record.dart';
import 'publication_resources.dart';
import 'package:html/parser.dart' show parseFragment;
import 'section_titles.dart';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:html/dom.dart';
import 'addresses.dart';
import 'declared_media.dart';
import 'linked_data.dart';
import 'link_attributes.dart';
import 'microdata.dart';
import 'feed_body.dart';
import 'renditions.dart';
import 'streams.dart';
import 'layout.dart';
import 'model.dart';
import 'parent_links.dart';
import 'published_page.dart';

part 'structured_schema.dart';
part 'media_columns.dart';
part 'video_metadata.dart';
part 'structured_collections.dart';
part 'structured_record.dart';
part 'structured_chapters.dart';
part 'structured_sections.dart';

/// Data-only formats. Never evaluate page scripts or collect unrelated URLs
/// from analytics, user profiles, publisher metadata or an embed URL.
class StructuredReader {
  final Uri here;
  final Resolver resolve;
  final Uri navigationBase;
  final List<Occurrence> out;
  final ParentLinks parents;
  StructuredReader(this.here, this.resolve, this.out,
      {ParentLinks? parents, Uri? base})
      : navigationBase = base ?? here,
        parents = parents ?? ParentLinks(here);
  SectionTitle? _rail;
  int _railCount = 0;
  final directories = <String, String>{};
  String _namespace(String origin) =>
      _rail == null ? origin : 'rail-${_rail!.token}-$origin';
  int _budget = 32000;
  bool truncated = false;
  bool _resourceDocument = false;
  String? _resourceTitle;
  bool interactive = false;
  bool embeddedPlayer = false;
  final navigation = <PageLink>[];
  late final _media = DeclaredMedia(_url);
  final _bodies = FeedBody();
  final _seen = <(String, Kind, Uri)>{};
  bool get _full {
    if (_budget > 0 && out.length < 32000) return false;
    truncated = true;
    return true;
  }

  static Source document(Uri url, Object? data) {
    final nodes = <Occurrence>[];
    final reader =
        StructuredReader(url, (value) => resolveWeb(url, value), nodes);
    final links = <PageLink>[];
    var title = url.host;
    if (data is Map) {
      if (!publicRecord(data)) throw const FormatException('没有可读取的公开内容。');
      final label = data['title'];
      if (label is String && label.trim().isNotEmpty) title = compact(label);
      if (label is Map) title = _Records._title(data) ?? title;
      if (data['@type'] != null || data['@graph'] != null) {
        reader._schema(data, 0);
      }
      final items = data['items'];
      final feed = items is List &&
          (data['version'] != null ||
              data['feed_url'] != null ||
              items.take(8).whereType<Map>().any((row) =>
                  row.containsKey('content_html') ||
                  row.containsKey('attachments') ||
                  row.containsKey('content_text')) ||
              items.firstOrNull is String);
      reader._manifest(data, 0, skipItems: feed);
      if (!feed &&
          data['@type'] == null &&
          (data['content_html'] is String ||
              data['content'] is Map && data['content']['rendered'] is String ||
              data['source_url'] is String &&
                  DeclaredMedia.mime(data) != null ||
              data['attachments'] is List)) {
        reader._record(data, 'article');
      }
      if (feed) {
        reader._feed(data['items'] as List);
        final continuation = PublishedPage.of(data, url);
        reader.interactive |= continuation.unresolved;
        if (continuation.link case final link?) links.add(link);
      }
    } else if (data is List) {
      if (data.any((row) =>
          row is Map &&
          (row.containsKey('@type') || row.containsKey('@graph')))) {
        reader._schema(data, 0);
      } else {
        reader._feed(data);
      }
    }
    if (title == url.host) title = reader._resourceTitle ?? title;
    if (nodes.isEmpty &&
        reader.directories.isEmpty &&
        !reader._resourceDocument &&
        !reader._full) {
      _MediaColumns(reader).inspect(data);
    }
    if (nodes.isEmpty && reader.directories.isEmpty) {
      throw const FormatException('此页只提供数据，未识别出公开的作品或媒体字段。');
    }
    return Source(url,
        title: title,
        surface: Surface.structured,
        nodes: nodes,
        navigation: [...links, ...reader.navigation],
        parents: reader.parents.finish(),
        sections: reader.directories,
        interactive: reader.interactive,
        embeddedPlayer: reader.embeddedPlayer,
        truncated: reader.truncated);
  }

  void _feed(List data) {
    for (final row in data) {
      if (_full) break;
      _budget--;
      _record(row, 'feed');
    }
  }

  void read(Layout layout) {
    final metadata = layout.metadata;
    for (final item in metadata.manifests) {
      if (_full) break;
      try {
        final decoded = jsonDecode(item.value);
        final key = item.key == 'gallery' ? 'images' : item.key;
        _manifest(decoded is List ? {key: decoded} : decoded, 0);
      } on FormatException {
        continue;
      }
    }
    for (final script in metadata.scripts) {
      if (_full) break;
      final raw = script.node.text;
      if (raw.isEmpty) continue;
      if (raw.length > 3000000) {
        truncated = true;
        continue;
      }
      try {
        final data = jsonDecode(raw);
        if (script.schema) {
          _schema(data, 0);
        } else {
          _manifest(data, 0);
        }
      } on FormatException {
        // One malformed declaration must not discard the visible document.
      }
    }
    if (!_full && layout.hasMicrodata) {
      final items = Microdata(layout);
      truncated |= items.truncated;
      if (items.roots.isNotEmpty) {
        _microdata = true;
        _schema(items.roots, 0);
        _microdata = false;
      }
    }
    _readHead(metadata.videoFacts);
  }

  Uri? _url(dynamic raw) {
    for (var i = 0; i < 4; i++) {
      if (raw is List) {
        raw = raw.firstOrNull;
      } else if (raw is Map) {
        raw = raw['contentUrl'] ??
            raw['source_url'] ??
            raw['url'] ??
            raw['src'] ??
            raw['file'];
      } else {
        break;
      }
    }
    if (raw is! String || raw.length > 8192 || raw.startsWith('_:')) {
      return null;
    }
    final uri = resolve(raw);
    return uri != null && !subscriptionAction(uri) ? uri : null;
  }

  bool _microdata = false;

  void _add(Uri uri, Kind kind, String origin,
      {String? title,
      Uri? thumb,
      bool chapter = false,
      bool player = false,
      MediaSection? section,
      String? topic,
      Map? metadata,
      ImageRecord? picture,
      List<MovieSource> streams = const []}) {
    if (metadata != null && picture == null) {
      if (kind == Kind.image) {
        picture = _media.photo(metadata, primary: uri, thumb: thumb);
      } else if (kind == Kind.album && thumb != null) {
        picture = _media.photo(metadata, primary: thumb);
      }
    }
    if (picture != null) {
      if (kind == Kind.image) {
        uri = picture.primary;
        thumb = picture.thumbnail;
      } else if (kind == Kind.album) {
        thumb = picture.thumbnail ?? picture.primary;
      }
    }
    if (_microdata) origin = 'micro-$origin';
    origin = _namespace(origin);
    if (_full ||
        uri == here ||
        !_seen.add((origin, kind, uri)) ||
        subscriptionAction(uri)) return;
    if (kind == Kind.album &&
        (!pageAllowed(uri, from: here) || uri == here || !documentLink(uri))) {
      return;
    }
    if (kind == Kind.image && directVideo(uri) ||
        kind == Kind.video && directPicture(uri)) return;
    final label = compact(title);
    final cover = thumb != null && !directVideo(thumb) && pageAllowed(thumb)
        ? thumb
        : uri;
    final entry = Entry(
        uri,
        cover,
        label.isNotEmpty
            ? label
            : switch (kind) {
                Kind.album => chapter ? '章节' : '作品',
                Kind.image => '图片',
                Kind.video => '视频'
              },
        kind,
        original: kind == Kind.album
            ? picture?.primary
            : cover != uri && kind == Kind.image
                ? uri
                : null,
        linkedThumbnail: kind == Kind.image ? picture?.thumbnail : null,
        chapter: chapter,
        readerLink: player,
        section: section,
        topic:
            kind == Kind.album ? WorkTopic.observe(uri, declared: topic) : null,
        renditions: picture?.renditions ?? const Renditions.empty(),
        streams: streams);
    out.add(Occurrence(
        out.length,
        entry,
        Area.main,
        origin == 'meta' ? 4 : 29,
        {
          'origin:$origin',
          if (origin.startsWith('column-')) 'hint:column',
          if (_rail case final title?) title.token,
          if (player) 'hint:reader',
          if (player) 'hint:frame',
          if (origin.endsWith('-gallery') || origin.endsWith('-primary'))
            'hint:primary-entity',
          ...DeclaredMedia.facts(entry),
        },
        heading: _rail?.caption));
  }

  void _movie(Map row, Uri? primary, String origin,
      {String? title, Uri? poster, bool typed = false, MediaSection? section}) {
    final variants = _media.streams(row, primary: primary, typed: typed);
    if (variants.isEmpty) return;
    _add(variants.first.url, Kind.video, origin,
        title: title, thumb: poster, streams: variants, section: section);
  }

  void _manifest(dynamic node, int depth,
      {bool skipItems = false, String? owner}) {
    if (depth > 8 || _full || node is! Map || !publicRecord(node)) return;
    _budget--;
    final resources = PublicationResources.from(node);
    if (resources != null) {
      if (depth == 0) _resourceDocument = true;
      _resources(node, resources, depth);
      return;
    }
    _collections(node, skipItems: skipItems, owner: owner);
    for (final key in _Collections._containers) {
      if (key == 'data' || node[key] is! Map) continue;
      _manifest(node[key], depth + 1, owner: key);
    }
    for (final key in const [
      'data',
      'props',
      'pageProps',
      'gallery',
      'reader',
      'chapter',
      'album',
      'media',
      'post',
      'content',
      'video',
      'player',
      'book',
      'comic',
      'series'
    ]) {
      if (node[key] is Map) _manifest(node[key], depth + 1, owner: owner);
    }
    _sections(node, depth);
    _readChapters(node);
    // Player sources and encodings describe a single presentation.
    if (node['sources'] is List || node['encodings'] is List) {
      _movie(node, null, 'manifest',
          poster: _url(node['poster']),
          title: DeclaredMedia.text(node['title']));
    }
    for (final key in const [
      'images',
      'slides',
      'photos',
      'pages',
      'gallery',
      'videos'
    ]) {
      final rows = node[key];
      if (rows is! List) continue;
      final start = out.length;
      _listMedia(rows, key, 'manifest-$key');
      if (out.length > start) {
        _collectionLink(node, _namespace('manifest-$key'));
      }
    }
  }

  void _parts(Map row, MediaSection? section, String origin) {
    // Different fields can be aliases for the same ordered gallery.
    // Keep the first useful photo sequence plus the independent videos.
    var pictures = false;
    for (final field in const [
      'images',
      'pages',
      'photos',
      'slides',
      'gallery',
      'videos'
    ]) {
      if (pictures && field != 'videos') continue;
      final children = row[field];
      if (children is! List || children.isEmpty) continue;
      final before = out.length;
      _listMedia(children, field, origin, section: section);
      if (out.skip(before).any((node) => node.entry.kind == Kind.image)) {
        pictures = true;
      }
    }
  }

  void _listMedia(List rows, String key, String origin,
      {MediaSection? section}) {
    for (final row in rows) {
      if (_full) return;
      _budget--;
      if (row is String) {
        final file = _url(row);
        if (file == null) continue;
        if (key == 'videos' && directVideo(file)) {
          _add(file, Kind.video, origin, section: section);
        } else if (key != 'videos' && directPicture(file)) {
          _add(file, Kind.image, origin, section: section);
        }
        continue;
      }
      if (row is! Map || !publicRecord(row)) continue;
      final title =
          DeclaredMedia.text(row['caption'] ?? row['title'] ?? row['alt']);
      final thumb = _url(
          row['thumbnail'] ?? row['thumb'] ?? row['poster'] ?? row['preview']);
      final mime = DeclaredMedia.mime(row);
      if (key == 'videos' || videoMime(mime)) {
        _movie(row, _url(row['file'] ?? row), origin,
            title: title, poster: thumb, section: section);
        continue;
      }
      final nested = row['image'];
      final main = _url(row['contentUrl'] ??
          row['source_url'] ??
          row['image'] ??
          row['file'] ??
          row['src'] ??
          row['url']);
      final typed = imageMime(mime);
      final photo = _media.photo(nested is Map ? nested : row,
          primary: main != null && (directPicture(main) || typed) ? main : null,
          thumb: thumb,
          typed: typed);
      if (photo == null) continue;
      _add(photo.primary, Kind.image, origin,
          title: title, picture: photo, section: section);
    }
  }
}
