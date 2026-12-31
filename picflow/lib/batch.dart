part of 'home.dart';

class BatchPreview extends StatefulWidget {
  final Map<String, String> feeds;
  final Map<String, Source> snapshots;
  final BatchDraft? draft;
  final ReadSource read;
  final bool direct;
  final ReadingGoal goal;
  final Future<bool> Function(BatchResult) save;
  const BatchPreview(this.feeds,
      {super.key,
      this.snapshots = const {},
      this.direct = false,
      this.draft,
      this.goal = ReadingGoal.automatic,
      this.read = readPage,
      required this.save});
  @override
  State<BatchPreview> createState() => _BatchPreviewState();
}

class _BatchPreviewState extends SaveBoundary<BatchPreview>
    with WidgetsBindingObserver {
  late bool _simple = widget.direct;
  bool _pending = false;
  BatchFilter filter = BatchFilter.all;
  bool searching = false;
  String query = '';
  late final planner = BatchPlanner(widget.feeds, widget.snapshots,
      read: widget.read == readPage ? null : widget.read,
      goal: widget.goal,
      draft: widget.draft,
      issue: subscriptionIssue);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (planner.complete || widget.draft?.paused != true) planner.start();
    planner.addListener(_changed);
    _pending = widget.direct && planner.restored == 0 && planner.running;
    _finishSelection();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden) &&
        planner.running) {
      _pending = false;
      planner.stop();
    }
  }

  @override
  void didHaveMemoryPressure() => planner.trim();

  void _changed() {
    if (!mounted) return;
    _finishSelection();
    setState(() {});
  }

  // Only the explicit directory Subscribe button grants a single write.
  // Editing, interruption or a partially understood list ends that request.
  void _finishSelection() {
    if (!_pending || planner.mode != BatchMode.complete) return;
    if (!planner.canSubscribeDirectly) {
      _pending = false;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pending) return;
      setState(() => _pending = false);
      if (planner.mode == BatchMode.complete &&
          ModalRoute.of(context)?.isCurrent == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _save();
      }
    });
  }

  Widget _simpleView() {
    final total = planner.keys.length;
    final selected = planner.selectedCount;
    final waiting = planner.running || _pending;
    final missing = total - planner.ready;
    return PopScope(
        onPopInvoked: (ok) {
          if (ok) planner.park();
        },
        child: Scaffold(
            appBar: AppBar(title: Text(waiting ? '正在订阅' : '确认栏目'), actions: [
              if (!waiting)
                TextButton(
                    onPressed: () => setState(() => _simple = false),
                    child: const Text('更多选项'))
            ]),
            body: SafeArea(
                child: Column(children: [
              if (waiting) ...[
                const Spacer(),
                const CircularProgressIndicator(),
                const SizedBox(height: 20),
                Text(
                    total == 1
                        ? widget.feeds.values.first
                        : '正在读取栏目 · ${planner.finished} / $total',
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis),
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消')),
                const Spacer(),
              ] else ...[
                Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                        planner.stopped
                            ? '已暂停。继续读取，或先订阅已选好的栏目。'
                            : missing == 0
                                ? '选择要保存的栏目'
                                : '有 $missing 个栏目需要你确认。点栏目选内容，也可以先订阅已选好的。',
                        style: const TextStyle(color: muted))),
                Expanded(
                    child: ListView.builder(
                        itemCount: total,
                        itemBuilder: (context, i) {
                          final key = planner.keys[i];
                          return _row(key);
                        })),
                if (planner.stopped && !planner.complete)
                  TextButton(
                      onPressed: planner.start, child: const Text('继续读取')),
                if (planner.retryable > 0 && planner.complete)
                  TextButton(
                      onPressed: planner.retryTransient,
                      child: const Text('重试连接失败的栏目')),
                Padding(
                    padding: const EdgeInsets.all(16),
                    child: FilledButton(
                        style: FilledButton.styleFrom(
                            minimumSize: const Size(double.infinity, 50)),
                        onPressed: selected > 0
                            ? _save
                            : () => Navigator.pop(context, false),
                        child:
                            Text(selected > 0 ? '订阅 $selected 个栏目' : '返回选栏目'))),
              ]
            ]))));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    planner.removeListener(_changed);
    planner.dispose();
    super.dispose();
  }

  Future<void> _review(String key) async {
    if (writing || planner.mode == BatchMode.reviewing) return;
    final wasRunning = planner.running;
    var restart = wasRunning;
    final match = planner.review(key);
    try {
      final result = await Navigator.push<RuleResult>(
          context,
          MaterialPageRoute(
              builder: (_) => RuleEditor(Uri.parse(key),
                  goal: widget.goal,
                  name: planner.item(key)?.name ?? widget.feeds[key]!,
                  recommendation: match,
                  stageLabel: _simple ? '选好内容' : '加入勾选',
                  onOriginal: browserAvailable && planner.canKeepOriginal(key)
                      ? () async => planner.keepOriginal(key)
                      : null,
                  initialPage: planner.initial(key),
                  read: widget.read)));
      if (!mounted || result == null) return;
      if (result.url != Uri.parse(key)) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('栏目地址已改变，请单独订阅。')));
        return;
      }
      planner.manual(key, BatchReading(result.name, result.plan, result.check));
      if (_simple) return;
      final available = planner.eligible(key);
      if (available.isEmpty) return;
      final apply = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                title: const Text('同站其他栏目也这样读？'),
                content: Text(
                    '对 ${available.length} 个未完成或需要选范围的栏目使用这套读法。逐层匹配，结构不同会停下。结果由你勾选，已选好的栏目保留。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('仅当前栏目')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('按示例识别')),
                ],
              ));
      if (mounted && apply == true) {
        planner.useExample(key);
        restart = true;
      }
    } finally {
      if (mounted) planner.resume(wasRunning: restart);
    }
  }

  void _keepOriginal(String key) {
    if (writing || planner.mode == BatchMode.reviewing) return;
    final running = planner.running;
    planner.review(key);
    if (planner.keepOriginal(key)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('已勾选原站直读。点底部订阅后保存。')));
    }
    planner.resume(wasRunning: running);
  }

  Future<void> _save() async {
    if (planner.selectedCount == 0 || writing) return;
    final wasRunning = planner.running;
    final batch = planner.beginSave();
    final saved = await accept(() => widget.save(batch));
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context, true);
    } else {
      planner.resume(wasRunning: wasRunning);
    }
  }

  Widget _row(String key) {
    final result = planner.item(key);
    return ListTile(
        key: ValueKey(key),
        title: Text(result?.name ?? widget.feeds[key]!,
            maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
            _simple
                ? result == null
                    ? planner.summary(key)
                    : result is BatchOriginal
                        ? '原站直读'
                        : '可以订阅'
                : '${planner.location(key)}\n${planner.summary(key)}',
            maxLines: 4,
            style: planner.guided(key) ? const TextStyle(color: mint) : null,
            overflow: TextOverflow.ellipsis),
        leading: Checkbox(
            value: planner.selected(key),
            onChanged:
                result == null ? null : (v) => planner.select(key, v == true)),
        onTap: result == null
            ? () => _review(key)
            : () => planner.select(key, !planner.selected(key)),
        trailing:
            browserAvailable && result == null && planner.canKeepOriginal(key)
                ? PopupMenuButton<bool>(
                    tooltip: '选择如何订阅',
                    onSelected: (original) {
                      if (original) {
                        _keepOriginal(key);
                      } else {
                        _review(key);
                      }
                    },
                    itemBuilder: (_) => const [
                          PopupMenuItem(value: false, child: Text('手选要提取的内容')),
                          PopupMenuItem(value: true, child: Text('勾选为原站直读')),
                        ])
                : TextButton(
                    onPressed: () => _review(key),
                    child: Text(result == null
                        ? '手选'
                        : result is BatchOriginal
                            ? '改为提取'
                            : '调整')));
  }

  @override
  Widget content(BuildContext context) {
    if (_simple) return _simpleView();
    final window = planner.window(filter, query);
    final keys = window.keys;
    final scoped = query.isNotEmpty || filter != BatchFilter.all;
    final included =
        filter != BatchFilter.failed && filter != BatchFilter.manual;
    final some = included && window.some;
    final all = some && window.all;
    return PopScope(
        onPopInvoked: (didPop) {
          if (didPop) planner.park();
        },
        child: Scaffold(
            appBar: AppBar(
                title: searching
                    ? TextField(
                        autofocus: true,
                        decoration: const InputDecoration(hintText: '查找栏目或路径'),
                        onChanged: (text) =>
                            setState(() => query = text.trim()))
                    : const Text('批量订阅'),
                actions: [
                  IconButton(
                      tooltip: searching ? '结束查找' : '查找栏目',
                      icon: Icon(searching ? Icons.close : Icons.search),
                      onPressed: () => setState(() {
                            searching = !searching;
                            query = '';
                          })),
                  if (!planner.complete)
                    TextButton(
                        onPressed:
                            planner.running ? planner.stop : planner.start,
                        child: Text(planner.running ? '暂停识别' : '继续识别')),
                ]),
            body: SafeArea(
                child: Column(children: [
              if (planner.running && planner.keys.isNotEmpty)
                LinearProgressIndicator(
                    value: planner.finished / planner.keys.length),
              Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Expanded(
                              child: Text(
                                  '${planner.stopped ? "已暂停" : "已处理"} ${planner.finished}/${planner.keys.length} · 当前 ${keys.length} 项')),
                          if (included)
                            TextButton(
                                onPressed: !some
                                    ? null
                                    : scoped
                                        ? () => planner.selectGroup(keys, !all)
                                        : planner.toggleAll,
                                child: Text(scoped
                                    ? (all ? '取消本组勾选' : '全选本组可用项')
                                    : (all ? '取消全选' : '全选可用项'))),
                          if (filter == BatchFilter.failed &&
                              planner.complete &&
                              planner.retryable > 0 &&
                              query.isEmpty)
                            TextButton(
                                onPressed: planner.retryTransient,
                                child: Text('重试网络故障 ${planner.retryable}')),
                        ]),
                        if (planner.waitingForExample > 0)
                          Row(children: [
                            Expanded(
                                child: Text(
                                    '按示例识别中 · 还剩 ${planner.waitingForExample} 项')),
                            if (planner.stopped)
                              TextButton(
                                  onPressed: planner.clearExamples,
                                  child: const Text('改回自动识别')),
                          ]),
                        SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(children: [
                              for (final group in BatchFilter.values)
                                if (group != BatchFilter.guided &&
                                        group != BatchFilter.original ||
                                    planner.count(group) > 0 ||
                                    group == filter)
                                  Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: ChoiceChip(
                                        label: Text(
                                            '${group.label} ${planner.count(group)}'),
                                        showCheckmark: false,
                                        selected: group == filter,
                                        onSelected: (_) =>
                                            setState(() => filter = group),
                                      ))
                            ])),
                        if (!searching)
                          Text(
                              planner.restored > 0
                                  ? '保留了 ${planner.restored} 项识别结果和勾选。返回目录可更改栏目。'
                                  : '自动勾选路径明确的栏目。按示例识别的结果需要自己勾选。',
                              style:
                                  const TextStyle(color: muted, fontSize: 13))
                      ])),
              Expanded(
                  child: keys.isEmpty
                      ? Center(
                          child: Text(query.isEmpty ? '此分组暂时没有栏目' : '没有匹配的栏目'))
                      : ListView.builder(
                          key: ValueKey((filter, query)),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: keys.length,
                          itemBuilder: (_, i) => _row(keys[i]))),
              if (MediaQuery.viewInsetsOf(context).bottom == 0)
                Padding(
                    padding: const EdgeInsets.all(16),
                    child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                            onPressed:
                                planner.selectedCount == 0 ? null : _save,
                            child: Text('订阅已选的 ${planner.selectedCount} 项')))),
            ]))));
  }
}
