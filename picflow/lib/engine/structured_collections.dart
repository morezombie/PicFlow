part of 'structured.dart';

/// Accept only published collections and navigation URLs. A row needs a
/// navigable link plus a label or visual, or an explicitly typed media file.
/// Never turn an ID, page number or cursor token into a request.
extension _Collections on StructuredReader {
  static const _containers = {
    'works',
    'albums',
    'posts',
    'articles',
    'galleries',
    'comics',
    'results',
    'items',
    'nodes',
    'edges',
    'data'
  };

  Uri? _reference(Object? raw) {
    if (raw is Map) raw = raw['href'] ?? raw['url'];
    if (raw is! String || !LinkAttributes.explicitReference(raw)) return null;
    return resolveNavigation(navigationBase, raw);
  }

  void _collectionLink(Map container, String origin) {
    if (navigation.length >= 96) {
      truncated = true;
      return;
    }
    final page = PublishedPage.of(container, here,
        origin: origin,
        resolve: (raw) => resolveNavigation(navigationBase, raw));
    interactive |= page.unresolved;
    final link = page.link;
    if (link == null ||
        navigation.any((it) => it.owner == link.owner && it.url == link.url)) {
      return;
    }
    navigation.add(link);
  }

  void _linkRecords(Map owner, int start) {
    final origins = <String>{
      for (final hit in out.skip(start))
        for (final token in hit.features)
          if (token.startsWith('origin:')) token.substring(7),
    };
    for (final origin in origins) {
      _collectionLink(owner, origin);
    }
  }

  void _collections(Map document, {bool skipItems = false, String? owner}) {
    for (final key in _containers) {
      if (skipItems && key == 'items') continue;
      final rows = document[key];
      if (rows is! List) continue;
      final origin = 'records-${owner ?? key}';
      final before = out.length;
      for (final element in rows) {
        if (_full) return;
        _budget--;
        if (element is Map && !publicRecord(element)) continue;
        final row =
            key == 'edges' && element is Map ? element['node'] : element;
        _record(row, origin, collection: key);
      }
      if (out.length != before) _linkRecords(document, before);
    }
  }
}
