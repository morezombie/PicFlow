part of 'structured.dart';

/// Preserve the publishing relationship in the compiled range. A loose
/// independent declaration must not enter a selected gallery on refresh.
enum _Owner { independent, primary, collection, gallery, parts, video }

extension _SchemaTraversal on StructuredReader {
  void _schema(dynamic root, int depth) {
    final graph = LinkedData(root);
    truncated |= graph.truncated;
    _visit(graph, root, depth, graphOrder: root is List);
  }

  void _visit(LinkedData graph, Object? value, int depth,
      {_Owner owner = _Owner.independent,
      bool image = false,
      bool listing = false,
      bool graphOrder = false,
      String? inherited,
      Uri? cover}) {
    if (value == null || _full) return;
    if (depth > 14) {
      truncated = true;
      return;
    }
    _budget--;
    if (value is List) {
      final rows = graphOrder ? LinkedData.graph(value) : value;
      for (final item in rows) {
        if (_full) return;
        _visit(graph, item, depth + 1,
            owner: owner,
            image: image,
            listing: listing,
            inherited: inherited,
            cover: cover);
      }
      return;
    }
    graph.visit(value, (data) {
      final group = 'schema-${owner.name}';
      if (data is String && (image || listing || owner == _Owner.video)) {
        final uri = _url(data);
        if (uri == null) return;
        if (owner == _Owner.video && !directVideo(uri)) return;
        final kind = image || directPicture(uri)
            ? Kind.image
            : directVideo(uri)
                ? Kind.video
                : Kind.album;
        _add(uri, kind, group, title: inherited, thumb: cover);
        return;
      }
      if (data is! Map || !publicRecord(data)) return;
      final raw = data['@type'];
      final types = (raw is List ? raw : [raw])
          .whereType<String>()
          .map((s) => s.split('/').last.split(':').last)
          .toSet();
      if (types.contains('BreadcrumbList')) {
        final elements = data['itemListElement'];
        if (elements is List) {
          for (final element in elements.take(32)) {
            if (_full) break;
            _budget--;
            if (element is! Map) continue;
            final item = graph.expand(element['item']);
            final url = item is Map ? item['url'] ?? item['@id'] : item;
            final name = element['name'] ?? (item is Map ? item['name'] : null);
            parents.add(
                _url(url), DeclaredMedia.text(name), ParentRelation.breadcrumb);
          }
        }
        return;
      }
      if (types.any(const {
        'Organization',
        'Person',
        'Logo',
        'Brand',
        'WebSite',
        'WPAdBlock',
        'Review',
        'Comment'
      }.contains)) return;
      final label = DeclaredMedia.text(
              data['name'] ?? data['headline'] ?? data['caption']) ??
          inherited;
      final poster =
          _url(graph.expand(data['thumbnailUrl'] ?? data['thumbnail'])) ??
              cover;
      final target = _url(data['url'] ?? data['@id']);
      final media = _url(data['contentUrl']);
      final mime = DeclaredMedia.mime(data);
      final chapter = types.any(
          const {'Chapter', 'Episode', 'ComicIssue', 'TVEpisode'}.contains);
      final video = types.contains('VideoObject') || videoMime(mime);
      final photo = types.contains('ImageObject') || imageMime(mime);
      final itemImage = data['image'];
      final thumbnail = poster ??
          _url(graph
              .expand(itemImage is List ? itemImage.firstOrNull : itemImage));
      if (data['@list'] is List) {
        _visit(graph, data['@list'], depth + 1,
            owner: owner, image: image, listing: listing);
        return;
      }
      if (listing && data.containsKey('item')) {
        _visit(graph, data['item'], depth + 1,
            owner: owner, listing: true, inherited: label, cover: thumbnail);
        return;
      }
      final direct = media ?? target;
      if (video || listing && direct != null && directVideo(direct)) {
        final film =
            media ?? (target != null && directVideo(target) ? target : null);
        final encodings = data['encoding'];
        final details = encodings != null && data.length < 96
            ? {
                ...data,
                'encoding': encodings is List
                    ? encodings.take(32).map(graph.expand).toList()
                    : graph.expand(encodings)
              }
            : data;
        final sources = _media.streams(details, primary: film, typed: video);
        if (sources.isNotEmpty) {
          _add(sources.first.url, Kind.video, group,
              title: label, thumb: poster, streams: sources);
        } else {
          final player = _url(data['embedUrl']);
          if (player != null) {
            _playerLink(player, poster, label);
          } else if (listing && target != null && documentLink(target)) {
            _add(target, Kind.album, group,
                title: label, thumb: thumbnail, topic: 'VideoObject');
          }
        }
        return;
      }
      if (image ||
          photo ||
          listing && direct != null && directPicture(direct)) {
        // An ImageObject.url can be the landing page. Prefer contentUrl.
        if (direct != null &&
            (media != null || directPicture(direct) || imageMime(mime))) {
          _add(direct, Kind.image, group,
              title: label, thumb: poster, metadata: data);
        }
        return;
      }
      if ((listing || chapter) &&
          target != null &&
          documentLink(target) &&
          target != here &&
          !data.containsKey('itemListElement')) {
        _add(target, Kind.album, group,
            title: label,
            thumb: thumbnail,
            chapter: chapter,
            topic: types.firstOrNull);
        return;
      }
      if (data.containsKey('itemListElement')) {
        _visit(graph, data['itemListElement'], depth + 1,
            owner: owner == _Owner.primary ? owner : _Owner.collection,
            listing: true);
      }
      if (types.any(
              const {'ImageGallery', 'Photograph', 'PhotoGallery'}.contains) ||
          itemImage is List &&
              itemImage.length > 1 &&
              types.any(const {
                'Article',
                'BlogPosting',
                'CreativeWork',
                'ComicStory'
              }.contains)) {
        _visit(graph, itemImage, depth + 1, owner: _Owner.gallery, image: true);
      }
      for (final key in const [
        'mainEntity',
        'video',
        'associatedMedia',
        'hasPart',
        'chapter',
        'episode',
        '@graph'
      ]) {
        if (data.containsKey(key)) {
          final relation = switch (key) {
            'mainEntity' => _Owner.primary,
            'associatedMedia' => _Owner.gallery,
            'video' => _Owner.video,
            'chapter' || 'episode' || 'hasPart' => _Owner.parts,
            _ => owner,
          };
          _visit(graph, data[key], depth + 1,
              owner: relation,
              graphOrder: key == '@graph',
              listing: relation == _Owner.parts);
        }
      }
    });
  }
}
