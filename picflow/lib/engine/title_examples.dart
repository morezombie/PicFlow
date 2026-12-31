import 'induction.dart';
import 'plan.dart';
import 'title_rule.dart';

/// Used only at the reader's request. Examples are tied to the projection
/// that will actually be shown. A link's other captions (e.g. an empty
/// thumbnail next to a titled card) must not decide the result.
class TitleExamples {
  final List<String> wanted;
  final List<String> excluded;
  TitleExamples._(this.wanted, this.excluded);

  factory TitleExamples.from(Lesson lesson, Proposal proposal) {
    if (proposal.stage != Stage.works) {
      throw const FormatException('标题筛选只适用于作品列表。');
    }
    final source = lesson.page;
    final index = source.targets;
    Set<Uri> targets(Set<int> ids) =>
        {for (final id in ids) index.target(source.nodes[id])};
    final positive = targets(lesson.wanted);
    final negative = targets(lesson.excluded);
    if (positive.any(negative.contains)) {
      throw const FormatException('同一件作品被同时标为想要和排除，请保留一个标记。');
    }
    final wanted = <String>{}, hidden = <String>{};
    for (final row in proposal.result.entries) {
      final url = index.of(row);
      if (positive.remove(url)) wanted.add(row.label);
      if (negative.contains(url)) hidden.add(row.label);
    }
    if (positive.isNotEmpty || wanted.isEmpty) {
      throw const FormatException('当前范围没有包含所有想看的作品，请调整标记。');
    }
    if (hidden.isEmpty) {
      throw const FormatException('这些排除项已经不在当前范围内，请改选其他排除项。');
    }
    if (hidden.intersection(wanted).isNotEmpty) {
      throw const FormatException('两边有相同的标题，关键词也无法区分。请改选栏目。');
    }
    return TitleExamples._(wanted.toList(), hidden.toList());
  }

  String? conflict(TitleRule rule) {
    for (final title in wanted) {
      if (!rule.accepts(title)) return '会漏掉想看的「$title」';
    }
    for (final title in excluded) {
      if (rule.accepts(title)) return '仍会显示排除的「$title」';
    }
    return null;
  }

  // Offer literal phrases found on one side only. Never infer a standing
  // preference from language, domain, or the contents of the media.
  static final _words = RegExp(
      r'[A-Za-zÀ-ÖØ-öø-ÿА-Яа-яЁё]{2,32}|[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]{2,32}');
  static final _tags = RegExp(r'[\[【(（#]([^#\]】)），,、\n]{2,24})[\]】)）#]');
  List<String> phrases({required bool include}) {
    final titles = include ? wanted : excluded;
    final other =
        (include ? excluded : wanted).map((s) => s.toLowerCase()).toList();
    final counts = <String, int>{};
    for (final row in titles.take(24)) {
      final text = row.toLowerCase();
      final terms = {
        for (final m in _tags.allMatches(text)) m[1]!.trim(),
        for (final m in _words.allMatches(text)) m[0]!,
      };
      for (final word in terms.take(18)) {
        if (word.isEmpty || other.take(24).any((s) => s.contains(word))) {
          continue;
        }
        counts[word] = (counts[word] ?? 0) + 1;
      }
    }
    final sorted = counts.keys.toList()
      ..sort((a, b) {
        final frequency = counts[b]!.compareTo(counts[a]!);
        if (frequency != 0) return frequency;
        final width = a.length.compareTo(b.length);
        return width != 0 ? width : a.compareTo(b);
      });
    return sorted.take(6).toList();
  }
}
