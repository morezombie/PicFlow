part of 'home.dart';

extension _HomeCollections on _HomeState {
  Future<void> _importStaged() async {
    const digest = String.fromEnvironment('PICFLOW_COLLECTION_SHA256');
    if (!Platform.isAndroid || digest.isEmpty) return;
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      _importError = '导入文件标识无效';
      return;
    }
    try {
      final dir = await getExternalStorageDirectory();
      if (dir == null) return;
      final file = File('${dir.path}/picflow-$digest.json');
      if (!await file.exists()) return;
      await storage.importCollection(file, digest);
      try {
        await file.delete();
      } on FileSystemException {
        _importError = '订阅已导入，临时文件清理失败';
      }
    } catch (_) {
      _importError = '订阅导入失败，原订阅已保留。请检查文件后重启。';
    }
  }

  Future<void> _pickGroup() async {
    final counts = storage.collections.counts;
    Widget section(String title, List<String> names) {
      final options = names.where(counts.containsKey);
      if (options.isEmpty) return const SizedBox.shrink();
      return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: const TextStyle(
                    fontWeight: FontWeight.w600, color: muted, fontSize: 14)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final name in options)
                ChoiceChip(
                    label: Text('$name  ${counts[name]}',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    selected: _group == name,
                    showCheckmark: false,
                    backgroundColor: panel,
                    selectedColor: mint,
                    side: BorderSide.none,
                    labelStyle:
                        TextStyle(color: _group == name ? bg : Colors.white),
                    onSelected: (_) => Navigator.pop(context, name))
            ])
          ]));
    }

    final name = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (ctx) => SafeArea(
            top: false,
            child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('订阅分组',
                          style: TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 22)),
                      const SizedBox(height: 20),
                      section('来源', FeedCollections.sources),
                      section('标签', storage.collections.groups),
                    ]))));
    if (name != null && mounted) _switchGroup(name);
  }

  Widget _groupBar(CatalogRows rows) {
    final expanded = rows.groups.any((g) => _expanded.contains(g.host));
    final collections = storage.collections;
    final grouped = collections.counts.containsKey(FeedCollections.imported);
    return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (grouped)
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(
                      child: TextButton.icon(
                          style: TextButton.styleFrom(
                              backgroundColor: mint.withOpacity(.12),
                              foregroundColor: mint,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12)),
                          onPressed: _pickGroup,
                          icon: const Icon(Icons.folder_open_rounded, size: 17),
                          label: Row(mainAxisSize: MainAxisSize.min, children: [
                            Flexible(
                                child: Text(_group,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis)),
                            const Icon(Icons.expand_more_rounded, size: 18)
                          ]))),
                  if (_group != FeedCollections.all)
                    IconButton(
                        tooltip: '清除分组',
                        onPressed: () => _switchGroup(FeedCollections.all),
                        icon: const Icon(Icons.close_rounded,
                            color: muted, size: 18)),
                ]),
              TextButton.icon(
                  onPressed: rows.groups.isEmpty
                      ? null
                      : () => _updateExpansion(rows, expanded),
                  style: TextButton.styleFrom(foregroundColor: muted),
                  icon: Icon(
                      expanded
                          ? Icons.unfold_less_rounded
                          : Icons.unfold_more_rounded,
                      size: 17),
                  label: Text(expanded ? '全部收起' : '全部展开')),
            ]));
  }

  Widget _siteMenu(CatalogGroup group, bool pinned) {
    final host = group.host;
    return PopupMenuButton<String>(
        tooltip: '站点管理',
        icon: Icon(pinned ? Icons.push_pin_rounded : Icons.more_horiz_rounded,
            size: 20, color: pinned ? mint : muted),
        itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'pin', child: Text(pinned ? '取消置顶' : '置顶站点')),
              const PopupMenuItem(value: 'add', child: Text('添加本站栏目')),
              PopupMenuItem(
                  value: 'remove',
                  child: Text('移除这 ${group.entries.length} 项',
                      style: const TextStyle(color: rose))),
            ],
        onSelected: (action) async {
          if (action == 'add') {
            await _chooseSections(group.entries.first.feed.url.resolve('/'));
          } else if (action == 'remove') {
            await _remove(group.entries.map((e) => e.key));
          } else if (action == 'pin') {
            try {
              await storage.pinSite(host, !pinned);
              if (!mounted) return;
              _pinChanged(pinned);
            } catch (_) {
              if (mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('未能保存置顶设置')));
              }
            }
          }
        });
  }
}
