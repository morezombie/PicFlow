import 'public_record.dart';

typedef _Key = (String, String);

/// Resolve JSON:API-style linkages within one response. The primary data
/// and relationship arrays determine order. An included record can never
/// introduce itself into a list, and an identifier never becomes an address.
class PublicationResources {
  final Map _root;
  final Map<_Key, Map?> _related = {};
  final Set<_Key> _active = {};
  int _steps = 32000;
  int _fields = 96000;
  bool truncated = false;
  PublicationResources._(this._root);

  static const _roles = {
    'works',
    'albums',
    'galleries',
    'posts',
    'articles',
    'comics',
    'books',
    'series',
    'chapters',
    'episodes',
    'volumes',
    'seasons',
    'images',
    'photos',
    'pictures',
    'videos',
    'movies',
    'media',
    'pages',
    'slides',
    'attachments',
    'files',
    'assets',
    'illustrations',
    'categories',
    'sections',
    'collections',
    'channels',
  };

  static const _lists = {
    'images',
    'slides',
    'photos',
    'pages',
    'gallery',
    'videos',
    'attachments',
    'works',
    'articles',
    'posts',
    'albums',
    'comics',
    'galleries',
    'chapters',
    'episodes',
    'volumes',
    'seasons',
    'sections',
    'collections',
    'categories',
    'channels',
  };

  static const _art = {
    'cover',
    'image',
    'poster',
    'thumbnail',
    'featuredImage'
  };

  static _Key? _key(Map resource) {
    final type = resource['type'], id = resource['id'];
    if (type is! String ||
        type.isEmpty ||
        type.length > 40 ||
        id is! String && id is! int) return null;
    final value = id.toString();
    if (value.isEmpty || value.length > 192) return null;
    return (type, value);
  }

  static String? _role(String name) {
    final type = name.toLowerCase();
    if (_roles.contains(type)) return type;
    if (_roles.contains('${type}s')) return '${type}s';
    if (type == 'category') return 'categories';
    if (type == 'gallery') return 'galleries';
    return null;
  }

  static PublicationResources? from(Map document) {
    final data = document['data'];
    bool typed(Object? row) =>
        row is Map &&
        _key(row) != null &&
        (row['attributes'] is Map || row['relationships'] is Map);
    if (!typed(data) && !(data is List && data.take(12).any(typed))) {
      return null;
    }
    final graph = PublicationResources._(document);
    final included = document['included'];
    if (included is List) {
      for (final row in included) {
        if (graph._related.length >= 16000) {
          graph.truncated = true;
          break;
        }
        if (row is! Map) continue;
        final id = _key(row);
        if (id == null || _role(id.$1) == null) continue;
        // Conflicting definitions are ambiguous, even if one looks usable.
        graph._related[id] = graph._related.containsKey(id) ? null : row;
      }
    }
    return graph;
  }

  bool get _full => _steps <= 0 || _fields <= 0;

  Iterable<({String role, Map fields})> get roots sync* {
    final data = _root['data'];
    for (final item in data is List ? data : [data]) {
      if (_full) {
        truncated = true;
        return;
      }
      if (item is! Map) continue;
      final key = _key(item);
      final role = key == null ? null : _role(key.$1);
      if (role == null) continue;
      final fields = _expand(item, 0);
      if (fields != null) yield (role: role, fields: fields);
    }
  }

  Map? _expand(Map reference, int depth) {
    if (_full || depth > 5) {
      truncated = true;
      return null;
    }
    _steps--;
    final key = _key(reference);
    if (key == null ||
        _role(key.$1) == null ||
        !publicRecord(reference) ||
        !_active.add(key)) return null;
    try {
      final resource =
          reference['attributes'] is Map || reference['relationships'] is Map
              ? reference
              : _related[key];
      if (resource == null || !publicRecord(resource)) return null;
      final raw = resource['attributes'];
      if (raw != null && raw is! Map || raw is Map && !publicRecord(raw)) {
        return null;
      }
      final attributes = raw is Map ? raw : const {};
      _fields -= attributes.length + 1;
      if (_fields < 0 || attributes.length > 256) {
        truncated = true;
        return null;
      }
      final links = resource['links'];
      final related = resource['relationships'];
      final result = <Object?, Object?>{
        'type': key.$1,
        ...attributes,
        // An API self link denotes a resource endpoint. Use only a
        // separately published presentation URL as the link to a work.
        if (attributes['url'] == null &&
            links is Map &&
            links['alternate'] != null)
          'href': links['alternate'],
      };
      if (related is! Map || related.isEmpty) return result;
      for (final row in related.entries) {
        if (--_fields <= 0 || _full) {
          truncated = true;
          break;
        }
        final name = row.key, relation = row.value;
        if (name is! String ||
            relation is! Map ||
            !publicRecord(relation) ||
            result[name] != null) continue;
        final data = relation['data'];
        if (_art.contains(name) && data is Map) {
          final picture = _expand(data, depth + 1);
          if (picture != null) result[name] = picture;
        } else if (_lists.contains(name) && data is List) {
          final rows = <Map>[];
          for (final member in data) {
            if (--_fields <= 0 || _full) {
              truncated = true;
              break;
            }
            if (member is! Map) continue;
            final child = _expand(member, depth + 1);
            if (child != null) rows.add(child);
          }
          if (rows.isNotEmpty) result[name] = rows;
        }
      }
      return result;
    } finally {
      _active.remove(key);
    }
  }
}
