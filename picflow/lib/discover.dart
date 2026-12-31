part of 'home.dart';

typedef ReviewSections = Future<bool> Function(
    Map<String, String> selected, Map<String, Source> initial);

class Discover extends StatefulWidget {
  final Uri url;
  final Set<String> existing;
  final ReadSource read;
  final ReviewSections review;
  final ReviewSections? subscribe;
  final Future<bool> Function(Source, List<DirectoryRange>)? bundle;
  final Future<bool> Function(DirectorySeed)? group;
  final bool fromWeb;
  final Future<bool> Function(Map<String, String>)? original;
  final DirectoryPage? prepared;
  final ReadingGoal goal;
  const Discover(this.url,
      {super.key,
      this.existing = const {},
      this.goal = ReadingGoal.automatic,
      this.read = readPage,
      required this.review,
      this.subscribe,
      this.bundle,
      this.group,
      this.prepared,
      this.original,
      this.fromWeb = false});
  @override
  State<Discover> createState() => _DiscoverState();
}

class _DiscoverState extends State<Discover> with TransientMemory<Discover> {
  late final trail = DirectoryTrail(widget.existing, goal: widget.goal);
  final _scroll = ScrollController();
  final _search = TextEditingController();
  Cancellation? _reading;
  Object? _error;
  Uri? _target;
  bool _reviewing = false;
  bool _covers = true;
  bool _advanced = false;
  bool _live = false;
  bool _webSeen = false;
  bool get _busy => _reading != null || _reviewing;
  DirectoryFrame? get page => trail.current;

  @override
  void initState() {
    super.initState();
    final prepared = widget.prepared;
    if (prepared == null) {
      _visit(widget.url);
    } else {
      trail.accept(prepared);
    }
  }

  @override
  void releaseUnused() {
    trail.trim();
  }

