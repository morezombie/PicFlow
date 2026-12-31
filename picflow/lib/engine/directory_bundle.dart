part of 'directory.dart';

/// Several named regions share one real address. The identity of each
/// region is its observed heading and location, never an invented URL.
class DirectoryBundle {
  final Source page;
  final List<DirectoryRange> ranges;
  final ReadPlan? base;
  DirectoryBundle(this.page, this.ranges, {this.base});

  final _choices = <DirectoryRange, ReadPlan>{};
  final _picked = <DirectoryRange>{};
  int get count => _picked.length;
  int get pathCount =>
      (base?.paths.length ?? 0) +
      _picked.fold<int>(0, (n, range) => n + _choices[range]!.paths.length);
  bool selected(DirectoryRange range) => _picked.contains(range);
  bool known(DirectoryRange range) =>
      base?.paths.any((path) => _inside(path, range)) ?? false;
  bool needsLesson(DirectoryRange range) =>
      range.level.stage.branches && !_choices.containsKey(range);
  bool _inside(RouteBranch path, DirectoryRange range) {
    final level = path.levels.first;
    return level.stage == range.level.stage &&
        level.match.require.containsAll(range.level.match.require) &&
        level.also.every((pattern) =>
            pattern.require.containsAll(range.level.match.require));
  }

  void choose(DirectoryRange range, {ReadPlan? taught}) {
    if (!ranges.contains(range) || known(range)) {
      throw const FormatException('该分区已订阅或不在本页。');
    }
    if (taught == null && _picked.remove(range)) return;
    if (taught == null && needsLesson(range)) {
      throw const FormatException('请先进入一部作品，选好正文。');
    }
    final next = taught ?? _choices[range] ?? ReadPlan([range.level]);
    if (!next.root ||
        next.pinned ||
        !next.paths.every((p) => _inside(p, range))) {
      throw const FormatException('请保留本页的分区范围。其他栏目可退出多选后单独添加。');
    }
    final before = _picked.contains(range) ? _choices[range]!.paths.length : 0;
    if (pathCount + next.paths.length - before > ReadPlan.maxBranches) {
      throw const FormatException('同一入口最多 8 种读法，请先取消其他分区。');
    }
    _choices[range] = next;
    _picked.add(range);
  }

  ReadPlan compile() {
    if (_picked.isEmpty) throw const FormatException('请先勾选分区。');
    final labels = <String>{
      for (final path in base?.paths ?? const <RouteBranch>[])
        path.label.toLowerCase(),
    };
    final added = <RouteBranch>[];
    // Display order comes from the publisher, independent of tap order.
    for (final range in ranges) {
      if (!_picked.contains(range)) continue;
      for (final path in _choices[range]!.paths) {
        final title = path.label.isEmpty ? range.name : path.label;
        var label = title;
        for (var n = 2; !labels.add(label.toLowerCase()); n++) {
          label = '${String.fromCharCodes(title.runes.take(35))} $n';
        }
        added.add(path.named(label));
      }
    }
    final plan = ReadPlan.combine(added);
    return base?.additional(plan) ?? plan;
  }
}
