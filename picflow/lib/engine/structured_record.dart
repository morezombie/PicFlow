part of 'structured.dart';

/// A published row can represent a work and carry its own inline album,
/// movie, or attachments. Keep those choices separate. A poster is only
/// artwork and never becomes a one-image album by itself.
extension _Records on StructuredReader {
  /// Reuse the normal record/section/chapter paths after joining only the
  /// relationships reached from primary data. Collection pagination stays
  /// on the container and cannot leak into an inline chapter body.
  void _resources(Map envelope, PublicationResources graph, int depth) {
    final initial = out.length;
    final single = envelope['data'] is Map;
    final listOrigins = <String>{};
    var ordinal = 0;
    for (final resource in graph.roots) {
      if (_full) break;
      _budget--;
      final role = resource.role;
      final row = resource.fields;
      final before = out.length;
      if (single && depth == 0) _resourceTitle ??= _title(row);
      switch (role) {
        case 'sections' || 'categories' || 'channels' || 'collections':
          _sections({
            role: [row]
          }, depth);
        case 'episodes' || 'chapters':
          _chapterRows([row], null, null, offset: ordinal);
        case 'images' ||
              'photos' ||
              'illustrations' ||
              'pictures' ||
              'slides' ||
              'pages':
          _listMedia([row], 'images', 'resource-images');
        default:
          _record(row, 'resource-$role', collection: role);
          if (single) {
            _readChapters(row);
            _collections(row);
            _sections(row, depth);
          }
      }
      ordinal++;
      if (!single) {
        for (final item in out.skip(before)) {
          for (final key in item.features) {
            if (!key.startsWith('origin:')) continue;
            final origin = key.substring(7);
            if (origin == _namespace('resource-$role') ||
                origin == _namespace('resource-images') ||
                origin == _namespace('chapters')) {
              listOrigins.add(origin);
            }
          }
        }
      }
    }
    if (out.length > initial) {
      for (final origin in listOrigins) {
        _collectionLink(envelope, origin);
      }
    }
    truncated |= graph.truncated;
  }

  static String? _title(Map row) {
    final raw =
        row['title'] ?? row['name'] ?? row['headline'] ?? row['caption'];
    final title = raw is Map ? raw['rendered'] : raw;
    if (title is! String || title.isEmpty || title.length > 4096) return null;
    final label = compact(title.contains('<') || title.contains('&')
        ? parseFragment(title).text
        : title);
    return label.isEmpty ? null : label;
  }

  /// Share one cover decision between chapters and ordinary works. A
  /// declared poster takes precedence. Otherwise borrow the first image's
  /// actual size variants while keeping the image in its original sequence.
  ImageRecord? _recordCover(
      Map row, Uri? owner, String origin, MediaSection? group) {
    final image = row['cover'] ??
        row['featuredImage'] ??
        row['image'] ??
        row['banner_image'] ??
        row['poster'] ??
        row['thumbnail'];
    final thumb = _url(row['thumbnail_url'] ??
        row['thumbnailUrl'] ??
        row['thumb'] ??
        row['thumbnail']);
    final rich = image is Map && publicRecord(image)
        ? _media.photo(image, thumb: thumb)
        : null;
    final simple =
        image is Map && !publicRecord(image) ? thumb : _url(image) ?? thumb;
    ImageRecord? art = rich;
    if (art == null &&
        simple != null &&
        !directVideo(simple) &&
        pageAllowed(simple)) {
      art = ImageRecord(
          simple, thumb == simple ? null : thumb, const Renditions.empty());
    }
    final before = out.length;
    final cover = _inlineBody(row, owner, origin, group, art?.primary);
    _attachments(row, origin, group, cover);
    if (art != null) return art;
    for (var i = before; i < out.length; i++) {
      final item = out[i].entry;
      if (item.kind == Kind.image) {
        return ImageRecord(item.url, item.cover == item.url ? null : item.cover,
            item.renditions);
      }
      if (item.kind == Kind.video && item.cover != item.url) {
        return ImageRecord(item.cover, null, const Renditions.empty());
      }
    }
    return null;
  }

