import 'addresses.dart';

String readable(String text) {
  if (!text.contains('%')) return text;
  try {
    return Uri.decodeComponent(text);
  } on FormatException {
    return text;
  } on ArgumentError {
    return text;
  }
}

final _ordinal = RegExp(r'^[0-9]{1,9}$');
final _coordinate = RegExp(
    r'^(?:category|cat|channel|section|genre|topic|group|part|collection|album|book|volume|chapter|episode|page|paged|pg|p|forum|fid|cid|type|tid|sort|order)(?:_?id)?$');
const _ordering = {
  'desc': '降序',
  'asc': '升序',
  'latest': '最新',
  'new': '最新',
  'newest': '最新',
  'popular': '热门',
  'top': '热门',
  'rating': '评分',
  'likes': '点赞',
  'views': '浏览量',
  'comments': '评论',
  'date': '日期',
  'time': '时间',
  'title': '标题',
};

/// Reveal only short numeric section coordinates and known sort modes.
/// Query strings, cursors, signatures and search text stay off subtitles.
String locationLabel(Uri uri, {bool short = false}) {
  var path = readable(locationPath(uri));
  if (short) {
    final pieces = path.split('/').where((s) => s.isNotEmpty).toList();
    if (pieces.length > 2) {
      path = '…/${pieces.skip(pieces.length - 2).join('/')}';
    }
  }
  final labels = <String>{};
  void add(Uri location) {
    try {
      for (final row in location.queryParametersAll.entries) {
        final key = row.key.toLowerCase();
        if (!_coordinate.hasMatch(key)) continue;
        final value = row.value.singleOrNull?.toLowerCase();
        if (value == null) continue;
        if (_ordinal.hasMatch(value)) {
          labels.add('$key=$value');
        } else if ((key == 'sort' || key == 'order') &&
            _ordering.containsKey(value)) {
          labels.add(_ordering[value]!);
        }
        if (labels.length >= 3) return;
      }
    } on FormatException {
      return;
    } on ArgumentError {
      return;
    }
  }

  add(uri);
  if (clientRoute(uri) && labels.length < 3) {
    final fragment = clientCoordinates(uri);
    if (fragment != null) add(fragment);
  }
  return [path, ...labels].join(' · ');
}
