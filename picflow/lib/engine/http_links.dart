import 'addresses.dart';

typedef DocumentRelation = ({Uri url, String rel, String? mime});

/// Only relationship metadata from the final document response enters the
/// indexer. Do not forward header values, credentials or unrelated hints.
class HttpLinks {
  static final _spaces = RegExp(r'\s+');
  static Iterable<String> _split(String text, int separator) sync* {
    int from = 0;
    bool quoted = false, target = false, escaped = false;
    for (var i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (escaped) {
        escaped = false;
      } else if (target) {
        if (c == 62) target = false;
      } else if (quoted) {
        if (c == 92) escaped = true;
        if (c == 34) quoted = false;
      } else if (c == 34) {
        quoted = true;
      } else if (c == 60) {
        target = true;
      } else if (c == separator) {
        yield text.substring(from, i).trim();
        from = i + 1;
      }
    }
    if (!quoted && !target) yield text.substring(from).trim();
  }

  static String? _value(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.contains('\\')) return null;
    if (!trimmed.contains('"')) return trimmed;
    if (!trimmed.startsWith('"') ||
        !trimmed.endsWith('"') ||
        trimmed.length < 2) return null;
    final body = trimmed.substring(1, trimmed.length - 1);
    return body.contains('"') ? null : body;
  }

  static const _accepted = {
    'next',
    'up',
    'index',
    'collection',
    'contents',
    'alternate'
  };

  static List<DocumentRelation> parse(Uri here, List<String>? values) {
    if (values == null || values.isEmpty || values.length > 256) {
      return const [];
    }
    final text = values.join(',');
    if (text.length > 32768) return const [];
    final result = <DocumentRelation>[];
    for (final field in _split(text, 44).take(96)) {
      if (!field.startsWith('<')) continue;
      final end = field.indexOf('>');
      if (end < 2 || end > 8193) continue;
      final attributes = field.substring(end + 1).trim();
      if (!attributes.startsWith(';')) continue;
      String? rel, type;
      var safe = true;
      for (final part in _split(attributes.substring(1), 59)) {
        final split = part.indexOf('=');
        if (split <= 0) continue;
        final key = part.substring(0, split).trim().toLowerCase();
        if (key == 'anchor' || key == 'rel' && rel != null) {
          safe = false;
          break;
        }
        if (key == 'rel') {
          rel = _value(part.substring(split + 1))?.toLowerCase();
        }
        if (key == 'type') {
          type = _value(part.substring(split + 1))?.toLowerCase();
        }
      }
      if (!safe || rel == null) continue;
      final kinds = rel.split(_spaces).where(_accepted.contains).toSet();
      if (kinds.isEmpty) continue;
      final url = resolveNavigation(here, field.substring(1, end));
      if (url == null ||
          !pageAllowed(url, from: here) ||
          !documentLink(url) ||
          clientRoute(url) ||
          sequenceIdentity(url) == sequenceIdentity(here)) continue;
      for (final kind in kinds) {
        result.add(
            (url: url, rel: kind, mime: kind == 'alternate' ? type : null));
      }
    }
    return result;
  }
}