  @override
  void dispose() {
    _reading?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _position() {
    final current = page;
    if (current == null) return;
    _search.text = current.search;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || page != current) return;
      _scroll.jumpTo(current.offset
          .clamp(0.0, _scroll.position.maxScrollExtent)
          .toDouble());
    });
  }

  Future<void> _visit(Uri target,
      {bool browser = false, bool append = false}) async {
    if (_busy) return;
    if (page != null && _scroll.hasClients) page!.offset = _scroll.offset;
    final signal = Cancellation();
    setState(() {
      _reading = signal;
      _error = null;
      _target = target;
    });
    try {
      final DirectoryPage result;
      if (browser ||
          widget.fromWeb ||
          _live ||
          page?.rendered == true ||
          clientRoute(target) && browserAvailable) {
        final source = await openBrowser(target, sections: true);
        if (!mounted || signal.cancelled) return;
        if (source == null) {
          if (page == null) Navigator.pop(context, false);
          return;
        }
        if (source.url.origin != widget.url.origin) {
          throw const FormatException('请打开本站栏目');
        }
        result = await DirectoryPage.index(source, signal);
      } else if (widget.read == readPage) {
        result = await DirectoryPage.read(target, cancel: signal);
      } else {
        result = await DirectoryPage.index(await widget.read(target), signal);
      }
      if (!mounted || signal.cancelled) return;
      _webSeen |= result.frame.rendered;
      if (append) {
        final count = trail.append(result, target);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(count > 0 ? '本层新增 $count 个链接' : '这一页没有新链接')));
      } else {
        trail.accept(result);
        _position();
      }
    } on Abandoned {
      return;
    } catch (e) {
      if (!mounted || signal.cancelled) return;
      if (append) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(subscriptionIssue(e, '目录下一页')),
            action: SnackBarAction(
                label: '重试',
                onPressed: () {
                  if (mounted && page?.next == target) {
                    _visit(target, append: true);
                  }
                })));
      } else {
        _error = e;
      }
    } finally {
      if (mounted && _reading == signal) setState(() => _reading = null);
    }
  }

  void _back() {
    if (_reviewing) return;
    if (_reading != null && page != null) {
      _reading!.cancel();
      setState(() => _reading = null);
    } else if (_error != null && page != null) {
      setState(() => _error = null);
      _position();
    } else if (trail.back()) {
      setState(() {
        _error = null;
      });
      _position();
    } else {
      Navigator.pop(context, false);
    }
  }

  void _filter(DirectoryFilter filter) {
    FocusScope.of(context).unfocus();
    setState(() {
      page!.filter = filter;
      page!.offset = 0;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _review({DirectoryItem? single}) async {
    if (_busy) return;
    final choices =
        single == null ? trail.selected : {'${single.url}': single.title};
    if (choices.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() => _reviewing = true);
    try {
      final submit = single == null && !_advanced && widget.subscribe != null
          ? widget.subscribe!
          : widget.review;
      final saved = _live && widget.original != null
          ? await widget.original!(choices)
          : await submit(choices, trail.snapshots(choices.keys));
      if (saved && mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(e is FormatException ? e.message : '未能保存，勾选内容已保留。')));
      }
    } finally {
      if (mounted) setState(() => _reviewing = false);
    }
  }

  Future<void> _group([DirectoryRange? named]) async {
    if (_busy || widget.group == null) return;
    final lesson = named == null ? trail.examples() : trail.range(named);
    if (lesson == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('页面内容已变化，请重新进入本层选择。')));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _reviewing = true);
    try {
      final saved = await widget.group!(lesson);
      if (mounted && saved) Navigator.pop(context, true);
    } finally {
      if (mounted) setState(() => _reviewing = false);
    }
  }

  Future<void> _bundle() async {
    final current = page;
    final open = widget.bundle;
    if (_busy || current == null || !trail.hasRanges || open == null) return;
    final seed = trail.range(current.ranges.first);
    if (seed == null) return;
    FocusScope.of(context).unfocus();
    setState(() => _reviewing = true);
    try {
      final saved = await open(seed.page, current.ranges);
      if (mounted && saved) Navigator.pop(context, true);
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _reviewing = false);
    }
  }

  Future<void> _browseMore() async {
    if (_busy) return;
    final target = page?.url ?? widget.url;
    if (!_live) {
      await _visit(target, browser: true);
      return;
    }
    try {
      final chosen = await browseSite(target, picking: true);
      if (!mounted || chosen == null) return;
      final item = DirectoryItem(Uri.parse(chosen.key), chosen.value);
      if (trail.existing.contains(item.address)) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('这个栏目已订阅')));
        return;
      }
      setState(() => trail.toggle(item, true));
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Widget _row(DirectoryItem item) {
    final known = trail.existing.contains(item.address);
    final selected = trail.chosen.containsKey(item.address);
    final here = item.address == pageIdentity(page!.url);
    final label = here
        ? '当前页'
        : item.chapter
            ? '章节'
            : item.suggested
                ? '栏目'
                : item.work
                    ? '作品'
                    : areaName(item.area);
    final path = locationLabel(item.url);
    void toggle() => setState(() => trail.toggle(item, !selected));
    return ListTile(
        key: ValueKey(item.address),
        title: Row(children: [
          if (_covers && item.preview != null && item.ref != null)
            Padding(
                padding: const EdgeInsets.only(right: 10),
                child: SampleThumb(item.preview!, item.ref!, size: 48)),
          Expanded(
              child: Text(item.title,
                  maxLines: 2, overflow: TextOverflow.ellipsis)),
        ]),
        subtitle: !_advanced && !known && !here && !item.chapter && !item.work
            ? null
            : Text(
                _advanced
                    ? '${known ? "已订阅" : label} · $path'
                    : known
                        ? '已订阅'
                        : label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
        leading: known
            ? const Icon(Icons.check_circle_outline, color: muted)
            : Checkbox(
                value: selected, onChanged: _busy ? null : (_) => toggle()),
        trailing: here
            ? null
            : IconButton(
                tooltip: '进入这一级',
                icon: const Icon(Icons.chevron_right),
                onPressed: _busy ? null : () => _visit(item.url)),
        onTap: known || _busy ? null : toggle,
        onLongPress: known || _busy ? null : () => _review(single: item));
  }

  Widget _turn(DirectoryFrame frame) {
    final next = frame.next;
    if (next != null) {
      return TextButton.icon(
          onPressed: _busy ? null : () => _visit(next, append: true),
          icon: const Icon(Icons.expand_more),
          label: const Text('继续加载本层链接'));
    }
    if (frame.exhausted) {
      return const Text('目录链接重复，已停止翻页', style: TextStyle(color: muted));
    }
    if (frame.moreInBrowser && browserAvailable) {
      return TextButton.icon(
          onPressed: _busy ? null : _browseMore,
          icon: const Icon(Icons.public),
          label: const Text('去原网页找更多栏目'));
    }
    return const SizedBox.shrink();
  }

  Widget _choices(DirectoryFrame frame) {
    final view = trail.view(frame);
    final visible = view.visible;
    final available = view.available;
    final all = view.all;
    final phrase = frame.search.trim().toLowerCase();
    final searching = phrase.isNotEmpty;
    final ranges = !searching
        ? frame.ranges
        : frame.ranges
            .where((item) => item.name.toLowerCase().contains(phrase))
            .toList();
    final single = available.singleOrNull;
    final marks = trail.chosen.length;
    final selectHere = searching ? single : frame.links.first;
    final canSubmit = marks > 0 ||
        selectHere != null && !trail.existing.contains(selectHere.address);
    final filters = [
      DirectoryFilter.sections,
      DirectoryFilter.links,
      if (frame.works.isNotEmpty) DirectoryFilter.works,
      if (frame.chapters.isNotEmpty) DirectoryFilter.chapters,
      if (frame.comics.isNotEmpty) DirectoryFilter.comics,
      if (frame.photos.isNotEmpty) DirectoryFilter.pictures,
      if (frame.videos.isNotEmpty) DirectoryFilter.videos,
      if (marks != 0 || frame.filter == DirectoryFilter.chosen)
        DirectoryFilter.chosen
    ];
    return Column(children: [
      if (_reading case final job?) ReadMeter(job.activity, stop: _back),
      Expanded(
          child: CustomScrollView(
              controller: _scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
            SliverToBoxAdapter(
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (trail.depth == 1)
                            Text(
                                frame.title.isEmpty
                                    ? frame.url.host
                                    : frame.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: muted)),
                          if (trail.depth > 1)
                            SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                reverse: true,
                                child: Row(children: [
                                  for (final (depth, ancestor)
                                      in trail.levels.indexed) ...[
                                    if (depth > 0)
                                      const Icon(Icons.chevron_right,
                                          size: 18, color: muted),
                                    ActionChip(
                                        label: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                                maxWidth: 145),
                                            child: Text(
                                                depth == 0
                                                    ? '起点'
                                                    : ancestor.title,
                                                maxLines: 1,
                                                overflow:
                                                    TextOverflow.ellipsis)),
                                        onPressed: _busy || ancestor == frame
                                            ? null
                                            : () {
                                                setState(
                                                    () => trail.jump(ancestor));
                                                _position();
                                              }),
                                  ]
                                ])),
                          const SizedBox(height: 6),
                          if (_advanced)
                            const Text('长按预览，点右侧箭头查看子栏目。',
                                style: TextStyle(color: muted)),
                          if (widget.group != null &&
                              !_live &&
                              trail.hasRanges &&
                              marks == 0 &&
                              ranges.isNotEmpty)
                            _InlineRanges(ranges,
                                bundle: _busy ||
                                        widget.bundle == null ||
                                        frame.ranges.length < 2 ||
                                        searching
                                    ? null
                                    : _bundle,
                                open: _busy ? null : _group,
                                ref: frame.url),
                          const SizedBox(height: 12),
                          TextField(
                              controller: _search,
                              onChanged: (value) =>
                                  setState(() => frame.search = value),
                              decoration: InputDecoration(
                                  isDense: true,
                                  prefixIcon: const Icon(Icons.search),
                                  hintText: '搜索栏目',
                                  suffixIcon: frame.search.isEmpty
                                      ? null
                                      : IconButton(
                                          icon: const Icon(Icons.close),
                                          onPressed: () => setState(() {
                                                _search.clear();
                                                frame.search = '';
                                              })))),
                          const SizedBox(height: 10),
                          Row(children: [
                            PopupMenuButton<DirectoryFilter>(
                                enabled: !_busy,
                                onSelected: _filter,
                                tooltip: '切换栏目范围',
                                itemBuilder: (_) => [
                                      for (final f in filters)
                                        CheckedPopupMenuItem(
                                            value: f,
                                            checked: f == frame.filter,
                                            child: Text(
                                                '${f.title} · ${f == DirectoryFilter.chosen ? marks : frame.count(f)}'))
                                    ],
                                child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 12),
                                    child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                              '${frame.filter.title} · ${visible.length}',
                                              style:
                                                  const TextStyle(color: mint)),
                                          const Icon(Icons.arrow_drop_down,
                                              color: mint)
                                        ]))),
                            const Spacer(),
                            if (_advanced && frame.withArt > 0)
                              IconButton(
                                  tooltip: _covers ? '隐藏封面' : '显示封面',
                                  onPressed: () =>
                                      setState(() => _covers = !_covers),
                                  icon: Icon(_covers
                                      ? Icons.image
                                      : Icons.image_outlined)),
                            if (available.isNotEmpty)
                              TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => setState(
                                          () => trail.toggleResults(view)),
                                  child: Text(all ? '取消全选' : '全选'))
                          ]),
                          if (visible.isEmpty &&
                              (ranges.isEmpty ||
                                  !trail.hasRanges ||
                                  marks != 0 ||
                                  _live))
                            Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                child: Center(
                                    child: frame.filter == DirectoryFilter.links
                                        ? const Text('本层没有匹配项')
                                        : TextButton.icon(
                                            onPressed: _busy
                                                ? null
                                                : () => _filter(
                                                    DirectoryFilter.links),
                                            icon: const Icon(Icons.search),
                                            label: Text(searching
                                                ? '改在全部链接中搜索'
                                                : '查看本层全部链接')))),
                        ]))),
            SliverList.builder(
                itemCount: visible.length,
                itemBuilder: (_, i) => _row(visible[i])),
            if (frame.filter != DirectoryFilter.chosen)
              SliverToBoxAdapter(
                  child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Center(child: _turn(frame))))
          ])),
      if (_advanced &&
          (_webSeen || frame.rendered) &&
          widget.original != null &&
          !searching)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            Expanded(
                child: Text(_live ? '只保存网页入口' : '在应用内看内容',
                    style: const TextStyle(fontSize: 13, color: muted))),
            ChoiceChip(
                label: const Text('提取'),
                selected: !_live,
                onSelected:
                    _busy ? null : (_) => setState(() => _live = false)),
            const SizedBox(width: 6),
            ChoiceChip(
                label: const Text('原站直读'),
                selected: _live,
                onSelected: _busy ? null : (_) => setState(() => _live = true)),
          ]),
        ),
      if (_advanced &&
          widget.group != null &&
          !_live &&
          trail.teachingHint != null)
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Text(trail.teachingHint!,
                style: const TextStyle(color: muted, fontSize: 13))),
      if (_advanced && widget.group != null && !_live && trail.canLearn)
        TextButton.icon(
            onPressed: _busy ? null : _group,
            icon: const Icon(Icons.layers_outlined),
            label: Text(trail.examplePages > 1
                ? '用 $marks 个样例串起前 ${trail.examplePages} 页'
                : '用勾选的 $marks 项作样例，订阅整组同类内容')),
      Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
          child: Row(children: [
            if (_advanced && browserAvailable)
              IconButton(
                  tooltip: '在原网页找栏目',
                  icon: const Icon(Icons.public),
                  onPressed: _busy ? null : _browseMore),
            Expanded(
                child: FilledButton(
                    onPressed: _busy || !canSubmit
                        ? null
                        : () => _review(single: marks > 0 ? null : selectHere),
                    child: Text(marks == 0
                        ? searching
                            ? single == null
                                ? '请勾选搜索结果'
                                : _live
                                    ? '订阅搜索结果'
                                    : '预览搜索结果'
                            : _live
                                ? '订阅当前页'
                                : '预览当前页'
                        : _live
                            ? '原站直读 $marks 项'
                            : _advanced || widget.subscribe == null
                                ? '预览所选 $marks 项'
                                : '订阅 $marks 个栏目')))
          ]))
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final target = _target ?? widget.url;
    return PopScope(
        canPop: !_reviewing &&
            trail.depth <= 1 &&
            (page == null || _reading == null && _error == null),
        onPopInvoked: (popped) {
          if (!popped) _back();
        },
        child: Scaffold(
            appBar: AppBar(
                leading: BackButton(onPressed: _back),
                title: Text(_live
                    ? '从原站选栏目'
                    : widget.goal == ReadingGoal.automatic
                        ? '选择栏目'
                        : '选择栏目 · ${widget.goal.title}'),
                actions: [
                  TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _advanced = !_advanced;
                                if (!_advanced) _live = false;
                              }),
                      child: Text(_advanced ? '收起' : '更多选项'))
                ]),
            body: SafeArea(
                child: Center(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: _error != null
                            ? PageLoadError(
                                error: _error!,
                                retry: () => _visit(target),
                                browse: () => _visit(target, browser: true),
                                editUrl: _back,
                                editLabel: page == null ? '修改网址' : '返回目录')
                            : page == null
                                ? Center(
                                    child: _reading == null
                                        ? const CircularProgressIndicator()
                                        : ReadMeter(_reading!.activity,
                                            stop: _back))
                                : _choices(page!))))));
  }
}

