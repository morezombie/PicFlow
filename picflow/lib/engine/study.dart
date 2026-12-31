import 'dart:async';
import 'workers.dart';
import 'outcome.dart';

import 'addresses.dart';
import 'execution.dart';
import 'directory.dart';
import 'list_search.dart';
import 'content_evidence.dart';
import 'induction.dart';
import 'intent.dart';
import 'model.dart';
import 'plan.dart';
import 'scheduling.dart';
import 'transport.dart';
import 'template.dart';

part 'path_search.dart';
part 'path_scope.dart';
part 'frontier.dart';
part 'discovery_queue.dart';
part 'study_cursor.dart';
part 'range_index.dart';
part 'range_contrast.dart';
part 'guide_index.dart';
part 'scope_advice.dart';
part 'representatives.dart';
part 'guided_path.dart';

class StudyPage {
  final Source source;
  final List<Proposal> groups;
  final bool cacheable;
  final _GuideIndex _guide;
  StudyLabels get labels => _guide.labels;
  StudyPage(this.source, this.groups, {this.cacheable = true})
      : _guide = _GuideIndex(source, groups);
  StudyPage._reuse(this.source, this.groups, this.cacheable, this._guide);
  factory StudyPage.infer(Source source) => _infer(source);
  StudyPage withLifetime(Source timed) =>
      StudyPage._reuse(timed, groups, cacheable && timed.reusable, _guide);
  ContentEvidence facts(Proposal group, {Entry? parent}) =>
      _guide.facts(source, group, parent);

  Proposal? preferred(ReadingGoal goal, {Entry? parent}) {
    Proposal? fallback;
    for (final group in groups) {
      if (group.items.isEmpty) continue;
      final evidence = facts(group, parent: parent);
      if (goal == ReadingGoal.here) {
        if (!group.branches) return group;
        continue;
      }
      if (evidence.incidental) continue;
      if (!group.branches && !goal.accepts(group.stage)) continue;
      if (evidence.suspectPoster) {
        fallback ??= group;
        continue;
      }
      return group;
    }
    return fallback;
  }

  /// Regions can resemble one another if a document has several rails of
  /// thumbnails. Show the ambiguity instead of merging them by score.
  RangeIndex get ranges => _guide.ranges;
  bool get ambiguous => _guide.ambiguous;

  String get guidance {
    if (source.inventory.players > 0 && source.inventory.movies == 0) {
      return '本站还有播放页，选择播放入口继续。';
    }
    if (source.inventory.teasers > 0 && source.inventory.movies == 0) {
      return '页面上的视频更像预览。可从作品入口继续。';
    }
    if (source.embeddedPlayer && !groups.any((p) => p.stage == Stage.films)) {
      return '网页使用嵌入式播放器，未发现可直接播放的视频地址。';
    }
    if (groups.isEmpty && source.interactive) {
      return '页面需要浏览器加载。打开原网页，等内容出现后再选。';
    }
    if (groups.isEmpty) return '这一页没找到作品或媒体。可以换一个栏目，或在原网页选取。';
    if (ambiguous) return '找到多组相似内容，请选择想看的那一组。';
    return '选作品可以继续进入下一层，也可以直接订阅本页图片或视频。';
  }
}

StudyPage _infer(Source page) =>
    StudyPage(page, const Induction().options(page));

class _Inference implements PageTask<StudyPage> {
  final Source source;
  const _Inference(this.source);
  @override
  StudyPage execute() => _infer(source);
}

class _SeededPage implements PageTask<Journey> {
  final DirectorySeed examples;
  const _SeededPage(this.examples);
  @override
  Journey execute() {
    final choice = examples.select();
    final source = examples.page;
    final page =
        StudyPage(source, [choice, ...const Induction().options(source)]);
    return Journey(page, choice: choice);
  }
}

/// Memory belongs to one edit. Returning a level reuses the existing study.
/// Disposing the session releases snapshots and cancels pending network work.
class StudySession {
  final ReadSource? reader;
  final Priority priority;
  final Cancellation life = Cancellation();
  final _recent = <Uri, StudyPage>{};
  final _loading = InFlight<Uri, StudyPage>();
  StudySession({this.reader, this.priority = Priority.preview});

