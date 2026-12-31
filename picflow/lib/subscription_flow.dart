import 'package:flutter/foundation.dart';
import 'parser.dart';
import 'engine/lessons.dart';

sealed class EditState {
  final Journey? route;
  const EditState(this.route);
}

class Preparing extends EditState {
  final String message;
  final DiscoveryProgress? progress;
  const Preparing(super.route, this.message, {this.progress});
}

class DirectoryConflict extends EditState {
  final String explanation;
  const DirectoryConflict(this.explanation) : super(null);
}

class Choosing extends EditState {
  final String? message;
  final List<Journey> alternatives;
  final BlockedStep? interrupted;
  const Choosing(Journey super.route,
      {this.message, this.interrupted, this.alternatives = const []});
}

sealed class AwaitingUser extends EditState {
  final Uri target;
  final Entry? sample;
  const AwaitingUser(super.route, this.target, {this.sample});
}

class BrowserSelection extends AwaitingUser {
  const BrowserSelection(super.route, super.target, {super.sample});
}

class Interrupted extends AwaitingUser {
  final Object issue;
  const Interrupted(super.route, this.issue, super.target, {super.sample});
}

typedef MarkedPage = ({StudyPage page, Lesson lesson});

/// The UI renders one state. In-flight completions are scoped to a particular
/// command so a back gesture or browser choice cannot be undone by a late read.
class SubscriptionFlow extends ValueNotifier<EditState> {
  final Uri start;
  final ReadSource? reader;
  ReadingGoal goal = ReadingGoal.automatic;
  late StudySession _session = StudySession(reader: reader);
  final _trail = EditTrail();
  ReadingGoal _shownGoal = ReadingGoal.automatic;

  @override
  set value(EditState next) {
    final before = super.value;
    if (before is Choosing &&
        (before.route != next.route || next is! Choosing)) {
      _trail.record(before.route!, _shownGoal);
    }
    if (next is Choosing) _shownGoal = goal;
    super.value = next;
  }

  List<ReturnPoint> get history => _trail.choices(route, _lessons.root);

  bool revisit(ReturnPoint point) {
    if (_closed || !history.contains(point)) return false;
    if (busy) _cancel();
    goal = point.goal;
    value = Choosing(point.route, message: point.route.evidence?.warning);
    return true;
  }

  final _lessons = Lessons();
  List<RouteBranch> get learned => _lessons.paths;
  ReadPlan compile(Journey example) => _lessons.compile(example);
  ReadPlan? shared(Journey example, ReadPlan base) =>
      _lessons.shared(example, base);

  void includeParent(Journey updated) {
    final previous = route;
    if (_closed ||
        busy ||
        previous == null ||
        !previous.finished ||
        learned.isNotEmpty ||
        !identical(updated.page, previous.page) ||
        updated.prefix.length != previous.prefix.length + 1 ||
        updated.root.origin != previous.root.origin) return;
    final first = updated.prefix.first;
    value = Choosing(updated,
        message:
            '订阅入口已改为「${first.page.source.title}」。栏目首页有 ${first.group.items.length} 项。可点上方第一层调整范围。');
  }

  void learnAnother(Journey example) {
    if (!example.finished) return;
    _lessons.retain(example, [example], leaveRoom: true);
    if (example.prefix.isEmpty) {
      value = Choosing(example, message: '已记下这组内容。用「换范围」或「手选」添加本页的另一组。');
      return;
    }
    final fork = example.prefix.indexWhere(
        (hop) => hop.stage == Stage.works && hop.group.items.length > 1);
    value = Choosing(example.at(fork < 0 ? 0 : fork),
        message: '已保留本次读取方式。再点一件作品，选择正文。可补充相同类型的样例或另一种版式。');
  }

  void forget(RouteBranch path) {
    _lessons.forget(path);
    final state = value;
    if (state is Choosing) {
      value = Choosing(state.route!,
          message: state.message,
          interrupted: state.interrupted,
          alternatives: state.alternatives);
    }
  }

  int _generation = 0;
  bool _closed = false;

  SubscriptionFlow(this.start, {this.reader})
      : super(const Preparing(null, '正在读取页面'));
  bool get busy => value is Preparing;
  Journey? get route => value.route;
  bool _current(int version) => !_closed && version == _generation;

  Future<Journey?> startFrom(DirectorySeed lesson) async {
    final version = ++_generation;
    value = Preparing(null, lesson.range == null ? '正在从勾选项寻找同类内容' : '正在打开所选分区');
    try {
      if (lesson.page.url != start) throw const FormatException('样例不属于当前页面。');
      final seeded = await _session.fromDirectory(lesson);
      if (!_current(version)) return null;
      final group = seeded.choice!;
      value = Choosing(seeded,
          message: lesson.range != null
              ? '已选「${lesson.range!.name}」 · ${group.items.length} 项${group.stage.label}。${group.branches ? "点一项进入正文。" : "确认内容后即可保存。"}'
              : lesson.pages > 1
                  ? '用 ${lesson.count} 个样例串起 ${lesson.pages} 页。首页有 ${group.items.length} 项${group.stage.label}，可点一项选正文。'
                  : '你选了 ${lesson.count} 个样例，找到 ${group.items.length} 项${group.stage.label}。范围不对可点手选，或点一项查看正文。');
      return seeded;
    } catch (e) {
      if (_current(version)) {
        value = e is FormatException
            ? DirectoryConflict(e.message)
            : Interrupted(null, e, start);
      }
      return null;
    }
  }

