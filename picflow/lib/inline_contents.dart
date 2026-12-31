import 'engine/chapter_order.dart';
import 'engine/model.dart';

/// Ranges are over the final, de-duplicated presentation order. Repeated
/// short captions can belong to distinct chapters, so names are never keys.
class SectionSpan {
  final MediaSection part;
  final int first;
  int _end;
  int get length => _end - first;
  int get last => _end - 1;
  late final String search = part.title.toLowerCase();
  SectionSpan._(this.part, this.first) : _end = first + 1;
  bool contains(int index) => index >= first && index < _end;
}

class InlineContents {
  final _runs = <SectionSpan>[];
  int _length = 0;
  int get length => _runs.length;
  bool _multi = false;
  bool get visible => length > 1 && _multi;
  SectionSpan operator [](int index) => _runs[index];

  void append(Iterable<Entry> media) {
    for (final item in media) {
      final offset = _length++;
      final group = item.section;
      if (group == null || item.kind == Kind.album) continue;
      final tail = _runs.lastOrNull;
      if (tail != null && identical(tail.part, group) && tail._end == offset) {
        tail._end++;
        _multi = true;
      } else {
        _runs.add(SectionSpan._(group, offset));
        _multi |= group.chapter;
      }
    }
  }

  SectionSpan? at(int position) {
    var left = 0, right = length;
    while (left < right) {
      final mid = left + ((right - left) >> 1);
      final current = _runs[mid];
      if (current.contains(position)) return current;
      if (current.first > position) {
        right = mid;
      } else {
        left = mid + 1;
      }
    }
    return null;
  }

  final _lookup = PublicationSearch<SectionSpan>(chapters: true);
  List<SectionSpan> search(String input) {
    final rows = _lookup.indices(_runs, input, (span) => span.search);
    return rows == null
        ? List.unmodifiable(_runs)
        : [for (final i in rows) _runs[i]];
  }
}
