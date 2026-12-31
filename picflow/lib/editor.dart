import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, PlatformException;
import 'subscription_flow.dart';
import 'browser.dart';
import 'checks.dart';
import 'parser.dart';
import 'photo.dart';
import 'pages.dart';
import 'common_ui.dart';
import 'teach_page.dart';
import 'engine/point_selection.dart';
import 'reader.dart';

part 'point_picker.dart';
part 'range_picker.dart';
part 'route_choices.dart';
part 'parent_picker.dart';
part 'recovery_page.dart';
part 'example_sheet.dart';
part 'study_window.dart';
part 'picture_advice.dart';

typedef RuleResult = ({
  Uri url,
  String name,
  ReadPlan plan,
  ReadReport check,
  PreviewDraft? preview
});

class RuleEditor extends StatefulWidget {
  final Uri url;
  final String name;
  final String? suggestedName;
  final Source? initialPage;
  final StudyPage? prepared;
  final bool startInBrowser, allowParent, guided;
  final String? stageLabel;
  final DirectorySeed? directoryExamples;
  final Recommendation? recommendation;
  final ReadingGoal goal;
  final Future<bool> Function()? onOriginal;
  final Future<bool> Function(RuleResult)? onSave;
  final ReadSource read;
  final int? repairDepth;
  const RuleEditor(this.url,
      {super.key,
      this.name = '',
      this.suggestedName,
      this.initialPage,
      this.prepared,
      this.startInBrowser = false,
      this.guided = false,
      this.allowParent = false,
      this.stageLabel,
      this.directoryExamples,
      this.recommendation,
      this.goal = ReadingGoal.automatic,
      this.onOriginal,
      this.onSave,
      this.read = readPage,
      this.repairDepth});
  @override
  State<RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends SaveBoundary<RuleEditor>
    with TransientMemory<RuleEditor> {
  late final flow = SubscriptionFlow(widget.url,
      reader: widget.read == readPage ? null : widget.read);
  final _scroll = ScrollController(keepScrollOffset: false);
  final _find = TextEditingController();
  final _searchResults = ListSearch<Entry>();
  final _focus = FocusNode();
  final _drafts = Expando<MarkDraft>();
  final _windows = _StudyWindows();
  final _advice = Expando<PictureAdvice>();
  final _exampleFilter = Expando<_MarkedItems>();
  Proposal? _lastChoice;
  void _changedRoute() {
    final state = flow.value;
    final choice = state is Choosing ? state.route?.choice : null;
    final previous = _lastChoice;
    if (!identical(previous, choice)) {
      if (previous != null) _exampleFilter[previous]?.release();
      _searchResults.clear();
      _lastChoice = choice;
    }
    _windows.leave(choice);
  }

  final _positions = Expando<({String text, double offset})>();
  int _viewRevision = 0;
  final _path = ScrollController();
  String filter = '';
  bool searching = false;
  bool _external = false;
  bool _closing = false;
  late bool _details = widget.repairDepth != null || widget.startInBrowser;
  late bool _pointing = widget.guided;
  bool _guidedPreview = false;
  void _startPicking(Journey route) {
    if (!_guidedPreview &&
        widget.repairDepth == null &&
        flow.learned.isEmpty &&
        route.prefix.isNotEmpty) {
      _returnTo(0);
    }
    setState(() {
      _details = false;
      _pointing = true;
      _guidedPreview = false;
    });
    _resetView();
  }

  void _toggleDetails() {
    setState(() => _details = !_details);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  String? _title;

  @override
  void initState() {
    super.initState();
    flow.addListener(_changedRoute);
    flow.goal = widget.goal;
    final match = widget.recommendation;
    final seed = widget.directoryExamples;
    if (seed != null) {
      flow.startFrom(seed).then((route) {
        if (!mounted || route == null) return;
        if (seed.pages > 1 &&
            route.choice?.result.next != null &&
            identical(route, flow.route)) {
          unawaited(_nextPage(route, cachedOnly: true));
        }
        final lesson = seed.examples;
        if (lesson == null) return;
        final source = route.page.source;
        _drafts[source] = MarkDraft()
          ..keep(
              Kind.album,
              Lesson(source, wanted: lesson.wanted, excluded: lesson.excluded),
              false);
      });
    } else if (match != null && match.route.root == widget.url) {
      flow.reopen(match);
    } else {
      flow.begin(
          guided: widget.guided,
          initial: widget.initialPage,
          prepared: widget.prepared,
          browser: widget.startInBrowser);
    }
    if (flow.value is BrowserSelection && browserAvailable) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _browser();
      });
    }
  }

  @override
  void releaseUnused() {
    flow.trim();
    _windows.trim(flow.route?.choice);
    _searchResults.clear();
  }

  @override
  void dispose() {
    flow.removeListener(_changedRoute);
    _windows.close();
    flow.dispose();
    _scroll.dispose();
    _find.dispose();
    _focus.dispose();
    _path.dispose();
    super.dispose();
  }

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  // Bookmarks belong to an exact candidate, not a URL. Switching to another
  // range on the same page must not carry along an unrelated search.
  void _remember() {
    final choice = flow.route?.choice;
    if (choice == null || !_scroll.hasClients || flow.value is! Choosing) {
      return;
    }
    _positions[choice] = (text: _find.text, offset: _scroll.offset);
    _focus.unfocus();
  }

  void _resetView({bool restore = false}) {
    if (!mounted) return;
    final token = ++_viewRevision;
    final range = flow.route?.choice;
    final prior = restore && range != null ? _positions[range] : null;
    final text = prior?.text ?? '';
    _focus.unfocus();
    _find.value = TextEditingValue(
        text: text, selection: TextSelection.collapsed(offset: text.length));
    setState(() {
      filter = text.trim().toLowerCase();
      searching = text.isNotEmpty;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _viewRevision) return;
      if (_scroll.hasClients) {
        final target =
            (prior?.offset ?? 0).clamp(0.0, _scroll.position.maxScrollExtent);
        _scroll.jumpTo(target.toDouble());
      }
      if (_path.hasClients) _path.jumpTo(_path.position.maxScrollExtent);
    });
  }

  void _returnTo(int depth) {
    _remember();
    flow.goTo(depth);
    _resetView(restore: true);
  }

  Future<void> _history() async {
    final points = flow.history;
    final selected = await showModalBottomSheet<ReturnPoint>(
        context: context,
        useSafeArea: true,
        builder: (ctx) => ListView.builder(
              shrinkWrap: true,
              itemCount: points.length + 1,
              itemBuilder: (_, index) {
                if (index == 0) {
                  return const ListTile(
                      title: Text('回到刚才的选择'),
                      subtitle: Text('只列出本次添加中仍可复用的页面。已保留的读法不受影响。'));
                }
                final point = points[index - 1];
                final route = point.route;
                final sample = route.choice?.items.firstOrNull;
                return ListTile(
                  leading: sample == null
                      ? const Icon(Icons.history)
                      : SampleThumb(sample, route.page.source.url, size: 44),
                  title: Text(route.page.source.title,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                      [
                        point.goal.title,
                        if (route.summary.isNotEmpty) route.summary,
                        if (route.choice != null) route.choice!.reason
                      ].join(' · '),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis),
                  onTap: () => Navigator.pop(ctx, point),
                );
              },
            ));
    if (!mounted || selected == null) return;
    _remember();
    if (!flow.revisit(selected)) {
      _message('这份页面内容已过期，请从目录重新进入。');
      return;
    }
    _resetView(restore: true);
  }

  Future<void> _continue() async {
    _remember();
    final operation = flow.continueAuto();
    _resetView();
    await operation;
    if (mounted && flow.value is Choosing) _resetView(restore: true);
  }

  void _back() {
    if (writing) return;
    if (searching) {
      _resetView();
      return;
    }
    final route = flow.route;
    if (flow.busy && route != null) {
      flow.stop();
      return;
    }
    if (flow.value is AwaitingUser && route != null) {
      _returnTo(route.prefix.length);
      return;
    }
    if (_guidedPreview &&
        !_details &&
        flow.value is Choosing &&
        route != null) {
      _startPicking(route);
      return;
    }
    if (!_pointing &&
        !_details &&
        flow.value is Choosing &&
        route?.finished == true) {
      Navigator.pop(context);
      return;
    }
    if (route != null && route.prefix.isNotEmpty) {
      _returnTo(route.prefix.length - 1);
      return;
    }
    Navigator.pop(context);
  }

  Future<void> _example(Journey current) async {
    final found = await showModalBottomSheet<ExampleMatch>(
        isScrollControlled: true,
        useSafeArea: true,
        context: context,
        builder: (_) => _ExampleSheet(current));
    if (!mounted || found == null || flow.route != current) return;
    final step = current.at(found.depth);
    final source = step.page.source;
    final sample = source.nodes[found.id];
    final type = sample.entry.kind;
    final draft = _drafts[source] ?? MarkDraft();
    final identity = source.targets.target(sample);
    final lesson = Lesson(source,
        wanted: {...?(draft.positive[type]), found.id},
        excluded: (draft.negative[type] ?? const <int>{}).where(
            (id) => source.targets.target(source.nodes[id]) != identity));
    draft.keep(type, lesson, draft.tight.contains(type));
    _drafts[source] = draft;
    _remember();
    final proposal = await Navigator.push<Proposal>(
        context,
        MaterialPageRoute(
            builder: (_) =>
                TeachPage(step.page, draft: draft, preferred: type)));
    if (!mounted || proposal == null || current != flow.route) return;
    flow.goTo(found.depth);
    flow.choose(proposal);
    _resetView();
  }

  Future<void> _teach([Lesson? lesson]) async {
    final route = flow.route;
    if (route == null) return;
    final draft = lesson != null
        ? MarkDraft()
        : _drafts[route.page.source] ?? MarkDraft();
    _drafts[route.page.source] = draft;
    final proposal = await Navigator.push<Proposal>(
        context,
        MaterialPageRoute(
            builder: (_) => TeachPage(route.page,
                draft: draft,
                initial: lesson,
                preferred: route.choice?.stage.kind)));
    if (!mounted || proposal == null || flow.route != route) return;
    flow.choose(proposal);
    _resetView();
  }

  Future<void> _browser({BlockedStep? resume}) async {
    if (_external || flow.busy) return;
    _external = true;
    final previous = flow.value;
    if (resume != null) {
      _remember();
      flow.resumeInBrowser(resume);
    }
    final current = flow.value;
    try {
      final target = current is AwaitingUser
          ? current.target
          : flow.route?.page.source.url ?? widget.url;
      final depth = (flow.route?.prefix.length ?? 0) +
          (widget.repairDepth ?? 0) +
          (current is AwaitingUser && current.sample != null ? 1 : 0);
      final page =
          await guideInBrowser(target, available: ReadPlan.maxLevels - depth);
      if (!mounted || page == null || current != flow.value) return;
      _remember();
      final marked = await flow.acceptBrowser(page);
      if (!mounted) return;
      _resetView();
      if (marked != null) await _teach(marked.lesson);
    } on FormatException catch (e) {
      _message(e.message);
    } finally {
      if (mounted && resume != null && current == flow.value) {
        flow.restoreSelection(previous);
        _resetView(restore: true);
      }
      _external = false;
    }
  }

  Future<void> _goal(Journey route) async {
    final result =
        await chooseGoal(context, flow.goal, restart: route.prefix.isNotEmpty);
    if (!mounted || result == null || flow.route != route) return;
    _remember();
    await flow.seek(result, fromStart: result != ReadingGoal.here);
    _resetView();
  }

  Future<void> _ranges(Journey current) async {
    final selection = await showModalBottomSheet<Proposal>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (ctx) => _RangePicker(current, () => unawaited(_teach())));
    if (!mounted || selection == null) return;
    flow.choose(selection);
    _resetView();
  }

  Future<void> _turns(Journey route) async {
    final source = route.page.source;
    final result = await chooseTurn(context, source, route.choice, _message);
    if (mounted && result != null) flow.revise(turn: result);
  }

  Future<void> _nextPage(Journey route, {bool cachedOnly = false}) async {
    if (!mounted ||
        !identical(flow.route, route) ||
        route.choice == null ||
        flow.busy) return;
    final window = _windows.forRoute(route, flow.reader);
    if (window.job != null || window.feed.next == null) return;
    final operation = window.more(
      route.prefix.isEmpty ? widget.directoryExamples : null,
      cachedOnly: cachedOnly,
    );
    setState(() {});
    await operation;
    if (mounted && identical(flow.route, route)) setState(() {});
  }

  bool Function(Entry) _firstPageOverlap(Proposal owner) {
    final ids = owner.items.map((e) => e.identity).toSet();
    return (item) => ids.contains(item.identity);
  }

  Future<void> _chooseFollowing(Journey route, {bool restart = false}) async {
    final owner = route.choice!;
    if (flow.busy || !identical(flow.route, route)) return;
    final current = _windows.forRoute(route, flow.reader);
    if (current.job != null) return;
    final ticket = current.cursor.request(restart: restart);
    if (ticket == null || (!restart && current.feed.next != ticket.url)) return;
    final target = ticket.url;
    final snapshot = (restart ? null : current.cursor.mismatch) ??
        (route.prefix.isEmpty
            ? widget.directoryExamples?.snapshot(target)
            : null);
    final selection = await Navigator.push<FollowingChoice>(
        context,
        MaterialPageRoute(
            builder: (_) => ContinuationEditor.beforeSave(
                  target,
                  route.page.source.url,
                  ticket,
                  route.prefix.length,
                  captured: snapshot,
                  prior: restart
                      ? _firstPageOverlap(owner)
                      : current.feed.includes,
                )));
    if (!mounted || selection == null || !identical(flow.route, route)) return;
    final revised = selection.result;
    try {
      _windows.adopt(route, flow.reader, selection);
    } on FormatException catch (e) {
      _message(e.message);
      return;
    }
    _remember();
    if (!restart) _positions[revised] = _positions[owner];
    flow.choose(revised);
    _resetView(restore: !restart);
  }

  Widget _more(Journey route) {
    final window = _windows[route.choice];
    final job = window?.job;
    if (job != null) {
      return ReadMeter(job.activity, stop: () => setState(window!.stop));
    }
    final issue = window?.issue;
    final page = window?.feed.pagesRead ?? 1;
    final next = window == null ? route.choice?.result.next : window.feed.next;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (window?.status case final status?)
        Text(status, style: const TextStyle(color: muted)),
      if (issue != null)
        RetryWindow(issue,
            builder: (context, paused) =>
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                      issue is FormatException
                          ? issue.message
                          : subscriptionIssue(issue, '后续页'),
                      style: const TextStyle(color: rose)),
                  TextButton(
                      onPressed: paused ? null : () => _nextPage(route),
                      child: Text(paused ? '等待网站恢复' : '重试第 ${page + 1} 页')),
                ]))
      else if (route.choice?.level.visibleLater == true)
        const Text('后续页需要通过原网页读取。', style: TextStyle(color: muted))
      else if (next != null)
        TextButton.icon(
            icon: const Icon(Icons.expand_more),
            onPressed: () => _nextPage(route),
            label: Text('预览第 ${page + 1} 页')),
      if (next != null)
        TextButton.icon(
            onPressed: () => _chooseFollowing(route),
            icon: const Icon(Icons.tune),
            label: Text('点选第 ${page + 1} 页的内容')),
      if (window != null &&
          page >= 2 &&
          (next == null ||
              issue != null ||
              route.choice?.level.later.isNotEmpty == true))
        TextButton.icon(
            onPressed: () => _chooseFollowing(route, restart: true),
            icon: const Icon(Icons.first_page),
            label: const Text('返回第 2 页重新选择')),
    ]);
  }

  Future<void> _open(Journey route, Entry entry) async {
    final group = route.choice!;
    if (group.branches) {
      _remember();
      final operation = flow.enter(entry);
      _resetView();
      await operation;
      if (mounted && flow.value is Choosing) _resetView(restore: true);
      return;
    }
    final source = route.page.source;
    final preview = _windows[group]?.feed;
    final ref = preview?.originOf(entry) ?? source.url;
    final items = preview?.entries ?? group.items;
    if (entry.kind == Kind.video) {
      await pushScreen(context, Playback(entry, ref));
    } else {
      await pushScreen(
          context,
          Reader(items, items.indexOf(entry), ref,
              originOf: preview?.originOf,
              contents: preview?.contents,
              title: source.title));
    }
  }

  String _subscriptionName(Source source) {
    final title = _title ??
        (widget.name.isNotEmpty
            ? widget.name
            : source.url == widget.url
                ? widget.suggestedName ?? source.title
                : source.title);
    return title.trim().isEmpty ? source.url.host : title;
  }

  Future<void> _save(Journey route) async {
    if (!route.finished || _closing) return;
    _closing = true;
    try {
      var plan = flow.compile(route);
      final common = flow.shared(route, plan);
      var share = false;
      var autoEnter = false;
      final source = route.prefix.firstOrNull?.page.source ?? route.page.source;
      var title = _subscriptionName(source);
      final repair = widget.repairDepth != null;
      final simple = !_details &&
          !repair &&
          !plan.needsBrowser &&
          common == null &&
          plan.paths.length == 1 &&
          widget.name.isEmpty &&
          widget.stageLabel == null;
      final ok = simple
          ? true
          : await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                      title:
                          Text(widget.stageLabel ?? (repair ? '保存调整' : '确认订阅')),
                      content: SingleChildScrollView(
                          child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            if (!repair)
                              TextFormField(
                                  initialValue: title,
                                  autocorrect: false,
                                  decoration:
                                      const InputDecoration(labelText: '订阅名称'),
                                  onChanged: (s) => title = s.trim()),
                            const SizedBox(height: 12),
                            Text(source.url.host,
                                style: const TextStyle(color: mint)),
                            Text(route.hops
                                .map((h) =>
                                    '${h.stage.label} ${h.group.items.length}${h.sample is FollowingSample ? "（从第 ${(h.sample as FollowingSample).pageNumber} 页举例）" : ""}')
                                .join(' → ')),
                            const SizedBox(height: 8),
                            if (plan.paths.length > 1) ...[
                              Text('共 ${plan.paths.length} 种读取方式',
                                  style: const TextStyle(color: mint)),
                              for (final path in plan.paths.skip(1))
                                Text(path.levels
                                    .map((e) => e.stage.label)
                                    .join(' → ')),
                            ],
                            const Text('数量来自当前各层样例，不限制后续内容。',
                                style: TextStyle(fontSize: 12, color: muted)),
                            if (plan.hasEntrances)
                              StatefulBuilder(
                                  builder: (_, update) => CheckboxListTile(
                                      contentPadding: EdgeInsets.zero,
                                      title: const Text('直接进入正文'),
                                      subtitle:
                                          const Text('只有一个明确的阅读入口时，省去中间那次点击。'),
                                      value: autoEnter,
                                      onChanged: (value) => update(
                                          () => autoEnter = value == true))),
                            if (common != null)
                              StatefulBuilder(
                                  builder: (_, update) => CheckboxListTile(
                                      contentPadding: EdgeInsets.zero,
                                      title: const Text('用共同特征作备用范围'),
                                      subtitle: const Text(
                                          '同类作品有共同的正文结构。原范围失效或明显缺图时，可尝试这组共同特征。'),
                                      value: share,
                                      onChanged: (value) =>
                                          update(() => share = value == true))),
                            if (repair && widget.repairDepth != 0)
                              const Text('保留前面的目录，只调整从这里开始的读取方式。'),
                            if (plan.needsBrowser)
                              const Text('页面依赖浏览器时，可能需要在原网页再次读取。'),
                          ])),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('继续调整')),
                        FilledButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: Text(widget.stageLabel ?? '保存'))
                      ]));
      if (!mounted || ok != true || flow.route != route) return;
      _title = title;
      if (share && common != null) plan = common;
      if (autoEnter) plan = plan.enterDirectly(true);
      final RuleResult result = (
        url: source.url,
        name: title.isEmpty ? source.url.host : title,
        plan: plan,
        preview: PreviewDraft.capture(route, plan),
        check: ReadReport(plan.needsBrowser ? Evidence.browser : Evidence.draft)
      );
      final write = widget.onSave;
      if (write != null && !await accept(() => write(result))) return;
      if (!mounted) return;
      pages.rememberPreview(route, program: plan);
      Navigator.pop<RuleResult>(context, result);
    } on FormatException catch (e) {
      _message(e.message);
    } finally {
      _closing = false;
    }
  }

  Widget _trail(Journey route) {
    final steps = route.prefix;
    return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        controller: _path,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(children: [
          for (final (index, hop) in steps.indexed) ...[
            ActionChip(
                label: Text('${hop.stage.label} ${hop.group.items.length}'),
                onPressed: () {
                  _returnTo(index);
                }),
            const Icon(Icons.chevron_right, color: muted, size: 18)
          ],
          Text('第 ${steps.length + 1 + (widget.repairDepth ?? 0)} 层',
              style: const TextStyle(color: mint, fontWeight: FontWeight.bold))
        ]));
  }

  Future<void> _parent(Journey route) async {
    _remember();
    final updated = await Navigator.push<Journey>(context,
        MaterialPageRoute(builder: (_) => _ParentPicker(route, widget.read)));
    if (!mounted || updated == null || !identical(route, flow.route)) return;
    _title = null;
    flow.includeParent(updated);
    _resetView(restore: true);
  }

  Future<void> _titles(Journey route, Proposal choice) async {
    final rule = await chooseTitles(
        context, choice.level.titles, choice.result.entries,
        editing: true);
    if (!mounted || rule == null || !identical(flow.route, route)) return;
    final changed = Proposal(choice.level.revise(titles: rule), choice.result,
        choice.score, choice.reason);
    if (changed.items.isEmpty) {
      _message('这一页没有符合条件的作品，请换一个关键词。');
      return;
    }
    _remember();
    flow.choose(changed);
    _resetView();
  }

  Widget _tools(Journey route) {
    final choice = route.choice;
    final next = choice?.result.next;
    return Wrap(spacing: 8, runSpacing: 4, children: [
      ActionChip(
          label: Text(flow.goal == ReadingGoal.automatic
              ? '找图集、漫画或视频'
              : '目标 · ${flow.goal.title}'),
          avatar: const Icon(Icons.travel_explore, size: 17),
          onPressed: () => _goal(route)),
      if (widget.allowParent &&
          route.finished &&
          flow.learned.isEmpty &&
          route.prefix.length + 2 <= ReadPlan.maxLevels &&
          (route.prefix.firstOrNull?.page.source ?? route.page.source)
                  .surface !=
              Surface.direct)
        ActionChip(
            label: const Text('订阅所在栏目'),
            avatar: const Icon(Icons.drive_folder_upload_outlined, size: 17),
            onPressed: () => _parent(route)),
      if (route.page.groups.isNotEmpty)
        ActionChip(
            label: Text('换范围 · ${route.page.groups.length} 组'),
            avatar: const Icon(Icons.layers_outlined, size: 17),
            onPressed: () => _ranges(route)),
      if (route.page.source.nodes.isNotEmpty)
        ActionChip(
            label: const Text('手选'),
            avatar: const Icon(Icons.touch_app_outlined, size: 17),
            onPressed: () => _teach()),
      if (route.page.source.nodes.isNotEmpty || route.prefix.isNotEmpty)
        ActionChip(
            label: const Text('用链接举例'),
            avatar: const Icon(Icons.link, size: 17),
            onPressed: () => _example(route)),
      if (choice != null)
        ActionChip(
            label: Text(choice.level.turn.mode == TurnMode.stop
                ? '仅此页'
                : next == null
                    ? '设置翻页'
                    : '已识别下页'),
            avatar: const Icon(Icons.last_page, size: 17),
            onPressed: () => _turns(route)),
      if (route.finished &&
          (route.prefix.isNotEmpty || route.page.groups.length > 1))
        ActionChip(
            label: Text(route.prefix.isEmpty ? '再选一组' : '再教一种作品'),
            avatar: const Icon(Icons.add, size: 17),
            onPressed: () {
              try {
                _remember();
                flow.learnAnother(route);
                _resetView(restore: true);
              } on FormatException catch (e) {
                _message(e.message);
              }
            }),
      for (final path in flow.learned)
        InputChip(
            label: Text(
                '已记 · ${path.levels.last.stage.label} ${path.levels.length} 层'),
            onDeleted: () => flow.forget(path)),
      if (choice != null &&
          choice.stage == Stage.works &&
          !choice.result.hits.any((hit) => hit.has('hint:reader')))
        ActionChip(
            label: Text(choice.level.titles.empty
                ? '按标题筛选'
                : '已筛选 · ${choice.items.length}/${choice.result.entries.length}'),
            avatar: const Icon(Icons.filter_list, size: 17),
            onPressed: () => _titles(route, choice)),
      if (choice != null && choice.branches)
        _directoryRoles(choice, (stage) => flow.revise(stage: stage)),
    ]);
  }

  Widget _directoryRoles(Proposal group, ValueChanged<Stage> select,
      {bool parent = false, bool panels = true}) {
    final locked = !group.level.titles.empty ||
        group.level.later.values.any((leaf) => !leaf.titles.empty);
    if (locked) {
      return const Chip(label: Text('清除标题筛选后可更改用途'));
    }
    return PopupMenuButton<Stage>(
        tooltip: '选择这些链接的打开方式',
        initialValue: group.stage,
        onSelected: select,
        itemBuilder: (_) => [
              const PopupMenuItem(
                  value: Stage.works, child: Text('作品列表 · 每项单独打开')),
              const PopupMenuItem(
                  value: Stage.chapters, child: Text('章节目录 · 保持顺序')),
              if (panels)
                const PopupMenuItem(
                    value: Stage.panels, child: Text('逐页图片 · 按链接展开图片')),
            ],
        child: Chip(
            avatar: const Icon(Icons.account_tree_outlined, size: 16),
            label: Text('${parent ? "上层 · " : ""}${group.stage.label} ▾')));
  }

  Future<void> _compare(Choosing state) async {
    final result = await showModalBottomSheet<_Comparison>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _RouteChoices(state, flow.learned));
    if (result == null || !mounted || state != flow.value) return;
    final switching = result.preview != state.route;
    if (!switching && result.keep.isEmpty) return;
    try {
      if (switching) _remember();
      flow.compare(state, result.preview, result.keep);
      if (switching) _resetView(restore: true);
    } on FormatException catch (e) {
      _message(e.message);
    }
  }

  Widget _blocked(BlockedStep step) {
    final browser = clientRoute(step.sample.url);
    return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('第 ${step.parent.prefix.length + 2} 层 · ${step.sample.label}',
              maxLines: 1, overflow: TextOverflow.ellipsis),
          Text(subscriptionIssue(step.error, '作品'),
              style: const TextStyle(color: muted)),
          Wrap(spacing: 8, children: [
            if (!browser)
              TextButton.icon(
                  icon: const Icon(Icons.refresh),
                  label: const Text('重试这件作品'),
                  onPressed: () async {
                    _remember();
                    await flow.retryStep(step);
                    if (mounted) _resetView(restore: true);
                  }),
            if (browserAvailable)
              TextButton.icon(
                  icon: const Icon(Icons.public),
                  label: const Text('在原网页选这件作品'),
                  onPressed: () => _browser(resume: step)),
          ]),
        ]));
  }

  Widget _body(Choosing state, Journey route) {
    final choice = route.choice;
    final source = route.page.source;
    final preview = _windows[choice]?.feed;
    final list = preview?.entries ?? choice?.items ?? const <Entry>[];
    final selected =
        route.prefix.isEmpty ? widget.directoryExamples?.selected : null;
    Uri originOf(Entry item) => preview?.originOf(item) ?? source.url;
    final canPreviewMore = choice != null &&
        !choice.level.rendered &&
        source.surface != Surface.rendered &&
        choice.result.next != null;
    final examples = selected == null ||
            selected.isEmpty ||
            choice == null ||
            !choice.branches
        ? null
        : (_exampleFilter[choice] ??= _MarkedItems(selected));
    examples?.append(list);
    final shown = _searchResults.filter(
        examples?.only == true ? examples!.items : list,
        filter,
        route.page.labels.item);
    final media = choice != null && !choice.branches;
    return CustomScrollView(
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                            choice == null
                                ? '选择内容'
                                : preview != null && preview.pagesRead > 1
                                    ? '${preview.pagesRead} 页 · ${list.length} 项${choice.stage.label}'
                                    : _details
                                        ? '本页 ${list.length} 项${choice.stage.label}'
                                        : switch (choice.stage) {
                                            Stage.pictures =>
                                              '图集预览 · ${list.length} 张',
                                            Stage.films =>
                                              '视频预览 · ${list.length} 个',
                                            Stage.chapters => '选择章节',
                                            Stage.works => '选择作品',
                                            Stage.panels => '选择一页',
                                          },
                            style: const TextStyle(
                                fontSize: 23, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 4),
                        Text(
                            !_details && route.finished
                                ? '订阅 · ${_subscriptionName(route.prefix.firstOrNull?.page.source ?? source)}'
                                : source.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: muted)),
                        if (!_details &&
                            route.finished &&
                            route.prefix.any((step) =>
                                step.group.result.hits.isNotEmpty &&
                                step.group.result.hits
                                    .every(PointSelection.secondary)))
                          const Text('范围为侧栏与推荐，不包含主列表',
                              style: TextStyle(color: mint)),
                        if (choice?.level.match.reject.contains('hint:gif') ==
                            true)
                          const Text('此订阅将跳过 GIF 图片',
                              style: TextStyle(color: mint)),
                        if (_details &&
                            route.canChangeParent &&
                            state.interrupted == null)
                          Align(
                              alignment: Alignment.centerLeft,
                              child: _directoryRoles(
                                  route.prefix.last.group, flow.changeParent,
                                  parent: true,
                                  panels: choice?.stage == Stage.pictures)),
                        if (route.prefix.lastOrNull?.stage == Stage.panels)
                          Text(
                              '上一层共 ${route.prefix.last.group.items.length} 个链接 · 这里预览其中一页',
                              style: const TextStyle(color: mint)),
                        if (state.message != null || choice == null)
                          Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Text(state.message ?? route.page.guidance,
                                  style: const TextStyle(
                                      color: Color(0xffffcf91)))),
                        if (choice != null &&
                            choice.stage == Stage.pictures &&
                            choice.result.hits.isNotEmpty &&
                            choice.items.length == 1 &&
                            list.length == 1 &&
                            source.surface != Surface.direct &&
                            choice.result.next == null &&
                            route.prefix.lastOrNull?.stage != Stage.panels)
                          _pictureHelp(route, choice),
                        if (state.interrupted case final step?) _blocked(step),
                        if (_details &&
                            choice != null &&
                            choice.result.notes.isNotEmpty)
                          Text(
                              choice.result.notes
                                  .map((e) => e.label)
                                  .join(' · '),
                              style: const TextStyle(color: muted)),
                        if (_guidedPreview &&
                            choice != null &&
                            choice.result.next != null)
                          const Text('当前为第一页，阅读时自动加载后续内容',
                              style: TextStyle(color: mint)),
                        if (choice?.branches == true)
                          const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text('点一项查看，或在下方继续查找。')),
                        const SizedBox(height: 8),
                        if (!_details && choice != null)
                          Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                  onPressed: () => _startPicking(route),
                                  icon: const Icon(Icons.touch_app_outlined,
                                      size: 18),
                                  label:
                                      Text(_guidedPreview ? '重新点选' : '我来选内容'))),
                        if (!_details && choice == null)
                          TextButton(
                              onPressed: () => _startPicking(route),
                              child: const Text('我来选内容')),
                        if (_details) ...[
                          if (state.alternatives.isNotEmpty)
                            Align(
                                alignment: Alignment.centerLeft,
                                child: OutlinedButton.icon(
                                    onPressed: () => _compare(state),
                                    icon: const Icon(Icons.compare_arrows),
                                    label: Text(
                                        '比较并选择 · ${state.alternatives.length + 1} 种结果'))),
                          _tools(route),
                          if (canPreviewMore) _more(route),
                          if (browserAvailable)
                            Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                    icon: const Icon(Icons.public),
                                    label: const Text('在原网页上点选'),
                                    onPressed: _browser)),
                          if (choice == null && widget.onOriginal != null)
                            TextButton(
                                onPressed: () async {
                                  if (await accept(widget.onOriginal!) &&
                                      mounted) Navigator.pop(context);
                                },
                                child: const Text('只订阅原网页')),
                        ],
                        if (examples != null && examples.items.isNotEmpty)
                          FilterChip(
                              selected: examples.only,
                              label:
                                  Text('只看已勾选的 ${examples.items.length} 个样例'),
                              onSelected: (value) =>
                                  setState(() => examples.only = value)),
                        if (shown.isEmpty && filter.isNotEmpty)
                          const Text('没有符合条件的项目'),
                      ]))),
          if (media)
            SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverGrid(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 190,
                            crossAxisSpacing: 6,
                            mainAxisSpacing: 6,
                            childAspectRatio: .76),
                    delegate: SliverChildBuilderDelegate((_, i) {
                      final item = shown[i];
                      return InkWell(
                          onTap: () => _open(route, item),
                          child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Stack(fit: StackFit.expand, children: [
                                if (item.kind != Kind.video ||
                                    item.cover != item.url)
                                  CoverArt(item, originOf(item))
                                else
                                  const ColoredBox(color: panel),
                                if (item.kind == Kind.video)
                                  const Center(
                                      child: Icon(Icons.play_circle, size: 38)),
                                Positioned(
                                    left: 6,
                                    bottom: 6,
                                    child: ColoredBox(
                                        color: Colors.black54,
                                        child: Padding(
                                            padding: const EdgeInsets.all(4),
                                            child: Text('${i + 1}')))),
                              ])));
                    }, childCount: shown.length)))
          else
            SliverList.builder(
                itemCount: shown.length,
                itemBuilder: (_, i) {
                  final item = shown[i];
                  return ListTile(
                      title: Text(item.label,
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      selected: selected?.contains(item.identity) == true,
                      subtitle: !_details
                          ? null
                          : Text(
                              [
                                if (selected?.contains(item.identity) == true)
                                  '已勾选样例',
                                if (item is FollowingSample)
                                  '第 ${item.pageNumber} 页',
                                locationLabel(item.url)
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                      leading: SampleThumb(item, originOf(item), size: 50),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _open(route, item));
                }),
          if (canPreviewMore && shown.length > 6)
            SliverToBoxAdapter(child: Center(child: _more(route))),
          const SliverToBoxAdapter(child: SizedBox(height: 20))
        ]);
  }

  Widget _stage(EditState state) {
    if (state is BrowserSelection) {
      return Center(
          child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(children: [
                const Icon(Icons.public, size: 40, color: mint),
                const SizedBox(height: 14),
                Text(
                    browserAvailable
                        ? '本页需要原网页加载，等内容出现后再点读取。'
                        : '当前平台暂不支持这类动态网页。',
                    textAlign: TextAlign.center),
                if (browserAvailable)
                  FilledButton(
                      onPressed: _browser, child: const Text('去原网页点选')),
                if (widget.onOriginal != null && state.route == null)
                  TextButton(
                      onPressed: () async {
                        if (await accept(widget.onOriginal!) && mounted) {
                          Navigator.pop(context);
                        }
                      },
                      child: const Text('原站直读')),
                TextButton(
                    onPressed: _back,
                    child: Text(state.route == null ? '返回修改网址' : '返回已选内容')),
              ])));
    }
    if (state is DirectoryConflict) {
      final page = widget.directoryExamples?.page;
      return Center(
          child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(children: [
          const Icon(Icons.layers_outlined, size: 40, color: muted),
          const SizedBox(height: 14),
          Text(state.explanation, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton(onPressed: _back, child: const Text('返回目录调整勾选')),
          if (page != null && page.reusable)
            TextButton(
                onPressed: () => flow.begin(initial: page),
                child: const Text('从栏目首页重新选范围')),
        ]),
      ));
    }
    if (state is Interrupted) {
      return PageLoadError(
          error: state.issue,
          retry: flow.retry,
          browse: _browser,
          browseLabel: '在原网页上选取',
          editUrl: _back,
          editLabel: state.route == null ? '返回修改网址' : '返回已选内容');
    }
    if (state is Preparing) {
      return Center(
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const LinearProgressIndicator(),
                const SizedBox(height: 18),
                Text(state.message,
                    maxLines: 3, overflow: TextOverflow.ellipsis),
                if (state.progress case final step?) ...[
                  const SizedBox(height: 12),
                  Text('正在查看第 ${step.visited} 个样例',
                      style: const TextStyle(color: muted)),
                  if (step.preview?.choice case final group?) ...[
                    const SizedBox(height: 16),
                    FilledButton.tonal(
                        onPressed: flow.previewNow,
                        child: Text(
                            '先看找到的 ${group.items.length} 项${group.stage.label}')),
                  ]
                ],
                TextButton(
                    onPressed: flow.stop,
                    child: Text(state.route == null ? '停止读取' : '停止，自己选'))
              ])));
    }
    return _body(state as Choosing, state.route!);
  }

  @override
  Widget content(BuildContext context) => ValueListenableBuilder<EditState>(
      valueListenable: flow,
      builder: (_, state, __) {
        final route = state.route;
        final choosing = state is Choosing;
        if (_pointing && choosing && route != null) {
          return _PointPicker(
            key: ObjectKey(route.page),
            route: route,
            goal: flow.goal,
            back: _back,
            advanced: () {
              setState(() {
                _pointing = false;
                _details = true;
              });
              _resetView();
            },
            select: (proposal, item) {
              if (!mounted || !identical(route, flow.route)) return;
              if (!proposal.branches) {
                setState(() {
                  _guidedPreview = true;
                  _pointing = false;
                });
              }
              flow.choose(proposal);
              _resetView();
              if (proposal.branches) unawaited(flow.enter(item));
            },
          );
        }
        final canLeave = !searching &&
            !_guidedPreview &&
            (route == null ||
                choosing &&
                    (route.prefix.isEmpty || !_details && route.finished));
        return PopScope(
            canPop: canLeave,
            onPopInvoked: (popped) {
              if (!popped) _back();
            },
            child: Scaffold(
                appBar: AppBar(
                    leading: BackButton(onPressed: _back),
                    title: searching
                        ? TextField(
                            controller: _find,
                            focusNode: _focus,
                            decoration:
                                const InputDecoration(hintText: '标题或路径'),
                            onChanged: (s) {
                              if (_scroll.hasClients) _scroll.jumpTo(0);
                              setState(() => filter = s.trim().toLowerCase());
                            })
                        : Text(route?.page.source.url.host ?? widget.url.host),
                    actions: [
                      if (!_details && choosing && !searching)
                        IconButton(
                            tooltip: '高级调整',
                            onPressed: _toggleDetails,
                            icon: const Icon(Icons.tune)),
                      if (_details &&
                          !searching &&
                          !flow.busy &&
                          flow.history.isNotEmpty)
                        IconButton(
                            tooltip: '回到刚才的选择',
                            onPressed: _history,
                            icon: const Icon(Icons.history)),
                      if (choosing && route?.choice != null)
                        IconButton(
                            tooltip: '查找当前页',
                            icon: Icon(searching ? Icons.close : Icons.search),
                            onPressed: () {
                              if (searching) {
                                _resetView();
                              } else {
                                setState(() => searching = true);
                                _focus.requestFocus();
                              }
                            }),
                      if (choosing && !searching && _details)
                        TextButton(
                            onPressed: _toggleDetails, child: const Text('收起'))
                      else if (!searching && !choosing)
                        TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('取消'))
                    ]),
                body: SafeArea(
                    child: Center(
                        child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 820),
                            child: Column(children: [
                              if (_details && route != null)
                                SizedBox(
                                    height: 48,
                                    child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: _trail(route))),
                              Expanded(child: _stage(state)),
                              if (choosing &&
                                  route != null &&
                                  route.choice != null)
                                Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        16, 6, 16, 12),
                                    child: Row(children: [
                                      if (_details && route.prefix.isNotEmpty)
                                        TextButton(
                                            onPressed: _back,
                                            child: const Text('上一层')),
                                      Expanded(
                                          child: FilledButton.icon(
                                              style: FilledButton.styleFrom(
                                                  minimumSize:
                                                      const Size(0, 50)),
                                              onPressed: route.finished
                                                  ? () => _save(route)
                                                  : _continue,
                                              icon: Icon(route.finished
                                                  ? Icons.check
                                                  : Icons.arrow_forward),
                                              label: Text(route.finished
                                                  ? widget.stageLabel ??
                                                      (widget.repairDepth !=
                                                              null
                                                          ? '保存调整'
                                                          : '订阅')
                                                  : '继续找正文')))
                                    ]))
                            ]))))));
      });
}
