part of 'home.dart';

enum _DomainSet {
  previous('升级前'),
  current('当前'),
  imported('导入'),
  recovered('待重建');

  final String label;
  const _DomainSet(this.label);
}

class _DomainScreen extends StatefulWidget {
  final Subscriptions storage;
  final Future<void> Function(String)? add;
  final Future<bool> Function(List<Uri>) pick;
  final Future<void> Function(String) open, manage;
  const _DomainScreen(this.storage,
      {required this.add,
      required this.pick,
      required this.open,
      required this.manage});
  @override
  State<_DomainScreen> createState() => _DomainScreenState();
}

class _DomainScreenState extends State<_DomainScreen> {
  static const _channel = MethodChannel('local.picflow/domains');
  DomainVault get vault => widget.storage.domains;
  DomainList get current => widget.storage.current;
  bool get readOnly => !widget.storage.opened || widget.add == null;
  final _groups = <String, List<Feed>>{};
  Object? _snapshot;
  bool _visiting = false;
  final _search = ListSearch<String>();
  void _index() {
    final sites = widget.storage.sites;
    if (identical(_snapshot, sites)) return;
    _snapshot = sites;
    _groups.clear();
    for (final feed in widget.storage.active) {
      final host = feed.url.host;
      final normalized =
          host.endsWith('.') ? host.substring(0, host.length - 1) : host;
      (_groups[normalized] ??= []).add(feed);
    }
  }

