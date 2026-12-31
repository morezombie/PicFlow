part of 'home.dart';

enum _AddAction {
  preview,
  guided,
  sections,
  teach,
  original,
  webSections,
  extra
}

typedef _ExistingAction = ({String key, bool manage});

typedef _AddRequest = ({
  Uri url,
  _AddAction action,
  ReadingGoal goal,
  Arrival? arrival
});

class _AddSource extends StatefulWidget {
  final String? shared;
  final List<String> previous;
  final bool start;
  final ReadingGoal goal;
  final _IntakeMemory? memory;
  final ReadSource read;
  final Future<bool> Function(List<Uri>, ReadingGoal) pick;
  final Map<String, Feed> existing;
  final Future<bool> Function(_AddRequest) onSubmit;
  const _AddSource(
      {this.shared,
      this.previous = const [],
      this.start = false,
      this.goal = ReadingGoal.automatic,
      this.memory,
      required this.pick,
      this.existing = const {},
      this.read = readPage,
      required this.onSubmit});
  @override
  State<_AddSource> createState() => _AddSourceState();
}

class _AddSourceState extends State<_AddSource>
    with TransientMemory<_AddSource> {
  final input = TextEditingController();
  String? error;
  SharedAddresses? _addresses;
  late ReadingGoal _goal = widget.goal;
  @override
  void initState() {
    super.initState();
    final shared = widget.shared;
    if (shared == null) return;
    _addresses = SharedAddresses.parse(shared);
    if (_addresses != null) {
      input.text = _addresses!.items.join(' ');
      return;
    }
    final link = subscriptionUrl(shared);
    if (link == null || !shared.toLowerCase().contains('https://')) {
      error = '没有找到可订阅的链接，请分享一个 HTTPS 网页';
    } else {
      input.text = link.toString();
      if (widget.start) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              ModalRoute.of(context)?.isCurrent == true &&
              url == link) _submit();
        });
      }
    }
  }

  Future<void> _previousSite() async {
    final site = await showModalBottomSheet<String>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (_) => _PreviousSites(widget.previous));
    if (!mounted || site == null) return;
    input.text = 'https://$site/';
    setState(_changed);
    await _submit();
  }

  Uri? get url => _addresses == null ? subscriptionUrl(input.text) : null;

  Future<void> _multiple(SharedAddresses batch) async {
    if (_external || _loading != null) return;
    _external = true;
    FocusScope.of(context).unfocus();
    try {
      final done = await widget.pick(batch.items, _goal);
      if (done && mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    } finally {
      _external = false;
    }
  }

  Feed? _redirect;
  Feed? _existing(Uri? uri) =>
      _redirect ?? (uri == null ? null : widget.existing[pageIdentity(uri)]);
  bool _advanced = false;

  void _visit(Feed feed, {bool manage = false}) {
    if (_loading != null || _external) return;
    Navigator.pop<_ExistingAction>(context, (key: feed.key, manage: manage));
  }

  @override
  void releaseUnused() {
    _last = null;
  }

  @override
  void dispose() {
    _loading?.cancel();
    input.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      final text = data?.text ?? '';
      final batch = SharedAddresses.parse(text);
      if (batch != null) {
        input.text = batch.items.join(' ');
        setState(() {
          _changed();
          _addresses = batch;
        });
        FocusScope.of(context).unfocus();
        return;
      }
      final link = subscriptionUrl(text);
      if (link == null) {
        setState(() => error = '剪贴板里没有可订阅的网址，请复制一个 HTTPS 链接');
        return;
      }
      input.text = link.toString();
      setState(_changed);
      FocusScope.of(context).unfocus();
    } on PlatformException {
      if (mounted) setState(() => error = '无法读取剪贴板，请长按输入框粘贴');
    }
  }

  Cancellation? _loading;
  bool _external = false;
  SiteCooldown? _paused;
  _AddAction? _retry;
  bool _failed = false;
  ({Uri requested, Source source, DateTime until})? _last;

  void _stop() {
    final task = _loading;
    _loading = null;
    task?.cancel();
  }

  void _changed() {
    _stop();
    _addresses = SharedAddresses.parse(input.text);
    _last = null;
    _redirect = null;
    _failed = false;
    _paused = null;
    _retry = null;
    error = null;
  }

  Future<bool> _confirm(Uri requested, Uri result) async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return false;
    if (requested.origin == result.origin) return true;
    return await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
                    title: const Text('即将访问另一个站点'),
                    content: Text(
                        '${requested.authority} → ${result.authority}\n是否访问目标站点并从那里开始选择？'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('改网址')),
                      FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('继续')),
                    ])) ??
        false;
  }

  Future<void> _submit([_AddAction? action]) async {
    if (_external || _loading != null) return;
    final multiple = _addresses;
    if (multiple != null) {
      await _multiple(multiple);
      return;
    }
    final value = url;
    if (value == null) {
      setState(() => error = '请粘贴一个可浏览的 HTTPS 网页地址');
      return;
    }
    FocusScope.of(context).unfocus();
    final existing = _existing(value);
    if (existing != null &&
        action != _AddAction.extra &&
        action != _AddAction.sections &&
        action != _AddAction.webSections) {
      _visit(existing);
      return;
    }
    if (clientRoute(value) && action == null) {
      if (!browserAvailable) {
        setState(() => error = '当前平台不支持网页点选');
        return;
      }
      action = _AddAction.teach;
    }
    if (_paused?.active == true &&
        (action == null ||
            action == _AddAction.preview ||
            action == _AddAction.guided ||
            action == _AddAction.sections)) return;
    widget.memory?.remember(value, _goal);
    final direct = directVideo(value) || directPicture(value);
    final signal = Cancellation();
    setState(() {
      _loading = signal;
      _paused = null;
      error = null;
      _failed = false;
    });
    try {
      Arrival? arrival;
      final detect = action == null ||
          action == _AddAction.preview ||
          action == _AddAction.guided ||
          action == _AddAction.sections;
      if (detect && !direct && !clientRoute(value)) {
        final last = _last;
        final cached = last != null &&
                last.requested == value &&
                last.source.reusable &&
                DateTime.now().isBefore(last.until)
            ? last.source
            : null;
        arrival = await Arrival.open(value, _goal,
            confirm: _confirm,
            cancel: signal,
            reader: widget.read == readPage ? null : widget.read,
            previous: cached,
            sections: action == null ? null : action == _AddAction.sections);
        if (!mounted || signal.cancelled) return;
        final actual = arrival.source.url;
        final target = widget.existing[pageIdentity(actual)];
        if (target != null && !arrival.sections) {
          widget.memory?.forget(value);
          setState(() => _redirect = target);
          return;
        }
        if (arrival.empty) {
          throw FormatException(
              arrival.source.inventory.caution ?? '页面里没有读到可用链接或媒体，可从原网页点选。');
        }
        if (arrival.source.reusable &&
            arrival.source.nodes.length <= 10000 &&
            cached == null) {
          _last = (
            requested: value,
            source: arrival.source,
            until: DateTime.now().add(const Duration(minutes: 2))
          );
        }
      }
      if (!mounted ||
          signal.cancelled ||
          ModalRoute.of(context)?.isCurrent != true) return;
      final next = action ??
          (arrival?.sections == true
              ? _AddAction.sections
              : _AddAction.preview);
      _external = true;
      setState(() => _loading = null);
      final close = await widget.onSubmit((
        url: action == _AddAction.extra && existing != null
            ? existing.url
            : arrival?.source.url ?? value,
        goal: direct ? ReadingGoal.automatic : _goal,
        action: next,
        arrival: arrival,
      ));
      if (close) widget.memory?.forget(value);
      if (close && mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    } on Abandoned {
      return;
    } catch (e) {
      if (mounted && !signal.cancelled) {
        setState(() {
          _failed = true;
          unawaited(Updates.report(Metric.parseError));
          _retry = action;
          _paused = e is SiteCooldown ? e : null;
          _last = null;
          error = e is SiteCooldown
              ? null
              : e is FormatException
                  ? e.message
                  : subscriptionIssue(e, '网站');
        });
      }
    } finally {
      if (identical(_loading, signal)) {
        if (mounted) setState(() => _loading = null);
      } else if (!signal.cancelled) {
        _external = false;
      }
    }
  }

  Iterable<Widget> _alternatives(bool routed) sync* {
    Widget choice(
            _AddAction action, IconData icon, String title, String detail) =>
        ListTile(
            leading: Icon(icon),
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(title),
            subtitle: Text(detail),
            onTap: () => _submit(action));
    if (!routed) {
      yield choice(_AddAction.sections, Icons.checklist_rounded, '只选栏目',
          '勾选栏目，可一次添加多项。');
      yield choice(_AddAction.preview, Icons.photo_library_outlined, '直接找正文',
          '跳过栏目列表，预览作品或媒体。');
    }
    if (!browserAvailable) return;
    if (!routed && !_failed) {
      yield choice(_AddAction.teach, Icons.touch_app_outlined, '在原网页上点选',
          '等页面加载后，点出想看的作品和正文。');
    }
    if (!_failed && !routed) {
      yield choice(_AddAction.webSections, Icons.format_list_bulleted, '从原站选栏目',
          '读取网页里的菜单。之后可提取内容或保留原站直读。');
    }
    yield choice(
        _AddAction.original, Icons.public, '原站直读', '只保存当前入口，日后在原网页阅读。');
  }

  @override
  Widget build(BuildContext context) {
    final page = url;
    final existing = _existing(page);
    final routed = page != null && clientRoute(page);
    final file = page != null && (directVideo(page) || directPicture(page));
    return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
            20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 18),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('添加网站',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 22)),
              const SizedBox(height: 16),
              TextField(
                  controller: input,
                  keyboardType: TextInputType.url,
                  enableSuggestions: false,
                  autocorrect: false,
                  textInputAction: TextInputAction.go,
                  onChanged: (_) => setState(_changed),
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                      labelText: '网站或作品网址',
                      hintText: 'https://example.com',
                      errorText: error,
                      errorMaxLines: 2,
                      prefixIcon: const Icon(Icons.link),
                      suffixIcon: input.text.isEmpty
                          ? TextButton(
                              onPressed: _paste, child: const Text('粘贴'))
                          : IconButton(
                              tooltip: '清空链接',
                              onPressed: () => setState(() {
                                    widget.memory?.forget(page);
                                    input.clear();
                                    _changed();
                                  }),
                              icon: const Icon(Icons.close)))),
              const SizedBox(height: 16),
              if (input.text.isEmpty && widget.memory != null)
                ListenableBuilder(
                    listenable: widget.memory!,
                    builder: (context, _) {
                      final memory = widget.memory!;
                      if (!memory.available) return const SizedBox.shrink();
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.restore_rounded),
                        title: const Text('恢复上次未完成的链接'),
                        onTap: () {
                          final last = memory._pending;
                          if (last == null) return;
                          setState(() {
                            input.text = last.address.toString();
                            _changed();
                            _goal = last.goal;
                          });
                        },
                        trailing: IconButton(
                            icon: const Icon(Icons.close),
                            tooltip: '忘记上次链接',
                            onPressed: memory.clear),
                      );
                    }),
              if (_advanced &&
                  page != null &&
                  !file &&
                  existing == null &&
                  !routed)
                ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('内容类型 · ${_goal.title}'),
                    trailing: const Icon(Icons.expand_more),
                    onTap: () async {
                      final next = await chooseGoal(context, _goal);
                      if (mounted && next != null) setState(() => _goal = next);
                    }),
              if (routed && existing == null)
                const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Text('此地址由网页切换内容。请在原网页中点选，或选原站直读保留当前位置。')),
              if (_loading != null) ...[
                ReadMeter(_loading!.activity, stop: () => setState(_stop)),
              ] else ...[
                if (existing != null) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading:
                        const Icon(Icons.bookmark_added_outlined, color: mint),
                    title: Text(existing.title,
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(_redirect == null ? '已订阅此页' : '跳转后的页面已订阅'),
                    trailing: TextButton(
                        onPressed: () => _visit(existing, manage: true),
                        child: const Text('管理')),
                  ),
                  FilledButton.icon(
                      onPressed: () => _visit(existing),
                      icon: const Icon(Icons.arrow_forward),
                      label: const Text('打开订阅')),
                  if (!file &&
                      existing.plan != null &&
                      !existing.original &&
                      existing.plan!.paths.length < ReadPlan.maxBranches)
                    TextButton.icon(
                        onPressed: () => _submit(_AddAction.extra),
                        icon: const Icon(Icons.add),
                        label: const Text('添加其他内容类型')),
                  if (!file && (!routed || browserAvailable))
                    TextButton(
                        onPressed: () => _submit(routed
                            ? _AddAction.webSections
                            : _AddAction.sections),
                        child: const Text('从此页添加其他栏目')),
                ] else if (input.text.trim().isEmpty) ...[
                  if (widget.previous.isNotEmpty)
                    TextButton.icon(
                        onPressed: _previousSite,
                        icon: const Icon(Icons.history),
                        label: const Text('从旧站点选')),
                ] else if (_addresses case final batch?) ...[
                  Text(
                      [
                        '识别到 ${batch.items.length} 个入口',
                        if (batch.duplicates > 0)
                          '合并 ${batch.duplicates} 个重复地址',
                        if (batch.skipped > 0) '跳过 ${batch.skipped} 个不可用地址',
                      ].join(' · '),
                      style: const TextStyle(color: muted)),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                      onPressed: () => _multiple(batch),
                      icon: const Icon(Icons.checklist),
                      label: const Text('选择要读取的链接')),
                ] else ...[
                  if (_paused case final pause?)
                    RetryWindow(pause,
                        builder: (context, waiting) => Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(pause.message,
                                    style: const TextStyle(color: muted)),
                                FilledButton.icon(
                                  onPressed:
                                      waiting ? null : () => _submit(_retry),
                                  icon: const Icon(Icons.schedule),
                                  label: Text(waiting ? '等待网站恢复' : '重试'),
                                ),
                              ],
                            ))
                  else
                    FilledButton.icon(
                        style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 50)),
                        onPressed: routed && !browserAvailable
                            ? null
                            : () => _submit(_failed
                                ? _retry
                                : routed
                                    ? _AddAction.teach
                                    : null),
                        icon: Icon(routed
                            ? Icons.touch_app_outlined
                            : Icons.preview_outlined),
                        label: Text(_failed
                            ? '重试'
                            : routed
                                ? browserAvailable
                                    ? '在原网页上点选'
                                    : '当前平台不支持网页点选'
                                : file
                                    ? '预览媒体'
                                    : '下一步')),
                  if (!file &&
                      page != null &&
                      !routed &&
                      !_failed &&
                      _paused == null)
                    OutlinedButton.icon(
                        onPressed: () => _submit(_AddAction.guided),
                        icon: const Icon(Icons.touch_app_outlined),
                        label: const Text('我来选内容')),
                  if (!file &&
                      page != null &&
                      !routed &&
                      browserAvailable &&
                      _failed)
                    OutlinedButton.icon(
                        onPressed: () => _submit(_AddAction.teach),
                        icon: const Icon(Icons.touch_app_outlined),
                        label: const Text('在原网页上点选')),
                  if (!file &&
                      page != null &&
                      browserAvailable &&
                      (routed || _failed) &&
                      _paused?.active != true)
                    OutlinedButton.icon(
                        onPressed: () => _submit(_AddAction.webSections),
                        icon: const Icon(Icons.checklist),
                        label: const Text('从原网页读取栏目，勾选后预览')),
                  if (!file && page != null && !routed)
                    TextButton.icon(
                        icon: Icon(
                            _advanced ? Icons.expand_less : Icons.expand_more),
                        label: Text(_advanced ? '收起' : '更多选项'),
                        onPressed: () =>
                            setState(() => _advanced = !_advanced)),
                  if (!file && page != null && (_advanced || routed))
                    ..._alternatives(routed),
                ],
              ],
            ]));
  }
}

