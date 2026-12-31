import 'media_fields.dart';
import 'dart:convert';
import 'package:html/dom.dart';
import 'addresses.dart';
import 'declared_media.dart';
import 'streams.dart';

/// Evidence from public element attributes. A player page is a link to
/// a document, never a media encoding. No script bodies, frame contents
/// or network activity are inspected here.
class PlayerHints {
  static final _player = RegExp(
      r'(?:^|[ _/.-])(?:video|player|movie|watch|film|videoplayer|embed)(?:$|[ _/.-])|播放|视频|影片',
      caseSensitive: false);
  static final _advert = RegExp(
      r'(?:^|[ _/.-])(?:ads?|banner|sponsor|promo|preroll|tracker|pixel)(?:$|[ _/.-])',
      caseSensitive: false);
  static final _short = RegExp(
      r'(?:^|[ _/.-])(?:preview|teaser|hover|trailer|sample|thumbnail|thumb)(?:$|[ _/.-])|预览|預覽|预告|試看|试看',
      caseSensitive: false);

  static bool declared(Element el) {
    if (el.localName == 'video') return true;
    final attrs = el.attributes;
    if (attrs.containsKey('data-video-src') ||
        attrs.containsKey('data-video-sources')) return true;
    if (!attrs.containsKey('data-sources') &&
        !attrs.containsKey('data-video-url')) return false;
    return _player
            .hasMatch('${el.id} ${el.className} ${attrs["itemtype"] ?? ""}') ||
        attrs['data-type'] == 'video';
  }

  static bool teaser(Element el, {required bool card}) {
    final attrs = el.attributes;
    final tagged = _short.hasMatch(
        '${el.className} ${el.id} ${attrs["title"] ?? ""} ${attrs["aria-label"] ?? ""}');
    if (tagged) return true;
    if (!card || attrs.containsKey('controls')) return false;
    return attrs.containsKey('muted') &&
            (attrs.containsKey('loop') || attrs.containsKey('autoplay')) ||
        el.parent?.localName == 'a';
  }

  static Uri? playerPage(Element el, Uri here, Resolver resolve) {
    final attrs = el.attributes;
    if (attrs.containsKey('srcdoc')) return null;
    final url = resolve(attrs['src']) ??
        resolve(attrs['data-src']) ??
        resolve(attrs['data-pf-frame']);
    if (url == null ||
        !pageAllowed(url, from: here) ||
        sequenceIdentity(url) == sequenceIdentity(here) ||
        directPicture(url)) return null;
    final width = dimension(attrs['width']),
        height = dimension(attrs['height']);
    if (width > 0 && width < 140 || height > 0 && height < 80) return null;
    final label =
        '${el.id} ${el.className} ${attrs["title"] ?? ""} ${url.path}';
    if (_advert.hasMatch(label)) return null;
    if (directVideo(url)) return url;
    if (!documentLink(url) || !_player.hasMatch(label)) return null;
    final allow = attrs['allow'] ?? '';
    if (!attrs.containsKey('allowfullscreen') &&
        !allow.contains('fullscreen') &&
        !allow.contains('picture-in-picture') &&
        !(_player.hasMatch(attrs['title'] ?? '') &&
            width >= 240 &&
            height >= 120)) return null;
    return url;
  }
}

List<MovieSource> videoSources(Element video, Resolver resolve) {
  final entries = <MovieSource>[];
  for (final el in [
    video,
    ...video.children.where((e) => e.localName == 'source').take(32)
  ]) {
    final attrs = el.attributes;
    final height = dimension(attrs['size'] ??
        attrs['label'] ??
        attrs['data-res'] ??
        attrs['height']);
    final type = attrs['type'] ?? attrs['data-mime'];
    final native = el.localName == 'source' || el.localName == 'video';
    for (final raw in {
      if (native) attrs['src'],
      if (native) attrs['data-src'],
      if (native) attrs['data-lazy-src'],
      attrs['data-video-src'],
      attrs['data-video-url']
    }) {
      if (raw == null) continue;
      final url = resolve(raw);
      if (url == null || !native && !directVideo(url) && !videoMime(type)) {
        continue;
      }
      final source = MovieSource.parse(url, type: type, height: height);
      if (source != null) entries.add(source);
    }
  }

  final raw = video.attributes['data-video-sources'] ??
      video.attributes['data-sources'];
  if (raw != null && raw.length <= 32768) {
    try {
      final records = jsonDecode(raw);
      if (records is List || records is Map) {
        final declared =
            DeclaredMedia((value) => value is String ? resolve(value) : null);
        entries.addAll(declared.streams({'sources': records}));
      }
    } on FormatException {
      // A malformed quality menu does not invalidate ordinary source tags.
    }
  }
  return MovieSource.rank(entries);
}
