part of 'model.dart';

/// Content roles published on the link or in a route coordinate. The
/// decision stored in a plan is categorical. Query values, slugs and
/// individual work titles are not persisted as discriminators.
enum WorkTopic {
  pictures('图集'),
  films('视频'),
  comics('漫画');

  final String label;
  const WorkTopic(this.label);
  String get token => 'topic:$name';
  static const _coordinates = {
    'type',
    'kind',
    'medium',
    'media',
    'content_type',
    'post_type',
    'category',
    'format'
  };
  static WorkTopic? _parse(String? raw) {
    if (raw == null || raw.length > 80) return null;
    return switch (raw.trim().toLowerCase().split('/').last) {
      'gallery' ||
      'galleries' ||
      'imagegallery' ||
      'photogallery' ||
      'album' ||
      'albums' ||
      'photo' ||
      'photos' ||
      'image' ||
      'images' ||
      '相册' ||
      '图集' ||
      '圖集' =>
        pictures,
      'video' ||
      'videos' ||
      'videoobject' ||
      'movie' ||
      'movies' ||
      'clip' ||
      'clips' ||
      'film' ||
      'watch' ||
      '视频' ||
      '影片' =>
        films,
      'manga' ||
      'comic' ||
      'comics' ||
      'comicstory' ||
      'comicissue' ||
      'manhwa' ||
      'manhua' ||
      '漫画' ||
      '漫畫' =>
        comics,
      _ => null,
    };
  }

  static WorkTopic? observe(Uri url, {String? declared}) {
    final kind = _parse(declared);
    if (kind != null) return kind;
    url = clientCoordinates(url) ?? url;
    WorkTopic? known;
    try {
      for (final field in url.queryParametersAll.entries) {
        if (!_coordinates.contains(field.key.toLowerCase())) continue;
        for (final value in field.value) {
          final next = _parse(value);
          if (next == null) continue;
          if (known != null && known != next) return null;
          known = next;
        }
      }
      if (known != null) return known;
      final path = url.pathSegments;
      // The final component may be an arbitrary post title.
      for (var i = 0; i + 1 < path.length && i < 8; i++) {
        known = _parse(path[i]) ?? known;
      }
    } on FormatException {
      return null;
    }
    return known;
  }
}
