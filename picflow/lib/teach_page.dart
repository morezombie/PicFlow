import 'dart:async';
import 'package:flutter/material.dart';
import 'browser.dart';
import 'parser.dart';
import 'engine/example_rows.dart';
import 'photo.dart';
import 'pages.dart';
import 'common_ui.dart';

part 'save_boundary.dart';
part 'continuation_editor.dart';
part 'revision_choice.dart';

String kindName(Kind kind) => switch (kind) {
      Kind.album => '作品链接',
      Kind.image => '图片',
      Kind.video => '视频'
    };
String areaName(Area area) => switch (area) {
      Area.main => '主区域',
      Area.article => '正文',
      Area.menu => '导航',
      Area.sidebar => '侧栏',
      Area.related => '推荐',
      Area.footer => '页尾',
      Area.unknown => '页面'
    };

class SampleThumb extends StatelessWidget {
  final Entry item;
  final Uri ref;
  final double size;
  const SampleThumb(this.item, this.ref, {super.key, this.size = 60});
  @override
  Widget build(BuildContext context) => SizedBox.square(
      dimension: size,
      child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: ColoredBox(
              color: panel,
              child: item.needsCover ||
                      item.kind == Kind.video && item.url == item.cover
                  ? Icon(
                      item.kind == Kind.video
                          ? Icons.play_circle_outline
                          : Icons.article_outlined,
                      color: muted)
                  : CoverArt(item, ref))));
}

/// Tied to one Source object using an Expando in the editor. A new network
/// response never inherits the integer occurrence IDs of a previous DOM.
class MarkDraft {
  final positive = <Kind, Set<int>>{};
  final negative = <Kind, Set<int>>{};
  final tight = <Kind>{};
  Kind? active;
  void keep(Kind type, Lesson lesson, bool narrow) {
    active = type;
    positive[type] = lesson.wanted;
    negative[type] = lesson.excluded;
    if (narrow) {
      tight.add(type);
    } else {
      tight.remove(type);
    }
  }
}

class TeachPage extends StatefulWidget {
  final StudyPage page;
  final Lesson? initial;
  final Kind? preferred;
  final bool fixedKind;
  final MarkDraft draft;
  const TeachPage(this.page,
      {super.key,
      required this.draft,
      this.initial,
      this.preferred,
      this.fixedKind = false});
  @override
  State<TeachPage> createState() => _TeachPageState();
}

class _TeachPageState extends State<TeachPage> with TransientMemory<TeachPage> {
  Source get page => widget.page.source;
  late final kinds = Kind.values
      .where((k) => !widget.fixedKind || k == widget.preferred)
      .where((k) => page.nodes.any((n) => n.entry.kind == k))
      .toList();
  late final _byKind = ExampleRows(page, kinds);
  Iterable<int> _marks(Kind kind, bool include) {
    final first = widget.initial;
    if (first != null) {
      final ids = include ? first.wanted : first.excluded;
      return ids.where((id) => page.nodes[id].entry.kind == kind);
    }
    final prior = include ? widget.draft.positive : widget.draft.negative;
    return prior[kind] ?? const <int>{};
  }