  Future<StudyPage> index(Source source, {Cancellation? cancel}) async {
    life.check();
    final signal = cancel ?? life;
    signal.check();
    final page = source.nodes.length > 120
        ? await runPageTask(source.url, priority, _Inference(source),
            label: '订阅范围', cancel: signal)
        : _infer(source);
    signal.check();
    return _retain(page);
  }

  Future<Journey> fromDirectory(DirectorySeed examples) async {
    life.check();
    final source = examples.page;
    final task = _SeededPage(examples);
    final result = examples.pages > 1 || source.nodes.length > 120
        ? await runPageTask(source.url, priority, task,
            label: '从已勾选样例选择同类', cancel: life)
        : task.execute();
    _retain(result.page);
    return result;
  }

  StudyPage _retain(StudyPage page) {
    life.check();
    final source = page.source;
    _recent.remove(source.url);
    if (!page.cacheable || !source.reusable || source.nodes.length > 12000) {
      return page;
    }
    _recent[source.url] = page;
    var cost = _recent.values.fold<int>(0, (s, p) => s + p.source.nodes.length);
    while (_recent.length > 1 && (_recent.length > 10 || cost > 12000)) {
      cost -= _recent.remove(_recent.keys.first)!.source.nodes.length;
    }
    return page;
  }

  Future<StudyPage> open(Uri url,
      {Uri? parent, bool refresh = false, Cancellation? cancel}) {
    life.check();
    if (!pageAllowed(url, from: parent)) {
      throw const FormatException('不能跟随跨站或操作链接');
    }
    final cached = _recent[url];
    if (!refresh && cached != null && cached.source.reusable) {
      return Future.value(cached);
    }
    return _loading.join(url, priority, (signal) async {
      final remove = life.listen(signal.cancel);
      try {
        return await _read(url, signal);
      } finally {
        remove();
      }
    }, cancel: cancel ?? life);
  }

  Future<StudyPage> _read(Uri url, Cancellation signal) async {
    signal.check();
    if (reader != null) {
      final source = await signal.bind(reader!(url));
      life.check();
      if (!pageAllowed(source.url, from: url)) {
        throw const FormatException('作品跳转到其他网站，请单独添加。');
      }
      return index(source, cancel: signal);
    }
    final result = await documents.transform(url, _infer,
        cancel: signal, priority: priority);
    signal.check();
    final page = result.value;
    final ttl = result.cache.noStore ? Duration.zero : result.cache.freshness;
    return _retain(
        ttl == null ? page : page.withLifetime(page.source.withExpiry(ttl)));
  }

  void trim() => _recent.clear();

  void close() {
    life.cancel();
    _recent.clear();
  }
}

class Hop {
  final StudyPage page;
  final Proposal group;
  final Entry? sample;
  const Hop(this.page, this.group, {this.sample});
  Uri get url => page.source.url;
  Stage get stage => group.stage;
}

class Journey {
  final List<Hop> prefix;
  final StudyPage page;
  final Proposal? choice;
  Journey(this.page, {Iterable<Hop> prefix = const [], this.choice})
      : prefix = List.unmodifiable(prefix);
  ContentEvidence? get evidence => choice == null
      ? null
      : page.facts(choice!, parent: prefix.lastOrNull?.sample);
  String get summary => hops
      .map((hop) => '${hop.group.items.length} 项${hop.stage.label}')
      .join(' → ');
  Uri get root => prefix.firstOrNull?.url ?? page.source.url;
  bool get finished =>
      choice != null && !choice!.branches && choice!.items.isNotEmpty;
  bool get dynamicSource =>
      page.source.surface == Surface.rendered ||
      prefix.any((p) => p.page.source.surface == Surface.rendered);
  List<Hop> get hops => [...prefix, if (choice != null) Hop(page, choice!)];
  late final RouteBranch branch = _compile();
  RouteBranch _compile() {
    if (!finished) throw const FormatException('请先进入作品，直到看到图片或视频');
    final steps = hops;
    return RouteBranch(
        steps.map((hop) => hop.group.level.revise(
            template: Template.learn(hop.group.result.hits,
                source: hop.page.source))),
        guards: {
          for (final (depth, hop) in steps.indexed)
            if (depth > 0) depth: RouteGuard.observe(hop.url)
        });
  }

  ReadPlan compile() => ReadPlan.combine([branch]);