  Future<void> _pick(List<String> visible) async {
    if (busy || readOnly || _visiting) return;
    _visiting = true;
    FocusScope.of(context).unfocus();
    try {
      final entries = <Uri>[
        for (final host in visible)
          if (webLocation('https://$host/') case final address?) address,
      ];
      await widget.pick(entries);
    } finally {
      _visiting = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _visit(String host) async {
    if (busy || readOnly || _visiting) return;
    _visiting = true;
    FocusScope.of(context).unfocus();
    try {
      final entries = _groups[host] ?? const <Feed>[];
      if (entries.isEmpty) {
        await widget.add!(host);
        return;
      }
      final action = await showModalBottomSheet<({String? key, bool manage})>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (ctx) => FractionallySizedBox(
          heightFactor: .78,
          child: Column(children: [
            ListTile(
                title: Text(host, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('当前已订阅 ${entries.length} 项')),
            ListTile(
                leading: const Icon(Icons.add_circle_outline, color: mint),
                title: const Text('从站点首页添加其他内容'),
                onTap: () => Navigator.pop(ctx, (key: null, manage: false))),
            const Divider(height: 1),
            Expanded(
                child: ListView.builder(
              itemCount: entries.length,
              itemBuilder: (_, i) {
                final row = entries[i];
                return ListTile(
                  title: Text(row.title,
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(locationLabel(row.url),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(
                      tooltip: '管理订阅',
                      icon: const Icon(Icons.tune),
                      onPressed: () =>
                          Navigator.pop(ctx, (key: row.key, manage: true))),
                  onTap: () =>
                      Navigator.pop(ctx, (key: row.key, manage: false)),
                );
              },
            )),
          ]),
        ),
      );
      if (action == null || !mounted) return;
      final key = action.key;
      if (key == null) {
        await widget.add!(host);
      } else if (action.manage) {
        await widget.manage(key);
      } else {
        await widget.open(key);
      }
    } finally {
      _visiting = false;
      if (mounted) setState(() {});
    }
  }

  late _DomainSet selected = current.hosts.isNotEmpty
      ? _DomainSet.current
      : vault.previous.hosts.isNotEmpty
          ? _DomainSet.previous
          : _DomainSet.imported;
  String query = '';
  bool unadded = false;
  bool busy = false;
  DomainList _list(_DomainSet set) => switch (set) {
        _DomainSet.previous => vault.previous,
        _DomainSet.current => current,
        _DomainSet.imported => vault.imported,
        _DomainSet.recovered => widget.storage.recovered,
      };

  String get _warning {
    final issues = vault.issues;
    return [
      if (issues.contains(DomainIssue.upgrade)) '未能提取旧版域名',
      if (issues.contains(DomainIssue.partial))
        vault.previous.skipped > 0
            ? '升级前有 ${vault.previous.skipped} 条地址无法提取域名'
            : '升级前的清单可能不完整',
      if (issues.contains(DomainIssue.latest)) '当前域名备份未同步',
      if (issues.contains(DomainIssue.imported)) '无法读取导入清单',
      if (issues.isEmpty) '无法打开域名备份目录'
    ].join(' · ');
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _action(Future<void> Function() run) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await run();
    } on FormatException catch (e) {
      _message(e.message);
    } catch (_) {
      _message('未能读写域名清单，请检查文件或存储空间。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _export(DomainList group) async {
    if (Platform.isAndroid) {
      final saved = await _channel.invokeMethod<bool>('save', group.text);
      if (saved == true) _message('已导出 ${group.hosts.length} 个域名');
      return;
    }
    await showDialog<void>(
        context: context,
        builder: (ctx) =>
            AlertDialog(
                title: const Text('长按复制域名'),
                content:
                    SingleChildScrollView(child: SelectableText(group.text)),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('完成'))
                ]));
  }

  Future<void> _import(bool fromFile) async {
    final raw = fromFile ? await _channel.invokeMethod<String>('open') : '';
    if (!mounted || raw == null) return;
    final count = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DomainImport(widget.storage, raw),
    );
    if (count == null || !mounted) return;
    setState(() {
      selected = _DomainSet.imported;
      query = '';
      unadded = false;
    });
    _message(count == 0 ? '没有新域名' : '已添加 $count 个域名到本机清单');
  }

  Future<void> _remove(List<String> visible) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('移除筛选出的 ${visible.length} 个域名？'),
        content: const Text('只从导入清单中移除，保留订阅和升级前的域名备份。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('移除')),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final removed = await widget.storage.removeImported(visible.toSet());
    _message('已从导入清单移除 $removed 个域名');
  }

  @override
  Widget build(BuildContext context) {
    _index();
    final group = _list(selected);
    final pending = selected != _DomainSet.current && !readOnly;
    final matches = _search.filter(group.hosts, query, (name) => name);
    final visible = pending && unadded
        ? matches
            .where((name) => !_groups.containsKey(name))
            .toList(growable: false)
        : matches;
    return Scaffold(
        appBar: AppBar(title: const Text('域名备份')),
        body: SafeArea(
            child: Center(
                child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: CustomScrollView(slivers: [
                      SliverToBoxAdapter(
                          child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (widget.storage.unreadable > 0)
                                      Text(
                                          '已隔离 ${widget.storage.unreadable} 条异常记录，原始内容保留在本机。待重建仅列出其中可提取的在用站点域名。',
                                          style: const TextStyle(color: rose)),
                                    Text(
                                        readOnly
                                            ? '订阅库暂时不可用。可导出上次保存的域名，暂不支持添加。'
                                            : '清单只含域名。点选可查看已有订阅或填入添加页，确认后才访问。',
                                        style: const TextStyle(color: muted)),
                                    if (group.skipped > 0)
                                      Text(
                                          '仅能导出 ${group.hosts.length} 个域名。另有 ${group.skipped} 条地址无法识别。',
                                          style: const TextStyle(color: rose)),
                                    if (widget.storage.backupPending)
                                      if (!readOnly)
                                        TextButton(
                                            onPressed: busy
                                                ? null
                                                : () => _action(widget
                                                    .storage.backupPrevious),
                                            child: Text('$_warning，点此重试')),
                                    const SizedBox(height: 12),
                                    Wrap(spacing: 8, children: [
                                      for (final set in _DomainSet.values)
                                        if (set != _DomainSet.recovered ||
                                            widget.storage.unreadable > 0)
                                          ChoiceChip(
                                              label: Text(
                                                  '${readOnly && set == _DomainSet.current ? "上次保存" : set.label} ${_list(set).hosts.length}'),
                                              selected: selected == set,
                                              showCheckmark: false,
                                              onSelected: busy
                                                  ? null
                                                  : (_) => setState(() {
                                                        selected = set;
                                                        query = '';
                                                      }))
                                    ]),
                                    Wrap(spacing: 6, children: [
                                      TextButton.icon(
                                          icon: const Icon(
                                              Icons.file_download_outlined),
                                          label: Text(
                                              '导出本组 ${group.hosts.length} 站'),
                                          onPressed: busy || group.hosts.isEmpty
                                              ? null
                                              : () => _action(
                                                  () => _export(group))),
                                      if (visible.length < group.hosts.length &&
                                          visible.isNotEmpty)
                                        TextButton(
                                            onPressed: busy
                                                ? null
                                                : () => _action(() => _export(
                                                    group.subset(
                                                        visible.toSet()))),
                                            child: Text(
                                                '导出筛选的 ${visible.length} 站')),
                                      if (!readOnly &&
                                          selected == _DomainSet.imported &&
                                          visible.isNotEmpty)
                                        TextButton(
                                            onPressed: busy
                                                ? null
                                                : () => _action(
                                                    () => _remove(visible)),
                                            child: Text(
                                                '移除筛选的 ${visible.length} 站')),
                                      if (!readOnly && Platform.isAndroid)
                                        TextButton(
                                            onPressed: busy
                                                ? null
                                                : () => _action(
                                                    () => _import(true)),
                                            child: const Text('导入文件')),
                                      if (!readOnly)
                                        TextButton(
                                            onPressed: busy
                                                ? null
                                                : () => _action(
                                                    () => _import(false)),
                                            child: const Text('粘贴域名')),
                                    ]),
                                    const Text('导出的文本包含站点名称，请选择可信的保存位置。',
                                        style: TextStyle(
                                            color: muted, fontSize: 12)),
                                    if (pending && group.hosts.isNotEmpty)
                                      FilterChip(
                                          label: const Text('只看尚未添加的站点'),
                                          selected: unadded,
                                          onSelected: (value) =>
                                              setState(() => unadded = value)),
                                    if (pending && visible.isNotEmpty)
                                      TextButton.icon(
                                          onPressed: busy
                                              ? null
                                              : () => _pick(visible),
                                          icon: const Icon(Icons.checklist),
                                          label: const Text('勾选多个站点，重新选栏目')),
                                    if (busy) const LinearProgressIndicator(),
                                    if (group.hosts.isNotEmpty) ...[
                                      const SizedBox(height: 12),
                                      TextField(
                                          key: ValueKey(selected),
                                          onChanged: (s) => setState(() =>
                                              query = s.trim().toLowerCase()),
                                          decoration: const InputDecoration(
                                              hintText: '搜索域名',
                                              prefixIcon: Icon(Icons.search)))
                                    ],
                                    if (visible.isEmpty)
                                      Padding(
                                          padding: const EdgeInsets.symmetric(
                                              vertical: 32),
                                          child: Center(
                                              child: Text(query.isEmpty
                                                  ? '此组暂无域名'
                                                  : '没有匹配的域名')))
                                  ]))),
                      SliverList.builder(
                          itemCount: visible.length,
                          itemBuilder: (ctx, i) => ListTile(
                              title: Text(visible[i]),
                              trailing: readOnly
                                  ? null
                                  : _groups.containsKey(visible[i])
                                      ? Text('${_groups[visible[i]]!.length} 项',
                                          style: const TextStyle(color: muted))
                                      : const Icon(Icons.add_circle_outline,
                                          color: mint),
                              onTap: busy || readOnly
                                  ? null
                                  : () => _visit(visible[i]))),
                    ])))));
  }
}

