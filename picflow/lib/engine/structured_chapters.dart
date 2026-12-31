part of 'structured.dart';

/// Collapse container-only levels (volume → chapters → media) in the
/// published order. A genuine chapter link remains a navigable document.
/// Inline chapters are emitted independently as ordered media sections.
extension _ChapterLists on StructuredReader {
  static const _chapterKeys = ['chapters', 'episodes', 'chapterList'];
  static const _groups = ['volumes', 'chapterGroups', 'seasons'];

  String? _caption(Map data) {
    final value =
        DeclaredMedia.text(data['title'] ?? data['name'] ?? data['label']);
    return value == null || value.isEmpty ? null : compact(value);
  }

  String _numbered(String prefix, Object? number, int index) {
    final label = number is num || number is String ? number.toString() : '';
    final text = label.isEmpty || label.length > 24 ? '${index + 1}' : label;
    return '$prefix $text';
  }

  void _readChapters(Map parent) {
    for (final key in _chapterKeys) {
      final list = parent[key];
      if (list is List) {
        _chapterRows(list, null, parent);
      } else if (list is Map && publicRecord(list)) {
        final rows = list['items'] ?? list['nodes'] ?? list['data'];
        if (rows is List) {
          _chapterRows(rows, null, list);
        } else {
          // Some manifests use a map of volume captions to chapter lists.
          // Only consume explicit lists. Object keys never become URLs.
          for (final group in list.entries) {
            if (_full) return;
            _budget--;
            final children = group.value;
            if (group.key is! String || children is! List) continue;
            _chapterRows(children, compact(group.key as String), null);
          }
        }
      }
    }
    for (final field in _groups) {
      final groups = parent[field];
      if (groups is! List) continue;
      for (final (index, group) in groups.indexed) {
        if (_full) return;
        _budget--;
        if (group is! Map || !publicRecord(group)) continue;
        final title = _caption(group) ??
            _numbered(field == 'seasons' ? '季' : '卷', group['number'], index);
        final rows = group['chapters'] ??
            group['episodes'] ??
            group['chapterList'] ??
            group['items'];
        if (rows is List) {
          _chapterRows(rows, title, null);
        } else {
          final target =
              _reference(group['url'] ?? group['href'] ?? group['link']);
          if (target != null) {
            _add(target, Kind.album, 'volumes',
                title: title, topic: 'comic', thumb: _url(group['cover']));
          }
        }
      }
    }
  }

  void _chapterRows(List rows, String? volume, Map? owner, {int offset = 0}) {
    final before = out.length;
    for (final (index, row) in rows.indexed) {
      if (_full) return;
      _budget--;
      if (row is! Map || !publicRecord(row)) continue;
      final label = _caption(row) ??
          _numbered(
              '章节', row['number'] ?? row['chapterNumber'], index + offset);
      final name = volume == null || volume.isEmpty
          ? label
          : compact('$volume · $label');
      final section = MediaSection(name, chapter: true);
      _parts(row, section, 'inline-chapters');
      final url = _reference(row['url'] ??
          row['href'] ??
          row['link'] ??
          row['permalink'] ??
          row['path']);
      final visual = _recordCover(row, url, 'chapters', section);
      if (url == null || !documentLink(url)) continue;
      _add(url, Kind.album, 'chapters',
          title: name, chapter: true, picture: visual);
    }
    if (owner != null && before < out.length) {
      _linkRecords(owner, before);
    }
  }
}
