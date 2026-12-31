part of 'structured.dart';

/// The type and height after an Open Graph video belong to that record
/// alone. A shared player URL or thumbnail is never an alternative encoding.
extension _VideoMetadata on StructuredReader {
  void _playerLink(Uri player, Uri? poster, String? label) {
    if (player == here || !pageAllowed(player) || directPicture(player)) return;
    if (directVideo(player)) {
      _add(player, Kind.video, 'meta', thumb: poster, title: label);
      return;
    }
    embeddedPlayer = true;
    if (!pageAllowed(player, from: here) || !documentLink(player)) return;
    _add(player, Kind.album, 'player',
        title: label ?? '本站播放页',
        player: true,
        topic: 'VideoObject',
        thumb: poster);
  }

  void _readHead(Iterable<Element> elements) {
    Uri? player;
    String? type;
    int height = 0;
    void finish() {
      final target = player;
      player = null;
      if (target == null || target == here) return;
      if (directVideo(target) || videoMime(type)) {
        final source = MovieSource.parse(target, type: type, height: height);
        if (source != null) _add(target, Kind.video, 'meta', streams: [source]);
      } else if (type == 'text/html' || type == 'application/xhtml+xml') {
        _playerLink(target, null, null);
      }
    }

    for (final el in elements.take(512)) {
      if (_full) break;
      final key = (el.attributes['property'] ?? el.attributes['itemprop'])
          ?.toLowerCase();
      final raw = el.attributes['content'];
      switch (key) {
        case 'contenturl':
          final uri = _url(raw);
          if (uri == null) break;
          if (directVideo(uri)) _add(uri, Kind.video, 'meta');
          if (directPicture(uri)) _add(uri, Kind.image, 'meta');
          break;
        case 'og:video':
        case 'og:video:url':
          finish();
          player = _url(raw);
          type = null;
          height = 0;
          break;
        case 'og:video:secure_url':
          player = _url(raw) ?? player;
          break;
        case 'og:video:type':
          type = raw?.split(';').first.trim().toLowerCase();
          break;
        case 'og:video:height':
          height = dimension(raw);
          break;
      }
    }
    finish();
  }
}
