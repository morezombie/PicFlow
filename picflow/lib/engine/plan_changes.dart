part of 'plan.dart';

/// Describe edits in reading order. Never print learned feature tokens,
/// signatures, example URLs or search terms into the management sheet.
extension PlanChanges on ReadPlan {
  Iterable<String> changesFrom(ReadPlan current) sync* {
    if (this == current) return;
    final before = current.paths[current.branch];
    final after = paths[branch];
    final differences = <String>[];
    if (paths.length != current.paths.length) {
      differences.add('读法数量 ${current.paths.length} → ${paths.length}');
    }
    if (branch != current.branch && paths.length == current.paths.length) {
      differences.add('优先使用${after.display(branch)}');
    }
    final start = current.cursor < cursor ? current.cursor : cursor;
    if (before.levels.length != after.levels.length) {
      differences
          .add('路径 ${before.levels.length} 层 → ${after.levels.length} 层');
    }
    for (var i = start;
        i < before.levels.length && i < after.levels.length;
        i++) {
      if (before._keys[i] == after._keys[i]) continue;
      final a = before.levels[i], b = after.levels[i];
      final reasons = <String>[];
      if (a.stage != b.stage) {
        reasons.add('${a.stage.label} → ${b.stage.label}');
      } else {
        if (a.rendered != b.rendered) {
          reasons.add(b.rendered ? '使用原网页' : '直接读取');
        }
        if (a.autoEnter != b.autoEnter) {
          reasons.add(b.autoEnter ? '自动进入正文' : '先看入口');
        }
        if (jsonEncode(a.titles) != jsonEncode(b.titles)) reasons.add('标题筛选');
        if (jsonEncode(a.turn) != jsonEncode(b.turn)) reasons.add('翻页方式');
        for (final form in PageForm.values) {
          if (jsonEncode(a.later[form]) != jsonEncode(b.later[form])) {
            reasons.add('后续页的${form.label}');
          }
        }
        if (jsonEncode(a.match) != jsonEncode(b.match) ||
            jsonEncode(a.also) != jsonEncode(b.also) ||
            reasons.isEmpty) reasons.add('${b.stage.label}范围');
      }
      differences.add('第 ${i + 1} 层 · ${reasons.join("、")}');
    }
    if (differences.isEmpty) {
      yield after.label != before.label ? '读法名称有变化' : '其他路径或匹配条件有变化';
      return;
    }
    yield* differences.take(3);
    if (differences.length > 3) yield '另有 ${differences.length - 3} 处变化';
  }
}
