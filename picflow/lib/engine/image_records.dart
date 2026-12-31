part of 'declared_media.dart';

/// A single photo in a manifest can have a display URI, an original and
/// multiple sizes. Keep these together before projecting the next list row.
class ImageRecord {
  final Uri primary;
  final Uri? thumbnail;
  final Renditions renditions;
  const ImageRecord(this.primary, this.thumbnail, this.renditions);
}

extension ImageRecords on DeclaredMedia {
  static final _width = RegExp(r'^([1-9]\d{1,4})(?:w|x[1-9]\d{1,4})$');

  ImageRecord? photo(Map row, {Uri? primary, Uri? thumb, bool typed = false}) {
    final formats = <Uri, int>{};
    final declaredSizes = <Uri>{};
    final details = row['media_details'];
    final dimensions = details is Map ? details : row;
    final width = pixels(dimensions['width']);
    final height = pixels(dimensions['height']);

    bool validPhoto(Uri? uri, {bool explicit = false}) =>
        uri != null &&
        pageAllowed(uri) &&
        !directVideo(uri) &&
        !uri.path.toLowerCase().endsWith('.svg') &&
        (explicit || directPicture(uri));

    Uri? address(Object? raw, {bool explicit = false}) {
      if (raw == null || raw is List) return null;
      final Uri? uri;
      if (raw is Map) {
        final mime = DeclaredMedia.mime(raw);
        if (videoMime(mime)) return null;
        explicit |= imageMime(mime);
        uri = resolve(raw['source_url'] ??
            raw['contentUrl'] ??
            raw['src'] ??
            raw['url'] ??
            raw['file']);
      } else {
        uri = resolve(raw);
      }
      return validPhoto(uri, explicit: explicit) ? uri : null;
    }

    void add(Uri? uri, int size, {bool measured = true}) {
      if (uri == null || size <= 0 || size > 100000) return;
      if (!measured && declaredSizes.contains(uri)) return;
      if (measured && declaredSizes.add(uri) || size > (formats[uri] ?? 0)) {
        formats[uri] = size;
      }
    }

    final declared = typed || imageMime(DeclaredMedia.mime(row));
    final original = address(
        row['original'] ??
            row['originalUrl'] ??
            row['original_url'] ??
            row['full'],
        explicit: declared);
    final main = validPhoto(primary, explicit: true)
        ? primary
        : address(row, explicit: declared);
    final fallback = thumb ??
        address(row['thumbnailUrl'] ??
            row['thumbnail_url'] ??
            row['thumbnail'] ??
            row['thumb'] ??
            row['preview']);
    final preview =
        validPhoto(fallback, explicit: thumb != null) ? fallback : null;
    add(main, width);
    add(preview, pixels(row['thumbnailWidth'] ?? row['thumbnail_width']));
    if (row['original'] case final Map data) {
      add(original, pixels(data['width']));
    }

    for (final list in [
      row['sizes'],
      row['renditions'],
      row['variants'],
      row['encoding'],
      if (details is Map) details['sizes']
    ]) {
      if (list == null) continue;
      if (list is Map &&
          !list.keys.any(const {
            'contentUrl',
            'source_url',
            'src',
            'url',
            'file'
          }.contains)) {
        for (final pair in list.entries.take(40)) {
          final candidate = pair.value;
          int size = candidate is Map ? pixels(candidate['width']) : 0;
          if (size == 0 && pair.key is String) {
            size =
                int.tryParse(_width.firstMatch(pair.key as String)?[1] ?? '') ??
                    0;
          }
          if (size > 0) add(address(candidate), size);
        }
      } else {
        for (final candidate in _records(list).whereType<Map>()) {
          add(address(candidate), pixels(candidate['width']));
        }
      }
    }
    final srcset = row['srcset'] ?? row['srcSet'];
    if (srcset is String) {
      for (final option
          in ImageSet.parse(srcset, layoutWidth: width).take(40)) {
        add(address(option.value, explicit: true), option.width,
            measured: option.declared);
      }
    }
    MapEntry<Uri, int>? biggest;
    for (final variant in formats.entries) {
      if (biggest == null || variant.value > biggest.value) biggest = variant;
    }
    final full = original ??
        (main == null || width > 0 && biggest != null && biggest.value > width
            ? biggest?.key
            : main);
    if (full == null) return null;
    final options = Renditions.published(
        formats.entries.map((variant) => Rendition(variant.key, variant.value,
            original: variant.key == full,
            declared: declaredSizes.contains(variant.key))),
        full: full,
        cover: preview,
        ratio: width > 0 && height > 0 ? width / height : null);
    final smaller = preview ?? (main != full ? main : null);
    return ImageRecord(full, smaller == full ? null : smaller, options);
  }
}