  Journey at(int depth) {
    if (depth == prefix.length) return this;
    final step = prefix[depth];
    return Journey(step.page, prefix: prefix.take(depth), choice: step.group);
  }

  Journey select(Proposal proposal) =>
      Journey(page, prefix: prefix, choice: proposal);
  Journey revise({Stage? stage, Turn? turn}) {
    final current = choice;
    if (current == null) return this;
    if (stage != null && stage.branches && current.branches && turn == null) {
      return select(current.directory(page.source, stage));
    }
    final level = current.level.revise(stage: stage, turn: turn);
    return select(const Induction().propose(page.source, level));
  }

  bool get canChangeParent {
    final parent = prefix.lastOrNull;
    return finished &&
        parent != null &&
        parent.group.items.length > 1 &&
        parent.group.level.titles.empty &&
        parent.group.level.later.values.every((leaf) => leaf.titles.empty) &&
        parent.sample != null;
  }

  /// Correct how a set of links is read without throwing away the child's
  /// range or the proof that it was reached through a continuation page.
  Journey changeParent(Stage stage) {
    if (!canChangeParent ||
        stage == Stage.panels && choice?.stage != Stage.pictures) return this;
    final parent = prefix.last;
    if (stage == parent.stage) return this;
    final group = parent.group.directory(parent.page.source, stage);
    final old = parent.sample!;
    final Entry? sample;
    if (old is FollowingSample && old.belongsTo(parent.group)) {
      sample = FollowingSample._(group.result, old.pageNumber, old.expires,
          stage == Stage.chapters ? old.asChapter() : old.asWork());
    } else {
      sample = group.items.where((item) => item.url == old.url).firstOrNull;
    }
    if (sample == null) return this;
    return Journey(page,
        prefix: [
          ...prefix.take(prefix.length - 1),
          Hop(parent.page, group, sample: sample),
        ],
        choice: choice);
  }

  Journey replace(StudyPage other) {
    if (prefix.isNotEmpty && other.source.url.origin != root.origin) {
      throw const FormatException('网页已离开当前网站');
    }
    return Journey(other, prefix: prefix);
  }

  Future<Journey> enter(StudySession session, Entry entry,
      {Cancellation? cancel}) async {
    final group = choice;
    if (group == null ||
        !group.branches ||
        !(entry is FollowingSample && entry.belongsTo(group) ||
            group.items.any((e) => e.url == entry.url))) {
      throw const FormatException('请先选择要进入的作品');
    }
    if (prefix.length + 1 >= ReadPlan.maxLevels) {
      throw const FormatException('层级过多，可以从当前作品重新添加。');
    }
    final visited = {
      sequenceIdentity(page.source.url),
      for (final ancestor in prefix) sequenceIdentity(ancestor.url)
    };
    bool seen(Uri url) => visited.contains(sequenceIdentity(url));
    if (seen(entry.url)) throw const FormatException('这个链接指回前面的页面，请更换作品');
    final child =
        await session.open(entry.url, parent: page.source.url, cancel: cancel);
    if (seen(child.source.url)) throw const FormatException('网页跳转回了前面的层级');
    return descend(child, entry);
  }

  Journey descend(StudyPage child, Entry entry) {
    if (child.source.url.origin != root.origin) {
      throw const FormatException('作品已跳转到另一个网站');
    }
    return Journey(child,
        prefix: [...prefix, Hop(page, choice!, sample: entry)]);
  }
}

typedef BlockedStep = ({Journey parent, Entry sample, Object error});

class Recommendation {
  final Journey route;
  final String? caution;
  final int explored;
  final BlockedStep? failure;
  final bool needsChoice;
  final List<Journey> alternatives;
  const Recommendation(this.route, this.explored,
      {this.caution,
      this.needsChoice = false,
      this.failure,
      this.alternatives = const []});
  bool get automatic =>
      route.finished &&
      !needsChoice &&
      !route.dynamicSource &&
      route.evidence?.inferred != true;
}

class DiscoveryProgress {
  final Journey route;
  final Entry sample;
  final int visited;
  final Journey? preview;
  final bool sibling;
  const DiscoveryProgress(this.route, this.sample, this.visited, this.preview,
      {this.sibling = false});
  String get label => sibling
      ? '上一项较慢，同时读取同组的「${sample.label}」'
      : '第 ${route.prefix.length + 2} 层 · ${sample.label}';
}

