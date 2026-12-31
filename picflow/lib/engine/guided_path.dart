part of 'study.dart';

class _KnownLevel implements PageTask<Proposal> {
  final Source source;
  final Level level;
  const _KnownLevel(this.source, this.level);
  @override
  Proposal execute() => const Induction().propose(source, level);
}

/// User-directed learning within one batch. Project the selected structure
/// against each target's own pages. No title, URL, count or sample item is
/// copied. A partial match stops at an editable step.
class GuidedPath {
  final StudySession session;
  final ReadPlan example;
  final String origin;
  GuidedPath(this.session, this.example, this.origin);

  static bool supported(ReadPlan plan) =>
      plan.root &&
      !plan.pinned &&
      plan.paths.length == 1 &&
      !plan.needsBrowser &&
      plan.levels.every((level) => level.later.isEmpty && level.titles.empty);

  Future<Recommendation> follow(StudyPage root) async {
    if (!supported(example) || root.source.url.origin != origin) {
      throw const FormatException('请在同一网站选择一种普通读取方式。');
    }
    final signal = Cancellation();
    final unbind = session.life.listen(signal.cancel);
    final timer = Timer(const Duration(seconds: 25), signal.cancel);
    var position = Journey(root);
    var opened = 0;
    Recommendation pause(String label, {BlockedStep? failed}) =>
        Recommendation(position, opened,
            needsChoice: true, caution: label, failure: failed);
    try {
      final memory = _PathMemory();
      for (final level in example.levels) {
        signal.check();
        final source = position.page.source;
        if (source.surface == Surface.rendered || source.truncated) {
          return pause('第 ${opened + 1} 层需要在原网页或缩小范围后手选。');
        }
        final task = _KnownLevel(source, level);
        final group = source.nodes.length > 120
            ? await runPageTask(source.url, session.priority, task,
                label: '按示例读取栏目', cancel: signal)
            : task.execute();
        signal.check();
        if (group.items.isEmpty) {
          return pause('第 ${opened + 1} 层与示例不同，请选择${level.stage.label}。');
        }
        position = position.select(group);
        final facts = position.evidence!;
        final history = memory.scope(position);
        if (history.repeats(group)) {
          return pause('这组内容与上层作品或封面重复，请确认下一层。');
        }
        final notes = group.result.notes;
        if (notes.any(const {
              Advisory.uncertain,
              Advisory.sparse,
              Advisory.changed,
              Advisory.navigation,
              Advisory.limited
            }.contains) ||
            facts.incidental ||
            facts.inferred ||
            facts.suspectPoster ||
            (facts.sparse &&
                position.prefix.lastOrNull?.stage != Stage.panels) ||
            (level.stage == Stage.chapters &&
                !group.result.hits.any((node) => node.has('hint:chapter')))) {
          return pause(facts.warning ?? '第 ${opened + 1} 层存在不同排版，请手动确认。');
        }
        if (position.finished) return Recommendation(position, opened);
        if (opened >= 6) return pause('已到第 ${opened + 1} 层，点调整继续选择。');
        final sample =
            group.items.where((item) => !history.contains(item)).firstOrNull;
        if (sample == null) return pause('没有找到新的下层链接，请手选。');
        if (clientRoute(sample.url)) return pause('当前作品需要从原网页打开。');
        try {
          position = await position.enter(session, sample, cancel: signal);
          opened++;
        } on Abandoned {
          rethrow;
        } on Exception catch (e) {
          return pause('样例作品读取失败，可换一件作品。',
              failed: (parent: position, sample: sample, error: e));
        }
      }
      return pause('请选择正文内容。');
    } on Abandoned {
      session.life.check();
      return pause('本次寻找超时，点调整继续选择。');
    } finally {
      timer.cancel();
      unbind();
      signal.cancel();
    }
  }
}
