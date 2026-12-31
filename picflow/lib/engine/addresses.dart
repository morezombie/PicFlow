/// The same transport policy applies to a typed address, a saved page,
/// a link in the index and every HTTP redirect.
bool valid(Uri? uri) =>
    uri != null &&
    uri.scheme == 'https' &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty &&
    uri.host.length <= 253 &&
    !uri.host.contains('%') &&
    uri.toString().length <= 8192 &&
    uri.port > 0 &&
    uri.port <= 65535;

final _action = RegExp(
    r'^(?:log[-_]?out|sign[-_]?(?:in|out|up)|login|register|join|checkout|cart|clear|delete|unsubscribe|remove|follow|report|vote|like|purchase)(?:\.[a-z0-9]+)?$',
    caseSensitive: false);
final _command = RegExp(r'^(?:act|action|do|operation|task|cmd|method)$',
    caseSensitive: false);

/// Pure document fragments are scroll positions. A hash router's path is
/// part of the visible page identity even though it never travels over HTTP.
bool clientRoute(Uri uri) =>
    uri.hasFragment &&
    (uri.fragment.startsWith('/') || uri.fragment.startsWith('!/'));

/// A coordinate for comparison only. A hash route must remain a relative
/// path and must never be handed to a downloader as a replacement URL.
Uri? clientCoordinates(Uri uri) {
  if (!clientRoute(uri)) return null;
  final hash = uri.fragment;
  final route = Uri.tryParse(hash.startsWith('!') ? hash.substring(1) : hash);
  if (route == null ||
      route.hasAuthority ||
      route.hasScheme ||
      route.hasFragment ||
      !route.path.startsWith('/')) return null;
  return route;
}

/// Exact address for a saved subscription or an explicit browser selection.
String pageIdentity(Uri uri) {
  if (clientRoute(uri)) return uri.toString();
  if (uri.path.isEmpty && !uri.hasQuery) return '${uri.origin}/';
  return uri.removeFragment().toString();
}

bool marketingField(String key) {
  final name = key.toLowerCase();
  return name.startsWith('utm_') || name == 'gclid' || name == 'fbclid';
}

/// Comparison only. Never send this key as a URL. Repeated keys can encode
/// ordered filters, so only sort the distinct names, never their values.
String sequenceIdentity(Uri uri) {
  if (clientRoute(uri)) {
    final route = clientCoordinates(uri);
    if (route == null) return pageIdentity(uri);
    final shell = sequenceIdentity(uri.removeFragment());
    final bang = uri.fragment.startsWith('!') ? '!' : '';
    return '$shell#$bang${_orderedPath(route)}';
  }
  if (!uri.hasQuery) return pageIdentity(uri);
  return '${uri.origin}${_orderedPath(uri)}';
}

String _orderedPath(Uri uri) {
  if (!uri.hasQuery) return uri.path.isEmpty ? '/' : uri.path;
  final fields = <String, List<String>>{};
  for (final part in uri.query.split('&')) {
    final split = part.indexOf('=');
    final key = split < 0 ? part : part.substring(0, split);
    if (!marketingField(key)) (fields[key] ??= []).add(part);
  }
  final names = fields.keys.toList()..sort();
  final query = names.expand((k) => fields[k]!).join('&');
  final path = uri.path.isEmpty ? '/' : uri.path;
  return '$path${query.isEmpty ? "" : "?$query"}';
}

/// Safe for short labels. Do not put session or signed query values into
/// a suggested title, an item subtitle, or a diagnostic.
String locationPath(Uri uri) {
  final path = uri.path.isEmpty ? '/' : uri.path;
  if (!clientRoute(uri)) return path;
  return '$path#${uri.fragment.split("?").first}';
}

Uri? webLocation(String value) {
  final address = Uri.tryParse(value);
  if (address == null || !valid(address)) return null;
  final normalized = clientRoute(address) ? address : address.removeFragment();
  return subscriptionAction(normalized) ? null : normalized;
}

final _secretField = RegExp(
    r'^(?:(?:access|id|refresh)[_-]?token|bearer|session(?:id)?|password|auth(?:orization)?|code)$',
    caseSensitive: false);