  late final lessons = <Kind, Lesson>{
    for (final k in kinds)
      k: Lesson(page, wanted: _marks(k, true), excluded: _marks(k, false))
  };
  late Kind active = widget.draft.active ??
      kinds.where((k) => lessons[k]!.wanted.isNotEmpty).firstOrNull ??
      (kinds.contains(widget.preferred) ? widget.preferred! : kinds.first);
  Lesson get lesson => lessons[active]!;
  late bool narrow = widget.draft.tight.contains(active);
  String filter = '';
  bool onlyMatches = false;
  bool _onlyMarks = false;
  late final _coach = Coach(page);
  int _revision = 0;
  bool _busy = false;
  List<Clarification> _questions = const [];
  final _skipped = <(Kind, Uri)>{};
  (Kind, Uri) _keyOf(Clarification item) =>
      (active, page.targets.target(page.nodes[item.id]));
  final _history = <Kind, List<Lesson>>{};
  final _results = ListSearch<ExampleRow>();
  Proposal? proposal;
  Set<int> matches = {};
  String? hint;
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (kinds.isNotEmpty) _infer();
  }

  @override
  void releaseUnused() {
    _coach.releaseIdle();
    _results.clear();
  }

  @override
  void dispose() {
    _revision++;
    _coach.close();
    _search.dispose();
    super.dispose();
  }

  void _infer() {
    widget.draft.keep(active, lesson, narrow);
    final token = ++_revision;
    proposal = null;
    hint = null;
    _questions = const [];
    _busy = lesson.wanted.isNotEmpty;
    if (!_busy) {
      _coach.cancel();
      matches = {};
      onlyMatches = false;
      return;
    }
    unawaited(_learn(token, lesson, narrow));
  }

  Future<void> _learn(int token, Lesson selected, bool tight) async {
    try {
      final answer = await _coach.ask(selected, narrow: tight);
      if (!mounted || token != _revision) return;
      setState(() {
        proposal = answer.proposal;
        matches = proposal!.result.hits.map((e) => e.id).toSet();
        _questions = answer.questions
            .where((q) => !_skipped.contains(_keyOf(q)))
            .toList();
        _busy = false;
      });
    } on Abandoned {
      return;
    } catch (e) {
      if (!mounted || token != _revision) return;
      setState(() {
        hint = e is FormatException ? e.message : '无法区分已标记的内容，请更换例子。';
        matches = {};
        onlyMatches = false;
        _busy = false;
      });
    }
  }

  Future<void> _separateTitles() async {
    if (_busy || active != Kind.album || widget.fixedKind) return;
    final token = ++_revision;
    final marks = lesson;
    setState(() => _busy = true);
    try {
      final positives = Lesson(page, wanted: marks.wanted);
      final answer = await _coach.ask(positives, narrow: narrow);
      if (!mounted || token != _revision) return;
      final group = answer.proposal;
      final examples = TitleExamples.from(marks, group);
      final policy = await chooseTitles(
          context, const TitleRule.none(), group.result.entries,
          editing: true, examples: examples);
      if (!mounted || token != _revision || policy == null) return;
      final revised = Proposal(group.level.revise(titles: policy), group.result,
          group.score, '按标记与标题选取');
      Navigator.pop(context, revised);
    } on Abandoned {
      return;
    } on FormatException catch (e) {
      if (mounted && token == _revision) hint = e.message;
    } catch (_) {
      if (mounted && token == _revision) hint = '暂时无法组合这组标记，请调整选择。';
    } finally {
      if (mounted && token == _revision) setState(() => _busy = false);
    }
  }

  void _remember() {
    final undo = _history[active] ??= [];
    if (undo.length >= 30) undo.removeAt(0);
    undo.add(lesson);
  }

  Widget _clarify(Clarification question) {
    final node = page.nodes[question.id];
    final area = node.heading ?? areaName(node.area);
    return Card(
        margin: const EdgeInsets.only(top: 10, bottom: 6),
        color: panel,
        child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                SampleThumb(node.entry, page.url, size: 56),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(
                          question.included
                              ? '「$area」这一项已匹配，要保留吗？'
                              : '「$area」这一项未匹配，也想看吗？',
                          style: const TextStyle(color: mint)),
                      if (question.similar > 1)
                        Text('本页还有 ${question.similar - 1} 项有类似差异',
                            style: const TextStyle(color: muted, fontSize: 12)),
                      Text(node.entry.label,
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                    ])),
              ]),
              Wrap(spacing: 6, children: [
                TextButton(
                    onPressed: () => _mark(node.id, true),
                    child: Text(question.included ? '保留这类' : '也要')),
                TextButton(
                    onPressed: () => _mark(node.id, false),
                    child: const Text('排除这类')),
                TextButton(
                    onPressed: () => setState(() {
                          _skipped.add(_keyOf(question));
                          _questions.removeAt(0);
                        }),
                    child: Text(_questions.length > 1 ? '换个例子' : '先跳过')),
              ])
            ])));
  }

  void _mark(int id, bool include) {
    setState(() {
      _remember();
      final reset = (include ? lesson.wanted : lesson.excluded).contains(id);
      lessons[active] = lesson.change(id, include: reset ? null : include);
      _infer();
    });
  }

  Future<void> _choosePosition(ExampleRow group, Occurrence visible) async {
    final result = await showModalBottomSheet<Occurrence>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (ctx) => FractionallySizedBox(
            heightFactor: .68,
            child: ListView.builder(
                itemCount: group.count + 1,
                itemBuilder: (_, index) {
                  if (index == 0) {
                    return const ListTile(
                        title: Text('从哪个位置举例？'),
                        subtitle: Text('这些位置指向同一项。选择一个位置来学习附近的排版。'));
                  }
                  final node = group.at(index - 1);
                  final entry = node.entry;
                  return ListTile(
                      leading: SampleThumb(entry, page.url, size: 42),
                      selected: node.id == visible.id,
                      title: Text(entry.label,
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text([
                        '第 $index 处',
                        areaName(node.area),
                        if (node.heading case final title?) title,
                        if (node.has('hint:heading')) '标题链接',
                        if (node.has('hint:card-owner')) '卡片入口',
                        if (node.has('hint:original')) '链接原图',
                        if (node.has('hint:structured')) '网页声明',
                        if (lesson.wanted.contains(node.id)) '已选',
                        if (lesson.excluded.contains(node.id)) '排除',
                      ].join(' · ')),
                      onTap: () => Navigator.pop(ctx, node));
                })));
    if (!mounted || result == null) return;
    final include = !lesson.excluded.contains(visible.id);
    if ((include ? lesson.wanted : lesson.excluded).contains(result.id)) return;
    _mark(result.id, include);
  }

  Widget _row(ExampleRow group) {
    final node = group.display(lesson, matches, filter, widget.page.labels);
    final selected = lesson.wanted.contains(node.id);
    final rejected = lesson.excluded.contains(node.id);
    final item = node.entry;
    final included = !_busy && group.matched(matches);
    final label = selected
        ? '想要'
        : rejected
            ? '排除'
            : included
                ? '已匹配'
                : areaName(node.area);
    return ListTile(
        key: ValueKey(node.id),
        tileColor: selected
            ? mint.withOpacity(.11)
            : included
                ? mint.withOpacity(.045)
                : null,
        contentPadding: const EdgeInsets.symmetric(vertical: 3, horizontal: 12),
        leading: SampleThumb(item, page.url, size: 52),
        title: Text(item.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
            [
              label,
              if (group.count > 1) '${group.count} 个位置',
              if (node.heading case final title?) '「$title」',
              locationLabel(item.url)
            ].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: rejected
                    ? rose
                    : included || selected
                        ? mint
                        : muted,
                fontSize: 12)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
              tooltip: selected ? '取消想要' : '我想要',
              onPressed: () => _mark(node.id, true),
              icon: Icon(
                  selected ? Icons.check_circle : Icons.add_circle_outline,
                  color: selected ? mint : muted)),
          IconButton(
              tooltip: rejected ? '取消排除' : '排除这类',
              onPressed: () => _mark(node.id, false),
              icon: Icon(
                  rejected ? Icons.remove_circle : Icons.remove_circle_outline,
                  color: rejected ? rose : muted))
        ]),
        onLongPress:
            group.count > 1 ? () => _choosePosition(group, node) : null,
        onTap: () => _mark(node.id, true));
  }

  @override
  Widget build(BuildContext context) {
    if (kinds.isEmpty) {
      return Scaffold(
          appBar: AppBar(title: const Text('选取内容')),
          body: Center(
              child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(widget.page.guidance))));
    }
    final all = _byKind[active];
    final search =
        _results.filter(all, filter, (row) => row.text(widget.page.labels));
    final visible = !onlyMatches && !_onlyMarks
        ? search
        : search.where((row) {
            if (_onlyMarks && !row.marked(lesson)) return false;
            return !onlyMatches || row.matched(matches);
          }).toList(growable: false);
    return Scaffold(
        appBar: AppBar(title: const Text('教应用选内容'), actions: [
          IconButton(
              tooltip: '撤销标记',
              icon: const Icon(Icons.undo),
              onPressed: _history[active]?.isNotEmpty == true
                  ? () => setState(() {
                        lessons[active] = _history[active]!.removeLast();
                        _infer();
                      })
                  : null),
          TextButton(
              onPressed: () => setState(() {
                    _remember();
                    lessons[active] = Lesson(page);
                    _onlyMarks = false;
                    _skipped.clear();
                    narrow = false;
                    _infer();
                  }),
              child: const Text('清除标记'))
        ]),
        body: SafeArea(
            child: Column(children: [
          Expanded(
              child: CustomScrollView(
                  key: ValueKey((active, onlyMatches)),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                SliverToBoxAdapter(
                    child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                  '点想看的内容，高亮的是同类。点 − 排除。长按有多个位置的项目可换示例位置。',
                                  style: TextStyle(color: muted)),
                              const SizedBox(height: 8),
                              Wrap(spacing: 6, children: [
                                for (final kind in kinds)
                                  ChoiceChip(
                                      showCheckmark: false,
                                      label: Text(
                                          '${kindName(kind)} ${_byKind[kind].length}'),
                                      selected: active == kind,
                                      onSelected: (_) => setState(() {
                                            active = kind;
                                            _onlyMarks = false;
                                            filter = '';
                                            _search.clear();
                                            onlyMatches = false;
                                            narrow = widget.draft.tight
                                                .contains(kind);
                                            _infer();
                                          }))
                              ]),
                              const SizedBox(height: 8),
                              TextField(
                                  controller: _search,
                                  decoration: const InputDecoration(
                                      isDense: true,
                                      prefixIcon: Icon(Icons.search),
                                      hintText: '按栏目、标题或路径筛选'),
                                  onChanged: (s) => setState(
                                      () => filter = s.trim().toLowerCase())),
                              if (lesson.wanted.isNotEmpty ||
                                  lesson.excluded.isNotEmpty ||
                                  _onlyMarks)
                                FilterChip(
                                    selected: _onlyMarks,
                                    label: Text(
                                        '只看标记 · 想要 ${lesson.wanted.length} · 排除 ${lesson.excluded.length}'),
                                    onSelected: (v) => setState(() {
                                          _onlyMarks = v;
                                          onlyMatches = false;
                                        })),
                              if (_questions.isNotEmpty &&
                                  !_onlyMarks &&
                                  filter.isEmpty)
                                _clarify(_questions.first),
                              if (visible.isEmpty)
                                const Padding(
                                    padding: EdgeInsets.all(20),
                                    child: Text('没有符合条件的项目'))
                            ]))),
                SliverList.builder(
                    itemCount: visible.length,
                    itemBuilder: (_, i) => _row(visible[i]))
              ])),
          Material(
              color: panel,
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_busy) const LinearProgressIndicator(),
                        if (hint != null)
                          Text(hint!, style: const TextStyle(color: rose)),
                        if (hint != null &&
                            !widget.fixedKind &&
                            active == Kind.album &&
                            lesson.excluded.isNotEmpty &&
                            lesson.wanted.isNotEmpty)
                          TextButton.icon(
                              icon: const Icon(Icons.text_fields),
                              onPressed: _busy ? null : _separateTitles,
                              label: const Text('用标题区分这些作品')),
                        if (proposal != null)
                          Wrap(spacing: 8, children: [
                            FilterChip(
                                selected: onlyMatches,
                                label: Text('仅看匹配 ${matches.length}'),
                                onSelected: (v) => setState(() {
                                      onlyMatches = v;
                                      _onlyMarks = false;
                                    })),
                            FilterChip(
                                selected: narrow,
                                label: const Text('缩小范围'),
                                onSelected: (v) => setState(() {
                                      narrow = v;
                                      _infer();
                                    })),
                          ]),
                        FilledButton(
                            onPressed: proposal == null
                                ? null
                                : () => Navigator.pop(context, proposal),
                            child: Text(_busy
                                ? '正在整理标记…'
                                : hint != null
                                    ? '请调整标记'
                                    : proposal == null
                                        ? '先标记一项想要的内容'
                                        : '用这一组 · ${matches.length} 项'))
                      ])))
        ])));
  }
}