class _FirstSubscription extends StatelessWidget {
  final List<String> hosts;
  final VoidCallback add, pick;
  const _FirstSubscription(
      {required this.hosts, required this.add, required this.pick});
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Icon(Icons.bookmarks_outlined, size: 42, color: mint),
        const SizedBox(height: 18),
        const Text('添加第一个订阅',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 23)),
        const SizedBox(height: 8),
        const Text('粘贴网址，勾选想看的栏目。',
            textAlign: TextAlign.center, style: TextStyle(color: muted)),
        const SizedBox(height: 24),
        FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            onPressed: add,
            icon: const Icon(Icons.add_link),
            label: const Text('添加网站')),
        if (hosts.isNotEmpty) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
              onPressed: pick,
              icon: const Icon(Icons.history),
              label: Text('从旧站点选 · ${hosts.length}')),
        ],
      ]));
}

class _PreviousSites extends StatefulWidget {
  final List<String> sites;
  const _PreviousSites(this.sites);
  @override
  State<_PreviousSites> createState() => _PreviousSitesState();
}

class _PreviousSitesState extends State<_PreviousSites> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final sites = query.isEmpty
        ? widget.sites
        : widget.sites.where((s) => s.toLowerCase().contains(query)).toList();
    return Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: FractionallySizedBox(
            heightFactor: .88,
            child: Column(children: [
              const ListTile(
                  title: Text('从旧站点选',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 20)),
                  subtitle: Text('点站名读取栏目，勾选后再订阅。')),
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                          hintText: '搜索站点', prefixIcon: Icon(Icons.search)),
                      onChanged: (text) =>
                          setState(() => query = text.trim().toLowerCase()))),
              Expanded(
                  child: sites.isEmpty
                      ? const Center(child: Text('没有匹配的站点'))
                      : ListView.builder(
                          key: ValueKey(query),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: sites.length,
                          itemBuilder: (_, index) => ListTile(
                              title: Text(sites[index]),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () =>
                                  Navigator.pop(context, sites[index])))),
            ])));
  }
}
