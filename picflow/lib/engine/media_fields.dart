/// Shared by transport, HTML, syndication and structured records. No DOM
/// dependency is needed to decide whether a declared resource is playable.
typedef Resolver = Uri? Function(String? raw);

String? mediaType(String? type) {
  if (type == null || type.length > 512) return null;
  return type.split(';').first.trim().toLowerCase();
}

bool imageMime(String? type) {
  final value = mediaType(type);
  return value != null && value.startsWith('image/') && !value.contains('svg');
}

bool videoMime(String? type) {
  final value = mediaType(type);
  return value != null &&
      (value.startsWith('video/') ||
          const {
            'application/vnd.apple.mpegurl',
            'application/mpegurl',
            'application/x-mpegurl',
            'application/dash+xml'
          }.contains(value));
}

final _size = RegExp(r'^\d{1,5}(?!\d)');
int dimension(String? value) {
  if (value == null || value.length > 32 || value.trimRight().endsWith('%')) {
    return 0;
  }
  return int.tryParse(_size.firstMatch(value.trimLeft())?[0] ?? '') ?? 0;
}

int pixels(Object? value) {
  if (value is Map) value = value['value'];
  if (value is num && value.isFinite && value > 0 && value <= 100000) {
    return value.round();
  }
  return value is String ? dimension(value) : 0;
}