typedef Progress = void Function(DiscoveryProgress step);

/// Best first traversal of candidate groups. Work is bounded independently
/// of the number of items retained in a group. Never crawl all descendants.
class Explorer {
  final StudySession session;
  final Progress? progress;
  final int documentBudget;
  final ReadingGoal goal;
  final Duration duration;
  Explorer(this.session,
      {this.progress,
      this.goal = ReadingGoal.automatic,
      this.documentBudget = 9,
      this.duration = const Duration(seconds: 25)});
  final _deadline = Cancellation();
  final _frontier = _Frontier();
  final _memory = _PathMemory();
  bool _sawRepeatedList = false;
  Journey? _partial;
  final _destinations = _Destinations();
  Journey? get _candidate => _destinations.first;
  double get _best => _destinations.score;
  BlockedStep? _issue;

  void _expand(Journey at, {bool locked = false}) {
    final analysis =
        _ReadingContext(at, goal, _memory.scope(at), locked: locked);
    _sawRepeatedList |= analysis.repeated;
    // A dead end cannot displace an editable choice with several more
    // possible works. Keep the deepest usable point for a manual handoff.
    final selection = locked
        ? at.choice
        : analysis.options.where((p) => p.branches).firstOrNull;
    if (_partial == null ||
        selection != null && at.prefix.length > _partial!.prefix.length) {
      _partial = selection == null ? at : at.select(selection);
    }
    for (final group in analysis.options) {
      if (!group.branches) analysis.offer(at.select(group), _destinations);
    }
    _frontier.offer(analysis, locked: locked);
  }

  Future<Recommendation> suggest(Journey start, {bool locked = false}) async {
    if (locked && start.choice == null) throw const FormatException('请先选择一组内容');
    final timer = Timer(duration, _deadline.cancel);
    final detach = session.life.listen(_deadline.cancel);
    try {
      return await _walk(start, locked: locked);
    } finally {
      timer.cancel();
      detach();
      _deadline.cancel();
    }
  }

