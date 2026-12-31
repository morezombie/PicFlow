part of 'home.dart';

enum _Change { save, select, remove }

typedef _FeedEdit = ({
  Uri url,
  String name,
  bool original,
  ReadPlan? plan,
  _Change action
});

class _ManageFeed extends StatefulWidget {
  final Feed feed;
  final Set<String> active;
  final Future<bool> Function(_FeedEdit) apply;
  const _ManageFeed(this.feed, this.active, {required this.apply});
  @override
  State<_ManageFeed> createState() => _ManageFeedState();
}

class _ManageFeedState extends State<_ManageFeed> {
  late final address = TextEditingController(text: widget.feed.key);
  late final name = TextEditingController(text: widget.feed.title);
  late bool original = widget.feed.original;
  late ReadPlan? _program = widget.feed.plan;
  bool saving = false;
  String? error;
  @override
  void dispose() {
    address.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> _accept(_FeedEdit draft) async {
    if (saving) return;
    FocusScope.of(context).unfocus();
    setState(() => saving = true);
    try {
      if (await widget.apply(draft) && mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _namePath(ReadPlan plan, int index) async {
    if (saving || _program != plan) return;
    final path = plan.paths[index];
    var label = path.label;
    String? problem;
    final next = await showDialog<ReadPlan>(
        context: context,
        builder: (context) => StatefulBuilder(builder: (ctx, update) {
              void confirm() {
                try {
                  Navigator.pop(ctx, plan.rename(index, label));
                } on FormatException catch (error) {
                  update(() => problem = error.message);
                }
              }

              return AlertDialog(
                  title: const Text('命名读法'),
                  scrollable: true,
                  content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(path.summary,
                            style: const TextStyle(color: muted)),
                        const SizedBox(height: 12),
                        TextFormField(
                            initialValue: path.label,
                            autofocus: true,
                            maxLength: 40,
                            enableSuggestions: false,
                            autocorrect: false,
                            decoration: InputDecoration(
                                hintText: '例如 最新图集',
                                errorText: problem,
                                helperText: '留空使用默认名称'),
                            onChanged: (value) => label = value,
                            onFieldSubmitted: (_) => confirm())
                      ]),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('取消')),
                    FilledButton(onPressed: confirm, child: const Text('确定'))
                  ]);
            }));
    if (mounted && !saving && next != null && _program == plan) {
      setState(() => _program = next);
    }
  }

