import 'media_fields.dart';
import 'image_set.dart';
import 'addresses.dart';
import 'model.dart';
import 'renditions.dart';
import 'streams.dart';

part 'image_records.dart';

/// Read variants only from a single media record. An enclosing document's
/// images or videos list represents different works, never different widths
/// or bitrates of the first one.
class DeclaredMedia {
  final Uri? Function(dynamic) resolve;
  const DeclaredMedia(this.resolve);

  static String? text(Object? value) =>
      value is String && value.length <= 256 ? value.trim() : null;
  static String? mime(Map row) => text(row['encodingFormat'] ??
          row['mime_type'] ??
          row['mimeType'] ??
          row['contentType'] ??
          row['type'])
      ?.toLowerCase();
  Iterable<Object?> _records(Object? value) sync* {
    if (value is List) {
      yield* value.take(32);
    } else if (value is Map) {
      if (value.keys.any(const {'contentUrl', 'url', 'file', 'src'}.contains)) {
        yield value;
      } else {
        yield* value.values.take(32);
      }
    } else if (value is String) {
      yield value;
    }
  }

  List<MovieSource> streams(Map row, {Uri? primary, bool typed = false}) {
    final choices = <MovieSource>[];
    void add(Uri? uri, Map? details) {
      if (uri == null) return;
      final type = details == null ? null : mime(details);
      if (!directVideo(uri) && !videoMime(type) && !typed) return;
      final height = pixels(details?['height'] ??
          details?['quality'] ??
          details?['res'] ??
          details?['label']);
      final item = MovieSource.parse(uri, type: type, height: height);
      if (item != null) choices.add(item);
    }

    add(primary, row);
    for (final key in const ['encoding', 'encodings', 'sources']) {
      for (final variant in _records(row[key])) {
        if (variant is Map) {
          add(
              resolve(variant['contentUrl'] ??
                  variant['file'] ??
                  variant['src'] ??
                  variant['url']),
              variant);
        } else if (variant is String) {
          add(resolve(variant), null);
        }
      }
    }
    return MovieSource.rank(choices);
  }

  static Set<String> facts(Entry item) {
    final match = item.kind == Kind.album ? RouteShape(item.url) : null;
    return {
      'area:main',
      'hint:structured',
      if (item.topic case final topic?) topic.token,
      if (item.cover != item.url) 'hint:cover',
      if (item.chapter) 'hint:chapter',
      if (match != null) 'path:${match.pattern}',
      if (match != null && match.family.isNotEmpty) 'family:${match.family}',
      if (item.kind == Kind.image && item.original != null) 'hint:original',
    };
  }
}
