part of 'structured.dart';

/// Named, public sections in data responses are peers of labelled HTML
/// lists. A heading can describe an inline collection, a directory link or
/// both. Do not turn collection IDs or display titles into request paths.
extension _SectionLists on StructuredReader {
  static const _families = [
    'sections',
    'categories',
    'collections',
    'channels',
    'tabs',
    'blocks'
  ];
  static const _records = {
    ..._Collections._containers,
    'images',
    'slides',
    'pages',
    'gallery',
    'photos',
    'videos',
    'chapters',
    'episodes',
    'chapterList',
    'volumes'
  };
  static const _support = {
    'related',
    'advertisement',
    'promo',
    'recommendations',
    'sidebar',
    'sponsored',
    'footer',
    'ads',
    'comments',
    'recommend'
  };

  void _sections(Map document, int depth) {
    if (_rail != null || depth >= 8) return;
    for (final key in _families) {
      final groups = document[key];
      if (groups is! List) continue;
      final railNames = <String>{};
      for (final row in groups) {
        if (_full) return;
        _budget--;
        if (row is! Map || !publicRecord(row)) continue;
        final role =
            DeclaredMedia.text(row['type'] ?? row['role'])?.toLowerCase();
        if (_support.contains(role)) continue;
        final name =
            DeclaredMedia.text(row['label'] ?? row['title'] ?? row['name']);
        final title = name == null ? null : SectionTitle.named(name);
        if (title == null) continue;
        final url = _reference(
            row['href'] ?? row['url'] ?? row['link'] ?? row['permalink']);
        if (url != null &&
            pageAllowed(url, from: here) &&
            documentLink(url) &&
            sequenceIdentity(url) != sequenceIdentity(here)) {
          directories.putIfAbsent('$url', () => title.caption);
        }
        if (!row.keys.any(_records.contains)) continue;
        if (!railNames.add(title.token)) {
          // A title shared by unrelated rails is not a repeatable selector.
          truncated = true;
          continue;
        }
        if (++_railCount > 128) {
          truncated = true;
          return;
        }
        _rail = title;
        try {
          _manifest(row, depth + 1);
        } finally {
          _rail = null;
        }
      }
    }
  }
}
