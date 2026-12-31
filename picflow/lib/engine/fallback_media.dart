import 'package:html/dom.dart';
import 'package:html/parser.dart';

/// Reconcile text-only fallbacks with their lazy image instead of appending all
/// fallback media after the document. This preserves the publisher's order.
class FallbackMedia {
  static final _containsMedia =
      RegExp(r'<(?:img|video|picture)\b', caseSensitive: false);
  int _remaining = 1024 * 1024;
  bool truncated = false;
  static const _imageKeys = [
    'src',
    'srcset',
    'data-src',
    'data-original',
    'data-full'
  ];
  static const _liftKeys = [
    'srcset',
    'sizes',
    'width',
    'height',
    'title',
    'alt'
  ];
  static const _writable = {
    'img',
    'picture',
    'source',
    'video',
    'a',
    'figure',
    'p',
    'span',
    'div'
  };

  void recover(Document doc) {
    for (final elem in doc.querySelectorAll('body noscript')) {
      if (_remaining <= 0) {
        truncated = true;
        break;
      }
      final parent = elem.parent;
      if (parent == null) continue;
      final markup = elem.children.isNotEmpty ? elem.innerHtml : elem.text;
      if (markup.length > _remaining) {
        truncated = true;
        continue;
      }
      _remaining -= markup.length;
      if (!_containsMedia.hasMatch(markup)) continue;
      final fragment = parseFragment(markup);
      final images = fragment.querySelectorAll('img');
      if (images.isEmpty && fragment.querySelector('video') == null) continue;
      final before = elem.previousElementSibling;
      if (images.length == 1 &&
          before != null &&
          before.localName == 'img' &&
          _represents(before, images.single)) {
        final replacement = images.single;
        final attrs = before.attributes;
        for (final key in _liftKeys) {
          final value = replacement.attributes[key];
          if (value != null && (attrs[key]?.trim().isEmpty ?? true)) {
            attrs[key] = value;
          }
        }
        final backup = replacement.attributes['src'];
        if (backup != null && backup != attrs['src']) {
          attrs.putIfAbsent('data-fallback-src', () => backup);
        }
        continue;
      }
      for (final child in fragment.children.toList()) {
        if (!_writable.contains(child.localName)) continue;
        if (child.localName == 'img' ||
            child.localName == 'video' ||
            child.querySelector('img,video') != null) {
          parent.insertBefore(child, elem);
        }
      }
    }
  }

  /// Run once when the layout walk reaches a picture element. Missing img
  /// fallbacks don't require a separate scan through all picture subtrees.
  static void picture(Element picture) {
    var usable = false;
    for (final item in picture.children) {
      if (item.localName == 'img') return;
      if (item.localName == 'source' &&
          const ['srcset', 'data-srcset', 'data-lazy-srcset']
              .any(item.attributes.containsKey)) usable = true;
    }
    if (usable) picture.nodes.add(Element.tag('img'));
  }

  bool _represents(Element before, Element fallback) {
    final source = before.attributes['src'] ?? '';
    if (source.isEmpty ||
        source.startsWith('data:') ||
        source.contains('placeholder')) return true;
    final raw = fallback.attributes['src'];
    if (raw != null && _imageKeys.any((k) => before.attributes[k] == raw)) {
      return true;
    }
    final alt = before.attributes['alt']?.trim();
    return alt != null &&
        alt.isNotEmpty &&
        alt == fallback.attributes['alt']?.trim();
  }
}
