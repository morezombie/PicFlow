import 'media_fields.dart';
import 'package:html/dom.dart';
import 'addresses.dart';
import 'link_attributes.dart';
import 'streams.dart';

/// A URL without a file suffix may still be an explicitly typed media
/// resource. Decide once for the card, the link, and its nested pictures.
class AnchorTarget {
  final Uri url;
  final bool image;
  final MovieSource? film;
  bool get document => !image && film == null && documentLink(url);
  const AnchorTarget._(this.url, {this.image = false, this.film});

  static AnchorTarget? classify(Element? node, Uri? uri) {
    if (node == null || uri == null || !pageAllowed(uri)) return null;
    if (directPicture(uri)) return AnchorTarget._(uri, image: true);
    if (clientRoute(uri)) return AnchorTarget._(uri);
    final attrs = node.attributes;
    final mime = (attrs['type'] ?? attrs['data-mime'])
        ?.toLowerCase()
        .split(';')
        .first
        .trim();
    if (directVideo(uri) || videoMime(mime)) {
      return AnchorTarget._(uri, film: MovieSource.parse(uri, type: mime));
    }
    final declared = attrs['data-type']?.toLowerCase();
    final lightbox = attrs.containsKey('data-fancybox') ||
        attrs.containsKey('data-lightbox') ||
        attrs.containsKey('data-gallery');
    final dimensions = pixels(attrs['data-pswp-width']) > 0 &&
        pixels(attrs['data-pswp-height']) > 0;
    if (imageMime(mime) ||
        mime == null &&
            (lightbox && declared == 'image' ||
                dimensions && attrs['data-pswp-src'] == null)) {
      return AnchorTarget._(uri, image: true);
    }
    return AnchorTarget._(uri);
  }
}

class AnchorIndex {
  final Uri base;
  AnchorIndex(this.base);
  final _cache = <Element, AnchorTarget?>{};
  AnchorTarget? operator [](Element? element) {
    if (element == null) return null;
    return _cache.putIfAbsent(element, () {
      for (final raw in LinkAttributes.values(element)) {
        final url = resolveNavigation(base, raw);
        final target = AnchorTarget.classify(element, url);
        if (target != null) return target;
      }
      // Some galleries wrap each thumbnail in a link with only a lightbox
      // source. Never infer a document or replace a real navigation target.
      if (element.localName != 'a') return null;
      final href = element.attributes['href']?.trim() ?? '';
      if (href.isNotEmpty && href != '#') return null;
      for (final key in const ['data-src', 'data-mfp-src', 'data-full']) {
        final raw = element.attributes[key]?.trim();
        if (raw == null || raw.length > 8192 || raw.contains('\\')) continue;
        Uri? url = resolveWeb(base, raw);
        if (url == null && raw.startsWith('http://') && !base.hasPort) {
          final old = Uri.tryParse(raw);
          if (old != null &&
              old.host == base.host &&
              !old.hasPort &&
              old.userInfo.isEmpty &&
              base.scheme == 'https') {
            url = old.replace(scheme: 'https').removeFragment();
          }
        }
        if (url != null && directPicture(url) && pageAllowed(url)) {
          return AnchorTarget._(url, image: true);
        }
      }
      return null;
    });
  }
}
