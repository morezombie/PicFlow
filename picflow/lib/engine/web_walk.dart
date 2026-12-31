import 'capture_step.dart';
import 'addresses.dart';
import 'induction.dart';
import 'model.dart';
import 'plan.dart';
import 'scheduling.dart';
import 'study.dart';
import 'transport.dart';

class _Step {
  final StudyPage page;
  final Proposal? marked;
  const _Step(this.page, this.marked);

  static _Step directory(Source source) {
    if (source.nodes
        .any((n) => n.marker != null && n.entry.kind != Kind.album)) {
      throw const FormatException('记目录只用作品链接。已经选中图片或视频时，直接点「读取」。');
    }
    final lesson = Lesson.fromMarks(source, kind: Kind.album);
    final options = const Induction().options(source);
    final groups = options.where((p) => p.branches).toList();
    if (groups.isEmpty) {
      throw const FormatException('这一页没有可跟随的作品链接。若已到正文，直接点「读取」。');
    }
    if (lesson.wanted.isEmpty && lesson.excluded.isNotEmpty) {
      throw const FormatException('还需要标记一个想要的作品链接。');
    }
    final marked =
        lesson.wanted.isEmpty ? null : const Teaching().learn(lesson);
    return _Step(StudyPage(source, options), marked);
  }

  /// The observed destination must occur in a selected group. A same-origin
  /// redirect, unrelated search, or a server action cannot synthesize a hop.
  Hop follow(Uri target) {
    final expected = sequenceIdentity(target);
    final options = marked == null ? page.groups : [marked!];
    for (final group in options) {
      if (!group.branches) continue;
      for (final entry in group.items) {
        if (entry.identity == expected) return Hop(page, group, sample: entry);
      }
    }
    throw FormatException(marked == null
        ? '当前页不在上层目录的链接中。请返回目录，或撤销后从当前页开始。'
        : '这页不在刚才选中的范围里。请返回选择已标记的作品，或撤销上一层。');
  }
}

StudyPage _finalStep(Source page) {
  final kinds = {
    for (final node in page.nodes)
      if (node.marker != null) node.entry.kind
  };
  if (kinds.length > 1) {
    throw const FormatException('一次只选一组作品、图片或视频。可重新点选以取消，保存前能再教一种。');
  }
  return StudyPage.infer(page);
}

/// A user-initiated browser walk. Only explicit toolbar actions submit the
/// visible page. No network listeners, browser history or scripts are saved.
class WebWalk {
  final Uri start;
  final int available;
  final _life = Cancellation();
  final _steps = <_Step>[];
  final _links = <Hop>[];
  Journey? result;
  WebWalk(this.start, {this.available = ReadPlan.maxLevels});

  int get depth => _steps.length;

  CaptureStep undo() => CaptureStep(depth == 0 ? 0 : depth - 1, () {
        _life.check();
        if (depth > 0) {
          _steps.removeLast();
          if (_links.isNotEmpty) _links.removeLast();
        }
        result = null;
      });

  Future<CaptureStep> capture(Uri address, String html,
      {required bool finish, required Cancellation request}) async {
    _life.check();
    if (!pageAllowed(address, from: start)) {
      throw const FormatException('请返回原站继续选择。');
    }
    if (available <= depth || !finish && available <= depth + 1) {
      throw const FormatException('读取层级过深，可以从当前栏目重新添加。');
    }
    if (_steps
        .any((s) => pageIdentity(s.page.source.url) == pageIdentity(address))) {
      throw const FormatException('这层目录已经记下。请进入一部作品，或撤销后重选。');
    }
    final previous = _steps.lastOrNull?.follow(address);
    if (finish) {
      final page =
          await projectRendered(address, html, _finalStep, cancel: request);
      _life.check();
      final complete =
          Journey(page, prefix: [..._links, if (previous != null) previous]);
      return CaptureStep(depth, () {
        _life.check();
        result = complete;
      });
    }
    final step =
        await projectRendered(address, html, _Step.directory, cancel: request);
    _life.check();
    final cost = _steps.fold<int>(step.page.source.nodes.length,
        (n, s) => n + s.page.source.nodes.length);
    if (cost > 32000) throw const FormatException('选中目录很大，请从更具体的栏目开始。');
    return CaptureStep(depth + 1, () {
      _life.check();
      if (previous != null) _links.add(previous);
      _steps.add(step);
    });
  }

  void dispose() {
    _life.cancel();
    _steps.clear();
    _links.clear();
    result = null;
  }
}
