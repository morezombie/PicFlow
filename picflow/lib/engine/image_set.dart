/// A URL in srcset can contain commas (for instance a CDN transformation).
/// Only a trailing comma on a URL or a comma after a descriptor ends the
/// candidate. Invalid candidates are ignored independently.
class ImageSet {
  static bool _space(int value) =>
      value == 32 || value == 9 || value == 10 || value == 12 || value == 13;
  static final _density = RegExp(r'^(?:\d+(?:\.\d+)?|\.\d+)x$');
  static final _width = RegExp(r'^[1-9]\d{0,5}w$');

  static Iterable<({String value, int width, bool declared})> parse(
      String? input,
      {required int layoutWidth}) sync* {
    if (input == null || input.isEmpty || input.length > 32768) return;
    final base = layoutWidth > 0 ? layoutWidth : 520;
    var offset = 0;
    final end = input.length;
    while (offset < end) {
      while (offset < end &&
          (_space(input.codeUnitAt(offset)) ||
              input.codeUnitAt(offset) == 44)) {
        offset++;
      }
      final start = offset;
      while (offset < end && !_space(input.codeUnitAt(offset))) {
        offset++;
      }
      var last = offset;
      while (last > start && input.codeUnitAt(last - 1) == 44) {
        last--;
      }
      var descriptor = '';
      if (last == offset) {
        final from = offset;
        while (offset < end && input.codeUnitAt(offset) != 44) {
          offset++;
        }
        if (offset - from > 36) continue;
        descriptor = input.substring(from, offset).trim();
      }
      if (last == start || last - start > 8192) continue;
      final url = input.substring(start, last);
      if (url.toLowerCase().startsWith('data:')) continue;
      int pixels;
      if (descriptor.isEmpty) {
        pixels = base;
      } else if (_width.hasMatch(descriptor)) {
        pixels = int.parse(descriptor.substring(0, descriptor.length - 1));
      } else if (_density.hasMatch(descriptor)) {
        final density =
            double.tryParse(descriptor.substring(0, descriptor.length - 1));
        if (density == null ||
            !density.isFinite ||
            density <= 0 ||
            density > 32) continue;
        pixels = (density * base).round();
      } else {
        continue;
      }
      if (pixels < 1 || pixels > 100000) continue;
      yield (value: url, width: pixels, declared: descriptor.endsWith('w'));
    }
  }
}

/// CSS image-set alternatives are one visual asset. Never split a URL at
/// a comma or treat a second background layer as a second picture.
class BackgroundSet {
  static final _field = RegExp(
      r'(?:^|;)\s*background(?:-image)?\s*:\s*([^;]{1,4096})',
      caseSensitive: false);
  static final _set = RegExp(r'(?:-webkit-)?image-set\(', caseSensitive: false);
  static final _source = RegExp(
      r'''(?:url\(\s*(?:"([^"]+)"|'([^']+)'|([^'"\s)]+))\s*\)|"([^"]+)"|'([^']+)')''',
      caseSensitive: false);
  static final _scale =
      RegExp(r'^\s*(\d+(?:\.\d+)?|\.\d+)(x|dppx|dpi)\b', caseSensitive: false);
  static Iterable<({String value, int width})> parse(String? style,
      {required int layoutWidth}) sync* {
    if (style == null || style.length > 4096) return;
    final field = _field.allMatches(style).lastOrNull?[1];
    if (field == null) return;
    final start = _set.firstMatch(field);
    final body = start == null ? field : field.substring(start.end);
    var count = 0;
    for (final match in _source.allMatches(body)) {
      final raw = match[1] ?? match[2] ?? match[3] ?? match[4] ?? match[5];
      if (raw == null || raw.isEmpty || raw.contains('\\')) continue;
      if (start == null) {
        if (match[0]!.toLowerCase().startsWith('url(')) {
          yield (value: raw, width: 0);
          return;
        }
        continue;
      }
      final tail = body.substring(match.end);
      final scale = _scale.firstMatch(tail);
      if (scale == null && !RegExp(r'^\s*[,)]').hasMatch(tail)) continue;
      final unit = scale?[2]?.toLowerCase();
      final density =
          (double.tryParse(scale?[1] ?? '1') ?? 1) / (unit == 'dpi' ? 96 : 1);
      if (density <= 0 || density > 32) continue;
      final width = (density * (layoutWidth > 0 ? layoutWidth : 520)).round();
      yield (value: raw, width: width);
      if (++count == 16 ||
          tail.substring(scale?.end ?? 0).trimLeft().startsWith(')')) return;
    }
  }
}