  Widget _previous(ReadPlan now, ReadPlan prior) {
    final used = now == prior;
    return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.history),
        title: Text(used ? '已选上次读法，保存后生效' : '上次读法 · ${prior.paths.length} 种'),
        subtitle: Text([
          prior.paths[prior.branch].summary,
          if (!used) ...prior.changesFrom(now),
        ].join('\n')),
        trailing: TextButton(
            onPressed: saving || used
                ? null
                : () => setState(() {
                      _program = prior;
                      original = false;
                    }),
            child: Text(used ? '已选' : '切换')));
  }

  void _submit(_Change action) {
    if (saving) return;
    final old = widget.feed;
    if (action == _Change.remove) {
      _accept((
        url: old.url,
        name: old.title,
        original: old.original,
        plan: old.plan,
        action: action
      ));
      return;
    }
    final url = subscriptionUrl(address.text);
    if (url == null) {
      setState(() => error = '请使用可浏览的 HTTPS 地址');
      return;
    }
    if (widget.active.contains(pageIdentity(url)) &&
        pageIdentity(old.url) != pageIdentity(url)) {
      setState(() => error = '此地址已有订阅');
      return;
    }
    final live = action == _Change.save &&
        original &&
        !directVideo(url) &&
        !directPicture(url);
    final choose = !live &&
        (action == _Change.select || url != old.url || old.plan == null);
    _accept((
      url: url,
      name: name.text.trim(),
      original: live,
      plan: url == old.url ? _program : null,
      action: choose ? _Change.select : action
    ));
  }

  @override
  Widget build(BuildContext context) {
    final same = subscriptionUrl(address.text) == widget.feed.url;
    final program = same ? _program : null;
    return PopScope(
        canPop: !saving,
        child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
                18, 0, 18, MediaQuery.viewInsetsOf(context).bottom + 22),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('管理订阅',
                      style:
                          TextStyle(fontWeight: FontWeight.w700, fontSize: 22)),
                  const SizedBox(height: 14),
                  TextField(
                      readOnly: saving,
                      controller: name,
                      decoration: const InputDecoration(labelText: '显示名称')),
                  const SizedBox(height: 12),
                  TextField(
                      readOnly: saving,
                      controller: address,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      enableSuggestions: false,
                      onChanged: (_) => setState(() => error = null),
                      decoration:
                          InputDecoration(labelText: '订阅入口', errorText: error)),
                  if (widget.feed.status case final report?)
                    Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(report.label,
                            style: TextStyle(
                                color: report.evidence.needsAttention
                                    ? rose
                                    : muted))),
                  if (program != null) ...[
                    const SizedBox(height: 14),
                    Text('读取方式 · ${program.paths.length} 种',
                        style: const TextStyle(color: mint)),
                    if (program.hasEntrances)
                      SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('直接进入正文'),
                          subtitle: const Text('只有一个明确的阅读入口时自动进入。'),
                          value: program.paths.any((p) =>
                              p.levels.any((l) => l.autoEnter && l.entrance)),
                          onChanged: saving
                              ? null
                              : (v) => setState(
                                  () => _program = program.enterDirectly(v))),
                    if (program.paths.length > 1)
                      const Text('选择优先读法。同时匹配多组时，可在阅读页切换。',
                          style: TextStyle(color: muted)),
                    for (final (i, path) in program.paths.indexed)
                      ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: program.paths.length == 1
                              ? null
                              : Radio<int>(
                                  value: i,
                                  groupValue: program.branch,
                                  onChanged: saving
                                      ? null
                                      : (_) => setState(
                                          () => _program = program.prefer(i))),
                          title: Text(path.display(i),
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text([
                            path.summary,
                            if (path.levels.any((l) => l.visibleLater))
                              '可能需要原网页'
                          ].join(' · ')),
                          onTap: saving
                              ? null
                              : () {
                                  if (program.paths.length == 1) {
                                    _namePath(program, i);
                                  } else {
                                    setState(
                                        () => _program = program.prefer(i));
                                  }
                                },
                          trailing:
                              Row(mainAxisSize: MainAxisSize.min, children: [
                            IconButton(
                                tooltip: '命名读法',
                                onPressed:
                                    saving ? null : () => _namePath(program, i),
                                icon: const Icon(
                                    Icons.drive_file_rename_outline)),
                            if (program.paths.length > 1)
                              IconButton(
                                  tooltip: '移除这组读法',
                                  icon: const Icon(Icons.remove_circle_outline),
                                  onPressed: saving
                                      ? null
                                      : () => setState(
                                          () => _program = program.remove(i)))
                          ])),
                    if (widget.feed.prior case final prior?)
                      _previous(program, prior),
                    if (program != widget.feed.plan)
                      Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                              onPressed: saving
                                  ? null
                                  : () => setState(() {
                                        _program = widget.feed.plan;
                                        original = widget.feed.original;
                                      }),
                              child: const Text('撤销读法调整'))),
                  ] else if (!same && widget.feed.plan != null)
                    const Text('更换入口后，原来的读法不会带到新地址。',
                        style: TextStyle(color: muted)),
                  if (browserAvailable)
                    SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('原站直读'),
                        subtitle:
                            Text(same ? '用原网页浏览，已选的读取方式仍保留。' : '直接浏览新地址。'),
                        value: original,
                        onChanged: saving
                            ? null
                            : (v) => setState(() => original = v)),
                  const SizedBox(height: 8),
                  if (saving) const LinearProgressIndicator(),
                  OutlinedButton.icon(
                      onPressed: saving ? null : () => _submit(_Change.select),
                      icon: const Icon(Icons.tune),
                      label: const Text('重新选择内容')),
                  FilledButton.icon(
                      onPressed: saving ? null : () => _submit(_Change.save),
                      icon: const Icon(Icons.check),
                      label: Text(!original &&
                              (program == null ||
                                  subscriptionUrl(address.text) !=
                                      widget.feed.url)
                          ? '识别并预览'
                          : '保存')),
                  TextButton(
                      onPressed: saving ? null : () => _submit(_Change.remove),
                      child: const Text('移除订阅', style: TextStyle(color: rose))),
                ])));
  }
}