  Future<void> begin(
      {Source? initial,
      StudyPage? prepared,
      bool guided = false,
      bool browser = false,
      bool refresh = false}) async {
    final version = ++_generation;
    final before = route;
    if (browser || initial == null && prepared == null && clientRoute(start)) {
      value = BrowserSelection(before, start);
      return;
    }
    value = Preparing(before, '正在读取首页和栏目');
    try {
      final page = prepared ??
          (initial == null
              ? await _session.open(start, parent: start, refresh: refresh)
              : await _session.index(initial));
      if (!_current(version)) return;
      if (page.source.url.origin != start.origin) {
        throw const FormatException('网页已跳转到其他网站，请单独添加。');
      }
      if (guided) {
        value = Choosing(Journey(page));
        return;
      }
      await _resolve(version, Journey(page));
    } catch (e) {
      if (_current(version)) value = Interrupted(before, e, start);
    }
  }

  Future<void> _resolve(int version, Journey position,
      {bool locked = false}) async {
    value = Preparing(position, '正在寻找图片、视频和章节');
    final match = await Explorer(_session, goal: goal, progress: (step) {
      if (_current(version)) {
        value = Preparing(step.route, step.label, progress: step);
      }
    }).suggest(position, locked: locked);
    if (!_current(version)) return;
    _present(match);
  }

  void reopen(Recommendation match) {
    if (_closed || match.route.root != start) return;
    _cancel();
    _present(match);
  }

  void _present(Recommendation match) {
    final path = match.route;
    final problem = match.failure;
    if (problem != null &&
        (!path.finished ||
            path.evidence?.sparse == true ||
            path.evidence?.suspectPoster == true)) {
      // Keep the matching directory visible. The fallback is still selectable
      // from comparison, but is never the default one-tap subscription.
      value = Choosing(problem.parent,
          interrupted: problem,
          alternatives: [if (path.finished) path, ...match.alternatives],
          message: path.finished
              ? '只找到疑似封面的单图，已停在目录。可重试，或换一件作品。'
              : '没读到下一层，可以重试或换一件作品。');
      return;
    }
    final selected = path.choice ??
        path.page.preferred(goal, parent: path.prefix.lastOrNull?.sample);
    value = Choosing(selected == null ? path : path.select(selected),
        interrupted: problem,
        alternatives: match.alternatives,
        message: match.caution);
  }

  void restoreSelection(EditState previous) {
    if (!_closed && previous is Choosing && value is BrowserSelection) {
      value = previous;
    }
  }

  void resumeInBrowser(BlockedStep step) {
    if (busy || _closed) return;
    value = BrowserSelection(step.parent, step.sample.url, sample: step.sample);
  }

  Future<void> retryStep(BlockedStep step) async {
    if (busy || _closed) return;
    value = Choosing(step.parent);
    await enter(step.sample);
  }

  void compare(Choosing current, Journey preview, List<Journey> keep) {
    if (_closed || current != value) return;
    final previous = current.route!;
    final choices = [previous, ...current.alternatives];
    if (!choices.contains(preview) ||
        keep.any((path) => !choices.contains(path) || !path.finished)) return;
    _lessons.retain(preview, keep);
    value = Choosing(preview,
        message:
            preview == previous ? current.message : preview.evidence?.warning,
        interrupted: current.interrupted,
        alternatives: List.unmodifiable(choices.where((e) => e != preview)));
  }

  void trim() {
    if (_closed) return;
    _session.trim();
    _trail.clear();
  }

  void _cancel() {
    _generation++;
    _session.close();
    if (!_closed) _session = StudySession(reader: reader);
  }

  void previewNow() {
    final state = value;
    if (_closed || state is! Preparing) return;
    final preview = state.progress?.preview;
    if (preview == null || !preview.finished) return;
    _cancel();
    value = Choosing(preview,
        message: preview.evidence?.warning ?? '已停止继续查找。请确认范围，或回上一级换一件作品。');
  }

  void stop() {
    final current = route;
    _cancel();
    if (current != null) {
      value = Choosing(current, message: '已停止自动识别，可以手动选取。');
    } else {
      value =
          Interrupted(null, const FormatException('已停止读取，输入的网址仍保留。'), start);
    }
  }

  void goTo(int depth) {
    final here = route;
    if (here == null) return;
    if (busy) _cancel();
    value = Choosing(here.at(depth));
  }

