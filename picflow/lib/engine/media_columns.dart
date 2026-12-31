part of 'structured.dart';

/// Last resort for a standalone JSON response. Look for repeated media
/// columns, independently of the site's vocabulary. Never search scripts,
/// guessed endpoints, individual scalar properties or arbitrary prose.
class _MediaColumns {
  final StructuredReader reader;
  _MediaColumns(this.reader);
  static final _field = RegExp(r'^[\p{L}_][\p{L}\d_-]{0,47}$', unicode: true);
  static final _skip = RegExp(
      r'(?:auth|account|user|private|profile|contact|avatar|password|token|session|cookie|secret|payment|analytics|tracking|advert|sponsor|banner|logo|icon|recommend|related|comment)',
      caseSensitive: false);
  static bool _publicKey(String key) =>
      _field.hasMatch(key) && !_skip.hasMatch(key);

  int _fields = 96000;
  int _tables = 48, _columns = 16;
  bool get _done =>
      _fields <= 0 || _tables <= 0 || _columns <= 0 || reader._full;

  void inspect(Object? data) {
    if (data is List) {
      _table(data, const [], const {});
    } else if (data is Map) {
      _descend(data, const []);
    }
    if (_done) reader.truncated = true;
  }

  void _descend(Map document, List<String> path) {
    if (path.length >= 5 || _done || !publicRecord(document)) return;
    for (final field in document.entries) {
      if (_done) return;
      _fields--;
      final name = field.key;
      if (name is! String || !_publicKey(name)) continue;
      final value = field.value;
      if (value is List && value.isNotEmpty) {
        _table(value, [...path, name], document);
      } else if (value is Map) {
        _descend(value, [...path, name]);
      }
    }
  }

  void _table(List rows, List<String> path, Map owner) {
    _tables--;
    final found = <(String, Kind), Map<int, Uri>>{};
    void observe(String field, Object? value, int index) {
      if (value is! String ||
          value.length > 8192 ||
          !LinkAttributes.explicitReference(value)) return;
      final target = reader._url(value);
      if (target == null || !pageAllowed(target)) return;
      final kind = directVideo(target)
          ? Kind.video
          : directPicture(target)
              ? Kind.image
              : null;
      if (kind == null) return;
      final key = (field, kind);
      if (found.length >= 32 && !found.containsKey(key)) return;
      (found[key] ??= {})[index] = target;
    }

    for (final (i, row) in rows.indexed) {
      if (--_fields <= 0) return;
      if (row is String) {
        observe('', row, i);
      } else if (row is Map && publicRecord(row)) {
        for (final field in row.entries) {
          if (--_fields <= 0) return;
          final key = field.key;
          if (key is! String || !_publicKey(key)) continue;
          final raw = field.value;
          if (raw is Map) {
            if (!publicRecord(raw)) continue;
            for (final nested in raw.entries) {
              if (--_fields <= 0) return;
              final second = nested.key;
              if (second is String && _publicKey(second)) {
                observe('$key.$second', nested.value, i);
              }
            }
          } else {
            observe(key, raw, i);
          }
        }
      }
    }
    for (final column in found.entries) {
      final values = column.value;
      if (values.length * 4 < rows.length * 3) continue;
      final first = values.values.first;
      if (rows.length > 1 && values.values.every((v) => v == first)) continue;
      if (_columns <= 0 || reader._full) return;
      final (field, kind) = column.key;
      final shape = [...path, '[]', field, kind.name].join('/');
      final origin = 'column-${sha256.convert(utf8.encode(shape))}';
      final group = 17 - _columns--;
      for (final hit in values.entries) {
        if (reader._full) return;
        reader._budget--;
        reader._add(hit.value, kind, origin,
            title: '第 $group 组 · ${hit.key + 1}');
      }
      reader._collectionLink(owner, origin);
    }
  }
}