// A query parameter called code also occurs in ordinary indexes. Block
// credentials by their explicit parameter names, not by guessing at values.
final _secretQuery = RegExp(
    r'^(?:(?:access|id|refresh)[_-]?token|bearer|session(?:[_-]?id)?|password|authorization|client[_-]?secret|api[_-]?key|jsessionid|phpsessid)$',
    caseSensitive: false);

bool subscriptionAction(Uri uri) {
  try {
    if (clientRoute(uri)) {
      final route = clientCoordinates(uri);
      if (route == null ||
          route.queryParameters.keys.any(_secretField.hasMatch) ||
          subscriptionAction(route)) return true;
    }
    if (uri.pathSegments.any(_action.hasMatch)) return true;
    for (final param in uri.queryParametersAll.entries) {
      if (_secretQuery.hasMatch(param.key) ||
          _action.hasMatch(param.key) ||
          _command.hasMatch(param.key) && param.value.any(_action.hasMatch)) {
        return true;
      }
    }
    return false;
  } on FormatException {
    return true;
  }
}

bool pageAllowed(Uri uri, {Uri? from}) =>
    valid(uri) &&
    !subscriptionAction(uri) &&
    (from == null || uri.origin == from.origin);

final _video =
    RegExp(r'\.(?:m3u8|mp4|webm|m4v|mov|mpd)$', caseSensitive: false);
final _picture =
    RegExp(r'\.(?:jpe?g|png|webp|gif|avif|bmp|jfif)$', caseSensitive: false);
bool directVideo(Uri uri) => valid(uri) && _video.hasMatch(uri.path);
bool directPicture(Uri uri) => valid(uri) && _picture.hasMatch(uri.path);
final _file = RegExp(
    r'\.(?:zip|pdf|rar|7z|svg|js|css|docx?|xml|apk|exe|ico|epub|torrent|woff2?)$',
    caseSensitive: false);
bool documentLink(Uri uri) =>
    !directVideo(uri) && !directPicture(uri) && !_file.hasMatch(uri.path);

Uri? resolveNavigation(Uri base, String? raw) {
  if (raw == null || raw.length > 8192) return null;
  final value = raw.trim();
  if (value.isEmpty ||
      value.contains('\\') ||
      value.startsWith('#') &&
          !value.startsWith('#/') &&
          !value.startsWith('#!/')) return null;
  try {
    return webLocation(base.resolve(value).toString());
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

Uri? resolveWeb(Uri base, String? raw) {
  if (raw == null || raw.length > 8192) return null;
  final value = raw.trim();
  if (value.isEmpty || value.startsWith('#') || value.contains('\\')) {
    return null;
  }
  try {
    final uri = base.resolve(value).removeFragment();
    return valid(uri) ? uri : null;
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

/// Exposes no article slugs, query values, hosts or tokens to the plan.
/// A path family can support a structural decision, never trigger an adapter.
class RouteShape {
  final String family, pattern;
  RouteShape._(this.family, this.pattern);
  static final _token = RegExp(r'^[a-z][a-z_-]{1,28}$');
  static final _digits = RegExp(r'^\d+$');
  static final _script = RegExp(r'^[a-z_-]{1,28}\.(php|asp|aspx|jsp|cgi)$');
  static final _ext = RegExp(r'\.([a-z]{2,5})$');
  static final _numericPart = RegExp(r'[0-9]+');
  static String _segment(String segment) {
    if (_digits.hasMatch(segment)) return 'n';
    if (_script.hasMatch(segment)) return 'script';
    final suffix = _ext.firstMatch(segment)?[1];
    if (suffix != null) return 'file.$suffix';
    return _numericPart.hasMatch(segment) ? 'id' : 'word';
  }

  factory RouteShape(Uri uri) {
    uri = clientCoordinates(uri) ?? uri;
    final segments = uri.pathSegments
        .where((s) => s.isNotEmpty)
        .take(9)
        .map((s) => s.toLowerCase())
        .toList();
    final head = segments.firstOrNull ?? '';
    final family =
        segments.length >= 2 && _token.hasMatch(head) || _script.hasMatch(head)
            ? head
            : '';
    final keys = uri.queryParameters.keys
        .map((k) => k.toLowerCase())
        .where((key) => key.length <= 18 && _token.hasMatch(key))
        .take(4)
        .toList()
      ..sort();
    return RouteShape._(family,
        '${segments.map(_segment).join("/")}${keys.isEmpty ? "" : "?${keys.join("&")}"}');
  }
}