  Future<Recommendation> _walk(Journey start, {required bool locked}) async {
    final budget = _VisitBudget(session, duration, _deadline);
    _frontier.seed(start);
    _expand(start, locked: locked);
    final queue = _DiscoveryQueue(
        budget,
        _frontier,
        documentBudget,
        (next, number, sibling) => progress?.call(DiscoveryProgress(
            next.route, next.entry, number, _candidate,
            sibling: sibling)));
    var slow = 0;
    while (queue.available) {
      session.life.check();
      if (!queue.active &&
          _destinations.decisive &&
          _best >= 46 &&
          _best >= _frontier.highest - 4) break;
      final outcome = await queue.next(allowSibling: !_destinations.decisive);
      final next = outcome.request;
      session.life.check();
      try {
        if (outcome.error case final error?) throw error;
        final visit = outcome.page!;
        slow = 0;
        if (!_frontier.arrived(next, visit)) continue;
        _expand(visit);
        if (_destinations.decisive &&
            _best >= 67 &&
            _candidate!.prefix.length > start.prefix.length &&
            (_candidate!.choice!.items.length > 1 || _destinations.confirmed)) {
          break;
        }
      } on Abandoned {
        session.life.check();
        _issue = (
          parent: next.route,
          sample: next.entry,
          error: TimeoutException('自动寻找已到时限')
        );
        break;
      } on Exception catch (e) {
        if (_issue == null ||
            _issue!.parent.prefix.length < next.route.prefix.length) {
          _issue = (parent: next.route, sample: next.entry, error: e);
        }
        final evidence = Evidence.of(e);
        if (evidence.pause ||
            evidence == Evidence.timeout && ++slow >= 2 ||
            evidence == Evidence.connection) {
          _issue = (parent: next.route, sample: next.entry, error: e);
          break;
        }
      }
    }
    session.life.check();
    final explored = queue.issued;
    var route = _candidate ?? _partial ?? start;
    if (route.finished &&
        !route.choice!.level.taught &&
        (!locked || route.prefix.length > start.prefix.length)) {
      final body = route.choice!.withoutCover(route.page.source);
      if (!identical(body, route.choice)) route = route.select(body);
    }
    var inferredPages = false, inferredChapters = false;
    if (_candidate != null && route.prefix.length > start.prefix.length) {
      final parent = route.prefix.last;
      final role = SequenceEvidence.classify(parent.group, route.choice!, goal);
      if (role != LinkRole.works &&
          !(locked && route.prefix.length == start.prefix.length + 1)) {
        final stage = role == LinkRole.pages ? Stage.panels : Stage.chapters;
        final updated = route.changeParent(stage);
        inferredPages = !identical(updated, route) && stage == Stage.panels;
        inferredChapters =
            !identical(updated, route) && stage == Stage.chapters;
        route = updated;
      }
    }

    if (_candidate == null) {
      return Recommendation(route, explored,
          needsChoice: true,
          failure: _issue,
          caution: _issue == null
              ? _sawRepeatedList
                  ? '下层有重复的作品列表或封面，已停止追踪。可手选正文或章节。'
                  : goal == ReadingGoal.automatic
                      ? route.page.guidance
                      : '没有找到符合「${goal.title}」的内容，可手选范围或在原网页上点选。'
              : '下一层读取失败，已保留当前位置。可改选作品或从原网页继续。');
    }
    final facts = route.evidence!;
    final weak = _best < 45 || facts.suspectPoster || facts.incidental;
    final ambiguous = _destinations.close ||
        route.hops.any((h) =>
            !h.group.level.taught &&
            (h.page.ambiguous || h.page.ranges.spansSections(h.group)));
    final repeatedSingle = _destinations.confirmed;
    final sparse = facts.sparse && !repeatedSingle;
    final problem = _issue;
    final paused = problem != null && Evidence.of(problem.error).pause;
    final blocked = problem != null &&
        (problem.parent.page.source.url == route.page.source.url ||
            problem.parent.prefix
                .any((hop) => hop.url == route.page.source.url));
    final risky = facts.inferred ||
        paused ||
        inferredPages ||
        inferredChapters ||
        weak ||
        ambiguous ||
        sparse ||
        blocked ||
        route.hops.any((h) => h.page.source.truncated);
    final caution = facts.inferred
        ? facts.warning
        : paused
            ? '网站暂停了后续访问，已保留当前结果。'
            : blocked
                ? '还没读到这组作品的正文，当前结果可能只是封面。'
                : inferredPages
                    ? '这组链接像是逐页图片。若每项都是独立作品，可在上面切换为作品列表。'
                    : inferredChapters
                        ? '目录有连续编号，点进去有多张图片。请确认每项是不是一章。'
                        : repeatedSingle
                            ? '同一目录的两个样例各有一张不同的图片。若它们属于同一部作品，可在上面切换为逐页图片。'
                            : sparse
                                ? facts.warning
                                : weak
                                    ? '这个范围可能含封面或推荐图，请检查预览。'
                                    : ambiguous
                                        ? '页面有几组相似内容，请确认范围。'
                                        : route.dynamicSource
                                            ? '本次使用了浏览器内容。再次打开时可能需要原网页。'
                                            : null;
    return Recommendation(route, explored,
        alternatives: List.unmodifiable(_destinations.others.where(
            (alternative) =>
                alternative.page.source.reusable &&
                alternative.page.cacheable &&
                alternative.prefix.every(
                    (hop) => hop.page.cacheable && hop.page.source.reusable))),
        caution: caution,
        needsChoice: risky,
        failure: blocked || paused ? _issue : null);
  }
}

/// A correction at a continuation may change the selected region and the
/// next link. It cannot reinterpret a list as pictures or rewrite its child.
class PageLesson {
  final ReadPlan plan;
  final StudyPage page;
  final Proposal choice;
  final Turn turn;
  const PageLesson(this.plan, this.page, this.choice, this.turn);

  ReadPlan apply({bool firstPanel = false}) {
    final layout = forStage(plan.current.stage, page, choice, turn);
    return firstPanel
        ? plan.panelBody(layout)
        : plan.following(page.source.form, layout);
  }

  static Level forStage(
      Stage kind, StudyPage page, Proposal choice, Turn turn) {
    if (choice.stage.kind != kind.kind || choice.result.hits.isEmpty) {
      throw FormatException('请在本页选择${kind.label}。');
    }
    return choice.level.withLater(const {}).revise(
      stage: kind,
      turn: turn,
      autoEnter: false,
      template: Template.learn(choice.result.hits),
      rendered: page.source.surface == Surface.rendered,
    );
  }
}
