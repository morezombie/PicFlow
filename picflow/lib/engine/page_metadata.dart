import 'package:html/dom.dart';

/// Collected during the existing layout walk. Keep references to the
/// declarations only until projection; none of these nodes enter a Source.
class PageMetadata {
  static const _fields = {
    'data-images',
    'data-photos',
    'data-slides',
    'data-pages',
    'data-videos',
    'data-gallery',
    'data-chapters',
    'data-episodes',
    'data-volumes',
    'data-seasons',
  };
  static final _space = RegExp(r'\s+');
  String? base;
  Element? title, heading;
  bool hasScript = false;
  bool truncated = false;
  final links = <({Element node, Set<String> rel})>[];
  final artwork = <Element>[];
  final videoFacts = <Element>[];
  final scripts = <({Element node, bool schema})>[];
  final manifests = <({String key, String value})>[];

  PageMetadata(Document doc) {
    final head = doc.head;
    if (head == null) return;
    var count = 0;
    for (final item in head.children) {
      if (++count > 4096) {
        truncated = true;
        break;
      }
      final attrs = item.attributes;
      switch (item.localName) {
        case 'title':
          title ??= item;
        case 'base':
          base ??= attrs['href'];
        case 'script':
          script(item);
        case 'meta':
          if (attrs.containsKey('property') || attrs.containsKey('itemprop')) {
            videoFacts.add(item);
          }
          if (attrs.containsKey('property') || attrs.containsKey('name')) {
            artwork.add(item);
          }
        case 'link':
          final text = attrs['rel'];
          if (text == null || text.length > 512 || !attrs.containsKey('href')) {
            continue;
          }
          final rel = text.toLowerCase().split(_space).toSet();
          if (rel.contains('image_src')) artwork.add(item);
          links.add((node: item, rel: rel));
      }
    }
  }
  void script(Element el) {
    final attrs = el.attributes;
    if (attrs.containsKey('src')) {
      hasScript = true;
      return;
    }
    final type = attrs['type']?.split(';').first.trim().toLowerCase();
    if (type != 'application/ld+json' && type != 'application/json') return;
    if (scripts.length >= 2048) {
      truncated = true;
      return;
    }
    scripts.add((node: el, schema: type == 'application/ld+json'));
  }

  void observe(Element el) {
    if (el.localName == 'h1') heading ??= el;
    for (final attr in el.attributes.entries) {
      final name = attr.key;
      if (name is! String || !_fields.contains(name)) continue;
      final value = attr.value.trimLeft();
      if (!value.startsWith('[') && !value.startsWith('{')) continue;
      if (value.length > 1048576 || manifests.length >= 4096) {
        truncated = true;
        continue;
      }
      manifests.add((key: name.substring(5), value: value));
    }
  }
}