  void choose(Proposal proposal) {
    final current = route;
    if (current == null) return;
    if (busy) _cancel();
    if (proposal.branches && goal == ReadingGoal.here) {
      goal = ReadingGoal.automatic;
    }
    final next = current.select(proposal);
    value = Choosing(next, message: next.evidence?.warning);
  }

  void revise({Stage? stage, Turn? turn}) {
    final here = route;
    if (here == null || busy) return;
    value = Choosing(here.revise(stage: stage, turn: turn));
  }

  void changeParent(Stage role) {
    final state = value;
    if (state is! Choosing || _closed) return;
    final here = state.route!;
    final edited = here.changeParent(role);
    if (identical(edited, here)) return;
    final hint = switch (role) {
      Stage.works => '每个链接单独打开，作品列表可以随机浏览。',
      Stage.chapters => '每个链接作为一章，保留目录原顺序。',
      Stage.panels => '将链接中的图片依次展开，按原顺序连续阅读。',
      _ => null,
    };
    value = Choosing(edited, alternatives: state.alternatives, message: hint);
  }

  Future<void> seek(ReadingGoal target, {bool fromStart = false}) async {
    final current = route;
    if (current == null || busy) return;
    goal = target;
    final origin = fromStart ? current.at(0) : current;
    final version = ++_generation;
    try {
      await _resolve(version, Journey(origin.page, prefix: origin.prefix));
    } catch (e) {
      if (_current(version)) {
        value = Interrupted(origin, e, origin.page.source.url);
      }
    }
  }

  Future<void> continueAuto() async {
    final here = route;
    if (here == null || busy) return;
    final version = ++_generation;
    try {
      await _resolve(version, here, locked: here.choice != null);
    } catch (e) {
      if (_current(version)) value = Interrupted(here, e, here.page.source.url);
    }
  }

  Future<void> enter(Entry entry) async {
    final here = route;
    if (here == null || busy) return;
    final version = ++_generation;
    if (clientRoute(entry.url)) {
      value = BrowserSelection(here, entry.url, sample: entry);
      return;
    }
    value = Preparing(here, '正在进入 ${entry.label}');
    try {
      final deeper = await here.enter(_session, entry);
      if (!_current(version)) return;
      final group = deeper.page.preferred(goal, parent: entry);
      final next = group == null ? deeper : deeper.select(group);
      value = Choosing(next,
          message: next.evidence?.warning ??
              (group == null || deeper.page.ambiguous
                  ? deeper.page.guidance
                  : null));
    } catch (e) {
      if (_current(version)) {
        value = Interrupted(here, e, entry.url, sample: entry);
      }
    }
  }

  Future<void> retry() async {
    final current = value;
    if (current is Interrupted && current.sample != null) {
      await enter(current.sample!);
    } else if (route == null) {
      await begin(refresh: true);
    } else {
      await continueAuto();
    }
  }

  Future<MarkedPage?> acceptBrowser(Journey walk, {Kind? kind}) async {
    final previous = value;
    final here = route;
    final version = ++_generation;
    final entry = previous is AwaitingUser ? previous.sample : null;
    final expected = entry?.url ?? here?.page.source.url ?? start;
    value = Preparing(here, '正在整理网页中的标记');
    try {
      final page = walk.page;
      final snapshot = page.source;
      if (!pageAllowed(walk.root, from: expected)) {
        throw const FormatException('网页已离开原网站');
      }
      if (here != null &&
          (entry != null || here.prefix.isNotEmpty) &&
          pageIdentity(walk.root) != pageIdentity(expected)) {
        throw const FormatException('请从刚才的作品开始记录目录，或将当前页作为新订阅。');
      }
      final prefix = <Hop>[
        if (here != null) ...here.prefix,
        if (here != null && entry != null)
          Hop(here.page, here.choice!, sample: entry),
        ...walk.prefix,
      ];
      final visited = <String>{};
      for (final url in [...prefix.map((h) => h.url), snapshot.url]) {
        if (!visited.add(pageIdentity(url))) {
          throw const FormatException('选中的目录指回了之前的层级。');
        }
      }
      if (!_current(version)) return null;
      final current = Journey(page, prefix: prefix);
      final lesson = Lesson.fromMarks(snapshot, kind: kind);
      final groups = page.groups;
      final first = page.preferred(goal, parent: prefix.lastOrNull?.sample);
      final selection = first == null ? current : current.select(first);
      if (lesson.wanted.isNotEmpty || lesson.excluded.isNotEmpty) {
        value = Choosing(selection, message: '原网页标记已带入，请确认选中范围。');
        return (page: page, lesson: lesson);
      }
      value = Choosing(selection,
          message: groups.isEmpty
              ? page.guidance
              : walk.prefix.isEmpty
                  ? '已读取当前网页，请选择范围。'
                  : '已记下 ${walk.prefix.length} 层目录，请确认正文范围。');
      return null;
    } catch (e) {
      if (_current(version)) {
        value = Interrupted(here, e, expected, sample: entry);
      }
      return null;
    }
  }

  @override
  void dispose() {
    _closed = true;
    _trail.clear();
    _cancel();
    super.dispose();
  }
}
