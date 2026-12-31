/// An index over entities explicitly published in one JSON-LD block.
/// Identifiers are local references, never requests. Limit traversal to
/// relationships that can carry a work, chapter, or media asset.
class LinkedData {
  final Map<String, Map> _entities = {};
  final _active = <String>{};
  static const _containers = {
    '@list',
    '@graph',
    'mainEntity',
    'itemListElement',
    'item',
    'image',
    'associatedMedia',
    'video',
    'hasPart',
    'encoding',
    'thumbnail',
    'chapter',
    'episode',
    'containsSeason'
  };
  int _remaining = 32000;
  bool truncated = false;

  LinkedData(Object? root) {
    _index(root, 0);
  }

  void _index(Object? value, int depth) {
    if (depth > 14 || _remaining <= 0) {
      truncated = true;
      return;
    }
    _remaining--;
    if (value is List) {
      for (final child in value) {
        if (_remaining <= 0) {
          truncated = true;
          return;
        }
        _index(child, depth + 1);
      }
    } else if (value is Map) {
      final key = value['@id'];
      if (key is String &&
          key.length <= 8192 &&
          key.isNotEmpty &&
          value.length > 1 &&
          _entities.length < 12000) {
        final earlier = _entities[key];
        if (earlier == null ||
            value.containsKey('contentUrl') &&
                !earlier.containsKey('contentUrl')) _entities[key] = value;
      }
      for (final name in _containers) {
        final child = value[name];
        if (child is List || child is Map) _index(child, depth + 1);
      }
    }
  }

  Object? expand(Object? value) {
    final id = value is Map ? value['@id'] : value;
    if (id is! String || !_entities.containsKey(id)) return value;
    final other = _entities[id]!;
    if (identical(value, other)) return value;
    if (value is Map && value.length > 1) {
      if (value.length > 96 || other.length > 96) return value;
      return {...other, ...value};
    }
    return other;
  }

  /// Resolve only within the current ancestry so a cycle terminates while
  /// another item list may still cite the same object in a different order.
  void visit(Object? value, void Function(Object?) read) {
    final node = expand(value);
    final key = node is Map ? node['@id'] : null;
    if (key is! String) {
      read(node);
      return;
    }
    if (!_active.add(key)) return;
    try {
      read(node);
    } finally {
      _active.remove(key);
    }
  }

  /// Process explicit lists and their owners before unrelated graph
  /// declarations. Within a collection the publisher's order is retained.
  static Iterable<dynamic> graph(List values) sync* {
    bool owner(Object? row) =>
        row is Map &&
        (row.containsKey('itemListElement') ||
            row.containsKey('mainEntity') ||
            row.containsKey('hasPart') ||
            row['image'] is List ||
            row['associatedMedia'] is List);
    for (final row in values) {
      if (owner(row)) yield row;
    }
    for (final row in values) {
      if (!owner(row)) yield row;
    }
  }
}
