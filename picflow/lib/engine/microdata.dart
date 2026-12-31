import 'package:html/dom.dart';
import 'layout.dart';
import 'model.dart';

/// Build typed entities in the layout's original traversal order. Microdata
/// contributes a second reading of existing publication metadata. It never
/// traverses itemref, user forms, unrelated nested scopes or remote contexts.
class Microdata {
  static final _schema = RegExp(
    r'^https?://(?:www\.)?schema\.org/([A-Za-z][A-Za-z0-9]{0,63})/?$',
    caseSensitive: false,
  );
  static const _excluded = {
    Area.menu,
    Area.sidebar,
    Area.related,
    Area.footer,
  };
  static const _scopes = {
    'WebPage',
    'CollectionPage',
    'ImageGallery',
    'PhotoGallery',
    'VideoGallery',
    'ItemList',
    'ListItem',
    'Article',
    'BlogPosting',
    'CreativeWork',
    'Photograph',
    'ComicStory',
    'ComicIssue',
    'Chapter',
    'Episode',
    'TVEpisode',
    'ImageObject',
    'VideoObject',
    'MediaObject',
    'Book',
    'Series',
    'CreativeWorkSeries',
    'ComicSeries',
    'Movie',
  };
  static const _text = {
    'name',
    'caption',
    'headline',
    'width',
    'height',
    'encodingFormat'
  };
  static const _links = {
    'contentUrl',
    'embedUrl',
    'url',
    'image',
    'video',
    'thumbnailUrl',
    'item',
    'thumbnail',
    'associatedMedia',
    'mainEntity',
    'hasPart',
    'chapter',
    'episode',
    'itemListElement',
    'encoding',
  };
  static const _many = {
    'image',
    'video',
    'itemListElement',
    'associatedMedia',
    'hasPart',
    'chapter',
    'episode',
    'encoding',
  };

  final roots = <Map<String, Object>>[];
  bool truncated = false;

  Microdata(Layout layout) {
    if (!layout.hasMicrodata) return;
    final parents = <Element, Map<String, Object>?>{};
    var budget = 32000;
    for (final node in layout.elements) {
      final parent = parents[node.parent];
      final attrs = node.attributes;
      final scope = attrs.containsKey('itemscope');
      final boundary =
          node.localName == 'form' || attrs.containsKey('contenteditable');
      if (boundary ||
          node.parent != null &&
              parents.containsKey(node.parent) &&
              parent == null) {
        parents[node] = null;
        continue;
      }
      if (!scope && parent == null) continue;
      if (_excluded.contains(layout.area(node))) {
        parents[node] = null;
        continue;
      }
      final properties = (attrs['itemprop'] ?? '')
          .split(spaces)
          .take(6)
          .where((p) => _links.contains(p) || _text.contains(p))
          .toSet();
      if (scope) {
        final type = (attrs['itemtype'] ?? '')
            .split(spaces)
            .take(4)
            .map((s) => _schema.firstMatch(s)?.group(1))
            .whereType<String>()
            .where(_scopes.contains)
            .firstOrNull;
        final keys = properties.where(_links.contains);
        if (type == null ||
            (parent != null && keys.isEmpty) ||
            (parent == null && attrs.containsKey('itemprop'))) {
          parents[node] = null;
          continue;
        }
        final item = <String, Object>{'@type': type};
        if (parent == null) {
          roots.add(item);
        } else {
          // One owning edge per nested scope keeps the data a tree.
          _append(parent, keys.first, item);
        }
        parents[node] = item;
        budget--;
      } else if (parent != null) {
        parents[node] = parent;
        for (final name in properties) {
          final value = _value(node, text: _text.contains(name));
          if (value != null &&
              value.length <= 8192 &&
              value.trim().isNotEmpty) {
            _append(parent, name, value.trim());
            budget--;
          }
        }
      }
      if (budget <= 0) {
        truncated = true;
        return;
      }
    }
  }

  static void _append(Map<String, Object> item, String name, Object next) {
    final old = item[name];
    if (old == null) {
      item[name] = next;
    } else if (_many.contains(name)) {
      if (old is List<Object>) {
        old.add(next);
      } else {
        item[name] = <Object>[old, next];
      }
    }
  }

  static String? _value(Element el, {required bool text}) {
    final attrs = el.attributes;
    if (el.localName == 'meta') return attrs['content'];
    if (el.localName == 'data') return attrs['value'];
    if (text) return elementLabel(el);
    return switch (el.localName) {
      'a' || 'area' || 'link' => attrs['href'],
      'img' || 'video' || 'source' => attrs['src'],
      _ => null,
    };
  }
}