  /// A record can publish both an article permalink and a URL for its
  /// download. Keep MIME evidence with the file, never with the permalink.
  ({Uri? article, Uri? file}) _references(Map row, String? mime) {
    final typed = imageMime(mime) || videoMime(mime);
    Uri? article;
    Uri? file = _url(
        row['contentUrl'] ?? row['source_url'] ?? row['file'] ?? row['src']);
    for (final field in const ['permalink', 'url', 'href', 'link', 'path']) {
      final raw = row[field];
      if (raw == null) continue;
      final candidate = _reference(raw);
      if (candidate == null) continue;
      if (directPicture(candidate) ||
          directVideo(candidate) ||
          typed && file == null && (field == 'url' || field == 'href')) {
        file ??= candidate;
      } else if (candidate != file &&
          candidate != here &&
          documentLink(candidate) &&
          pageAllowed(candidate, from: here)) {
        article ??= candidate;
      }
    }
    return (article: article, file: file);
  }

  Uri? _inlineBody(
      Map row, Uri? owner, String origin, MediaSection? group, Uri? poster) {
    final content = row['content'];
    final html = row['content_html'] ??
        row['body_html'] ??
        (content is Map ? content['rendered'] : content);
    if (html is! String || html.isEmpty) return poster;
    final base =
        owner != null && pageAllowed(owner, from: here) && documentLink(owner)
            ? owner
            : here;
    final channel = _namespace('$origin-body');
    for (final entry
        in _bodies.extract(html, base, group?.title ?? '作品', poster)) {
      if (_full) break;
      _budget--;
      if (entry.kind == Kind.image) poster ??= entry.cover;
      if (!_seen.add((channel, entry.kind, entry.url))) continue;
      out.add(Occurrence(
          out.length,
          entry.inSection(group),
          Area.main,
          owner == null || entry.kind == Kind.video ? 32 : 11,
          {
            'origin:$channel',
            if (_rail case final title?) title.token,
            ...DeclaredMedia.facts(entry),
          },
          heading: _rail?.caption));
    }
    truncated |= _bodies.truncated;
    return poster;
  }

  void _attachments(Map row, String origin, MediaSection? group, Uri? cover) {
    final attachments = row['attachments'];
    if (attachments is! List) return;
    for (final asset in attachments) {
      if (_full) return;
      _budget--;
      if (asset is! Map || !publicRecord(asset)) continue;
      final uri = _url(asset['contentUrl'] ??
          asset['source_url'] ??
          asset['url'] ??
          asset['src']);
      if (uri == null) continue;
      final mime = DeclaredMedia.mime(asset);
      final caption = _title(asset) ?? group?.title;
      final channel = '$origin-attachments';
      if (directPicture(uri) || imageMime(mime)) {
        _add(uri, Kind.image, channel,
            title: caption, metadata: asset, section: group);
      } else if (directVideo(uri) || videoMime(mime)) {
        _movie(asset, uri, channel,
            title: caption,
            poster: _url(asset['poster']) ?? cover,
            section: group);
      }
    }
  }

  void _record(Object? raw, String origin, {String? collection}) {
    if (raw is String) {
      final file = _url(raw);
      if (file == null) return;
      if (directPicture(file)) _add(file, Kind.image, origin);
      if (directVideo(file)) _add(file, Kind.video, origin);
      return;
    }
    if (raw is! Map || !publicRecord(raw)) return;
    final name = _title(raw);
    final group = name == null ? null : MediaSection(name);
    _parts(raw, group, 'inline-$origin');
    final mime = DeclaredMedia.mime(raw);
    final links = _references(raw, mime);
    final target = links.article;
    final photo = _recordCover(raw, target, origin, group);
    final cover = photo?.thumbnail ?? photo?.primary;
    final file = links.file;
    if (target != null && (name != null || cover != null)) {
      _add(target, Kind.album, origin,
          title: name,
          thumb: cover,
          picture: photo,
          topic: DeclaredMedia.text(raw['type'] ?? raw['kind']) ?? collection);
    }
    if (file != null && (directPicture(file) || imageMime(mime))) {
      _add(file, Kind.image, origin,
          title: name,
          thumb: _url(raw['thumbnail_url'] ??
              raw['thumbnailUrl'] ??
              raw['thumb'] ??
              raw['thumbnail']),
          metadata: raw);
    } else if (file != null && (directVideo(file) || videoMime(mime))) {
      _movie(raw, file, origin, title: name, poster: cover);
    } else if (raw['sources'] is List || raw['encodings'] is List) {
      _movie(raw, null, origin, title: name, poster: cover);
    }
  }
}
