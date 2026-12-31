import 'media_fields.dart';
import 'anchor_target.dart';
import 'image_set.dart';
import 'picture_family.dart';
import 'renditions.dart';
import 'package:html/dom.dart';
import 'addresses.dart';

class Artwork {
  final Uri full, cover;
  final Renditions renditions;
  final Uri? alternative;
  final int width, quality;
  final bool linked;
  const Artwork(this.full, this.cover,
      {required this.renditions,
      this.alternative,
      this.width = 0,
      this.quality = 0,
      this.linked = false});
}

final _dummy = RegExp(
    r'(?:^|/)(?:blank|loading|transparent|placeholder|spacer|pixel|1x1|no[-_]?image)(?:[._/-]|$)|\.svg$',
    caseSensitive: false);
final _decorative = RegExp(
    r'(?:^|[ /._-])(?:sprite|badge|emoticon|emoji|smilies|logo|avatar|icon|favicon|widget|spinner|social)(?:[ /._-]|$)',
    caseSensitive: false);
final _tinyVariant = RegExp(
    r'(?:^|/)(?:thumbs?|small|thumbnail|tiny)(?:[/_.-]|$)|[-_](?:[1-2]?\d?\d)x\d{2,4}\.',
    caseSensitive: false);

class _Variant {
  final Uri url;
  final int width, priority;
  final bool declared;
  const _Variant(this.url, this.width, this.priority, this.declared);
  int get resolution => width > 0
      ? width
      : _tinyVariant.hasMatch(url.path)
          ? 180
          : priority >= 6
              ? 1440
              : 560;
}

/// Derive an original and a grid rendition from published URLs. No URL
/// rewriting, file name guessing or network traffic during selection.
Artwork? artwork(Element element, Resolver resolve,
    {AnchorTarget? linked, Element? anchor}) {
  final attrs = element.attributes;
  final isImage = element.localName == 'img';
  final width = dimension(attrs['data-width'] ?? attrs['width']);
  final height = dimension(attrs['data-height'] ?? attrs['height']);
  final placeholder = width > 0 && width <= 4 || height > 0 && height <= 4;
  final target = width > 0 && height > 0
      ? (720 * width / height).round().clamp(480, 1080)
      : 640;
  final variants = <Uri, _Variant>{};
  void add(String? raw, int priority, [int pixels = 0, bool declared = false]) {
    if (raw == null || raw.startsWith('data:') || raw.length > 8192) return;
    final url = resolve(raw);
    if (url == null ||
        url.path.isEmpty && !url.hasQuery ||
        _dummy.hasMatch(url.path) ||
        directVideo(url) ||
        subscriptionAction(url)) return;
    final old = variants[url];
    final measured = declared && pixels > 0;
    final keep = old != null &&
        (old.declared != measured ? old.declared : old.width > pixels);
    variants[url] = _Variant(
        url,
        keep ? old.width : pixels,
        old != null && old.priority > priority ? old.priority : priority,
        measured || old?.declared == true);
  }

  if (isImage) {
    final layoutWidth = placeholder ? 0 : width;
    final fallback = attrs['src'];
    final family = element.parent?.localName == 'picture'
        ? PictureFamily.select(element, resolve, layoutWidth,
            fallback: !placeholder &&
                fallback != null &&
                !fallback.startsWith('data:') &&
                !_dummy.hasMatch(fallback) &&
                resolve(fallback) != null)
        : null;
    if (!placeholder && family?.useDefault != false) add(fallback, 1, width);
    add(attrs['data-pf-current'], 3, dimension(attrs['data-pf-natural-width']));
    for (final key in const [
      'data-lazy',
      'data-src',
      'data-lazy-src',
      'data-fallback-src',
      'data-actualsrc',
      'data-src-original',
      'data-original-src',
      'data-lazyload',
      'data-image-src',
      'data-original',
      'data-image'
    ]) {
      final value = attrs[key];
      if (value == null ||
          value == 'true' ||
          value == 'false' ||
          value == '1' ||
          value == '0') continue;
      add(value, key == 'data-original' ? 6 : 4);
    }
    for (final key in const [
      'data-zoom-image',
      'data-orig-file',
      'data-fullsize',
      'data-large_image',
      'data-full',
      'data-large-file',
      'data-full-src',
      'data-hires',
      'data-pswp-src',
      'data-full-url',
      'data-zoom-src'
    ]) {
      add(attrs[key], 9);
      final other = anchor?.attributes[key];
      final asset = other == null ? null : resolve(other);
      if (asset != null &&
          (directPicture(asset) ||
              key == 'data-pswp-src' ||
              key == 'data-zoom-image')) {
        add(other, 9, dimension(anchor?.attributes['data-pswp-width']), true);
      }
    }
    final extra = resolve(attrs['data-url']);
    if (extra != null && directPicture(extra)) add(extra.toString(), 4);
    final candidates =
        family?.choices ?? PictureFamily.options(element, layoutWidth);
    for (final option in candidates) {
      add(option.value, 5, option.width, option.declared);
    }
  }
  add(
      attrs['data-bg'] ??
          attrs['data-background-image'] ??
          attrs['data-background'],
      3);
  if (!isImage || variants.isEmpty) {
    for (final candidate
        in BackgroundSet.parse(attrs['style'], layoutWidth: width)) {
      add(candidate.value, 2, candidate.width);
    }
  }
  if (linked != null && linked.image) {
    add('${linked.url}', 10, dimension(anchor?.attributes['data-pswp-width']),
        true);
  }
  if (variants.isEmpty) return null;
  final choices = variants.values.toList();
  int fullScore(_Variant v) => v.priority >= 9
      ? 500000 + v.priority
      : v.resolution.clamp(1, 32000).toInt() * 10 + v.priority;
  int gridScore(_Variant v) {
    final gap = v.resolution - target;
    return gap >= 0 ? gap : -(gap * 5) + 500;
  }

  choices.sort((a, b) => fullScore(b).compareTo(fullScore(a)));
  final best = choices.first;
  choices.sort((a, b) => gridScore(a).compareTo(gridScore(b)));
  final thumb = choices.first;
  final icon = _decorative.hasMatch('${element.className} ${best.url.path}');
  final tiny = (!placeholder || best.priority < 4) &&
      (width > 0 && width <= 42 || height > 0 && height <= 42);
  final isLinked = best.url == linked?.url;
  final quality = (icon ? -70 : 0) +
      (tiny && !isLinked ? -65 : 0) +
      (best.resolution >= 700
          ? 18
          : best.resolution < 280
              ? -9
              : 4) +
      (isLinked ? 12 : 0);
  final renditions = Renditions.published(
      choices.map((v) => Rendition(v.url, v.resolution,
          original: v == best, declared: v.declared)),
      full: best.url,
      cover: thumb.url,
      ratio: !placeholder && width > 0 && height > 0 ? width / height : null);
  return Artwork(best.url, thumb.url,
      renditions: renditions,
      alternative: choices.where((e) => e.url != best.url).firstOrNull?.url,
      width: best.width,
      quality: quality,
      linked: isLinked);
}