class _InlineRanges extends StatelessWidget {
  final List<DirectoryRange> groups;
  final Uri ref;
  final ValueChanged<DirectoryRange>? open;
  final VoidCallback? bundle;
  const _InlineRanges(this.groups,
      {required this.ref, required this.open, this.bundle});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 14),
      Row(children: [
        Expanded(
            child: Text('本页分区 · ${groups.length} 组，点一下预览',
                style: Theme.of(context).textTheme.labelLarge)),
        if (bundle != null)
          TextButton.icon(
              onPressed: bundle,
              label: const Text('多选分区'),
              icon: const Icon(Icons.checklist)),
      ]),
      const SizedBox(height: 5),
      SizedBox(
          height: 76,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: groups.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, index) {
              final group = groups[index];
              final item = group.first;
              return Material(
                color: Theme.of(context).colorScheme.surfaceVariant,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  onTap: open == null ? null : () => open!(group),
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                      width: 210,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        child: Row(children: [
                          SampleThumb(item, ref, size: 42),
                          const SizedBox(width: 10),
                          Expanded(
                              child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(group.name,
                                  overflow: TextOverflow.ellipsis, maxLines: 1),
                              Text(
                                  '${group.level.stage.label} · ${group.length} 项',
                                  style: Theme.of(context).textTheme.bodySmall,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis)
                            ],
                          )),
                          const Icon(Icons.chevron_right, size: 18),
                        ]),
                      )),
                ),
              );
            },
          )),
    ]);
  }
}
