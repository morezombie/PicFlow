import 'media_fields.dart';
import 'addresses.dart';

/// One encoding of one film. A page with several <video> elements must not
/// turn them into alternative resolutions of the same film.
class MovieSource {
  final Uri url;
  final int height;
  final String? mime;
  const MovieSource._(this.url, this.height, this.mime);

  static MovieSource? parse(Uri? address, {String? type, int height = 0}) {
    if (address == null || !pageAllowed(address) || directPicture(address)) {
      return null;
    }
    final path = address.path.toLowerCase();
    final declared = mediaType(type);
    if (declared != null &&
        (declared.startsWith('audio/') ||
            declared.startsWith('image/') ||
            declared.startsWith('text/') ||
            declared == 'application/json' ||
            declared == 'application/xhtml+xml')) return null;
    final mime = path.endsWith('.m3u8') || declared?.contains('mpegurl') == true
        ? 'application/x-mpegURL'
        : path.endsWith('.mpd') || declared == 'application/dash+xml'
            ? 'application/dash+xml'
            : path.endsWith('.mp4') || declared == 'video/mp4'
                ? 'video/mp4'
                : path.endsWith('.webm') || declared == 'video/webm'
                    ? 'video/webm'
                    : null;
    return MovieSource._(
        address, height >= 144 && height <= 8640 ? height : 0, mime);
  }

  Map<String, Object> encode({bool primary = false}) => {
        if (!primary) 'address': url.toString(),
        if (height > 0) 'height': height,
        if (mime != null) 'mime': mime!,
      };

  /// Keep the primary encoding's type even for extensionless media URLs.
  /// Optional encodings with a query may be short-lived. Reopen the work
  /// to recover them instead of persisting a collection of signed URLs.
  static List<Map<String, Object>> remember(
          Uri primary, List<MovieSource> choices) =>
      [
        for (final source in choices.take(12))
          if (source.url == primary || !source.url.hasQuery)
            source.encode(primary: source.url == primary)
      ];
  static List<MovieSource> restore(Uri primary, Object? rows) {
    if (rows is! List) return const [];
    final values = <MovieSource>[];
    for (final row in rows.take(12)) {
      if (row is! Map) continue;
      final location = row['address'];
      final uri = location is String
          ? Uri.tryParse(location)
          : location == null
              ? primary
              : null;
      if (uri == null || uri != primary && uri.hasQuery) continue;
      final height = row['height'], mime = row['mime'];
      final option = parse(uri,
          height: height is int ? height : 0,
          type: mime is String && mime.length < 80 ? mime : null);
      if (option != null) values.add(option);
    }
    if (!values.any((v) => v.url == primary)) return const [];
    return List.unmodifiable(values);
  }

  bool get adaptive => mime?.startsWith('application/') == true;
  int get score => adaptive
      ? 20000
      : height > 0
          ? height
          : mime == 'video/mp4'
              ? 720
              : 480;
  String get label => adaptive
      ? (mime == 'application/dash+xml' ? '自动 · DASH' : '自动 · HLS')
      : height > 0
          ? '${height}p'
          : mime == 'video/mp4'
              ? 'MP4'
              : mime == 'video/webm'
                  ? 'WebM'
                  : '原站视频';

  static List<MovieSource> rank(Iterable<MovieSource> sources) {
    final unique = <Uri, MovieSource>{};
    for (final source in sources) {
      final previous = unique[source.url];
      if (previous == null ||
          source.score > previous.score ||
          previous.mime == null && source.mime != null) {
        unique[source.url] = source;
      }
    }
    final ordered = unique.values.indexed.toList()
      ..sort((a, b) {
        final score = b.$2.score.compareTo(a.$2.score);
        return score == 0 ? a.$1.compareTo(b.$1) : score;
      });
    return List.unmodifiable(ordered.take(12).map((p) => p.$2));
  }
}
