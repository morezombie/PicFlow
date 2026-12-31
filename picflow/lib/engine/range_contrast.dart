part of 'study.dart';

/// Compare only groups from the exact same document. An address on a
/// different page does not establish a shared membership or reading order.
class RangeDifference {
  final int common, added, omitted;
  final Entry? example;
  final bool reordered;
  const RangeDifference._(
      this.common, this.added, this.omitted, this.example, this.reordered);
  bool get divergent =>
      common == 0 ||
      common < added ||
      common < omitted ||
      added == 0 && omitted == 0 && reordered;

  String get description {
    if (common == 0) return '与当前预览没有重合项';
    if (added == 0 && omitted == 0) {
      return reordered ? '内容相同，阅读顺序不同' : '本页内容和顺序相同';
    }
    return [
      '共有 $common 项',
      if (added > 0) '这组独有 $added 项',
      if (omitted > 0) '当前预览独有 $omitted 项',
      if (reordered) '共有项顺序有变化',
    ].join(' · ');
  }
}

class RangeContrast {
  final Source source;
  final Proposal selected;
  final _positions = <Uri, int>{};
  final _diffs = <Proposal, RangeDifference>{};
  RangeContrast(this.source, this.selected) {
    for (final item in selected.items) {
      _positions[source.targets.of(item)] = _positions.length;
    }
  }

  RangeDifference? compare(Source document, Proposal? candidate) {
    if (!identical(document, source) ||
        candidate == null ||
        candidate == selected ||
        candidate.stage != selected.stage) return null;
    return _diffs.putIfAbsent(candidate, () {
      var shared = 0, last = -1;
      Entry? extra, moved;
      for (final entry in candidate.items) {
        final position = _positions[source.targets.of(entry)];
        if (position == null) {
          extra ??= entry;
          continue;
        }
        shared++;
        if (position < last) moved ??= entry;
        last = position;
      }
      return RangeDifference._(shared, candidate.items.length - shared,
          _positions.length - shared, extra ?? moved, moved != null);
    });
  }
}