class _DomainImport extends StatefulWidget {
  final Subscriptions storage;
  final String initial;
  const _DomainImport(this.storage, this.initial);
  @override
  State<_DomainImport> createState() => _DomainImportState();
}

class _DomainImportState extends State<_DomainImport> {
  late final lines = TextEditingController(text: widget.initial);
  String? problem;
  bool saving = false;
  @override
  void dispose() {
    lines.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final added = await widget.storage.importDomains(lines.text);
      if (mounted) Navigator.pop(context, added);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        problem = e is FormatException ? e.message : '未能写入清单，请检查存储空间后重试。';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !saving,
        child: AlertDialog(
          scrollable: true,
          title: const Text('导入域名'),
          content: TextField(
            controller: lines,
            minLines: 3,
            maxLines: 7,
            readOnly: saving,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              hintText: 'example.org\nwww.example.org',
              helperText: '每行一个域名。导入后不会自动访问。',
              helperMaxLines: 2,
              errorMaxLines: 3,
              errorText: problem,
            ),
          ),
          actions: [
            TextButton(
                onPressed: saving ? null : () => Navigator.pop(context),
                child: const Text('取消')),
            FilledButton(
                onPressed: saving ? null : _save,
                child: Text(saving ? '保存中…' : '导入')),
          ],
        ),
      );
}
