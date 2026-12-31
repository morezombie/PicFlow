part of 'home.dart';

typedef _SubscriptionChange = ({Set<String> urls, bool restore});

String _subscriptionKeywords(String url, String title) {
  final decoded = url.contains('%') ? readable(url) : '';
  return '$title $url $decoded'.toLowerCase();
}

Future<bool> _confirmSubscriptions(
    BuildContext context, Map<String, String> feeds,
    {bool restore = false, int hidden = 0}) async {
  final byHost = <String, List<String>>{};
  for (final e in feeds.entries) {
    (byHost[Uri.parse(e.key).host] ??= []).add(e.value);
  }
  final action = restore ? '恢复' : '移除';
  final summary = byHost.entries.map((e) {
    final items = e.value;
    final detail = items.length <= 2 ? items.join('、') : '${items.length} 项';
    return '${e.key} · $detail';
  }).join('\n');
  final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
              scrollable: true,
              insetPadding:
                  const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              title: Text('$action ${feeds.length} 个订阅？',
                  style: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.w700)),
              content: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (hidden > 0)
                      Text('含结果外的 $hidden 项',
                          style: const TextStyle(color: rose)),
                    Text(restore
                        ? '恢复到首页，沿用之前的订阅设置。'
                        : '保留收藏、点赞和订阅设置。可在「批量管理 → 已移除」恢复。'),
                    const SizedBox(height: 16),
                    Text(summary,
                        style: const TextStyle(color: muted, fontSize: 14)),
                  ]),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('取消')),
                TextButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text('确认$action',
                        style: TextStyle(color: restore ? mint : rose)))
              ]));
  return confirmed == true;
}

class _SubscriptionManager extends StatefulWidget {
  final Subscriptions storage;
  final bool archived;
  final String query;
  final Set<String> visible;
  final String? scope;
  const _SubscriptionManager(this.storage,
      {required this.archived,
      required this.query,
      required this.visible,
      required this.scope});

  @override
  State<_SubscriptionManager> createState() => _SubscriptionManagerState();
}

class _SubscriptionManagerState extends State<_SubscriptionManager> {
  late bool _archived = widget.archived;
  late String? _scope = widget.scope;
  late final _search = TextEditingController(text: widget.query);
  final _toRemove = <String>{};
  final _toRestore = <String>{};
  Set<String> get _selected => _archived ? _toRestore : _toRemove;
  final _expanded = <String>{};
  final _index = <String, ({Uri uri, String name, String search})>{};
  final _groups = <String, List<String>>{};
  final _totals = <String, int>{};
  final _matches = <String>{};
  final _rows = <String>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  // Index each URL once per list, outside keystrokes and checkbox rebuilds.
  void _load() {
    final feeds = _archived ? widget.storage.archived : widget.storage.sites;
    _index.clear();
    _totals.clear();
    // Match the order on the home screen, even when a search was in progress.
    final ordered = {
      if (!_archived) ...widget.visible.where(feeds.containsKey),
      ...feeds.keys
    };
    for (final url in ordered) {
      final name = feeds[url]!;
      final uri = Uri.parse(url);
      _totals[uri.host] = (_totals[uri.host] ?? 0) + 1;
      _index[url] =
          (uri: uri, name: name, search: _subscriptionKeywords(url, name));
    }
    _filter();
  }

  void _filter() {
    final query = _search.text.trim().toLowerCase();
    _expanded.clear();
    _matches.clear();
    _groups.clear();
    for (final e in _index.entries) {
      if (!_archived && _scope != null && !widget.visible.contains(e.key)) {
        continue;
      }
      if (query.isNotEmpty && !e.value.search.contains(query)) continue;
      (_groups[e.value.uri.host] ??= []).add(e.key);
      _matches.add(e.key);
    }
    if (query.isNotEmpty) _expanded.addAll(_groups.keys);
    _layoutRows();
  }

  void _layoutRows() {
    _rows.clear();
    for (final group in _groups.entries) {
      _rows.add(group.key);
      if (_expanded.contains(group.key)) _rows.addAll(group.value);
    }
  }

  void _toggle(Iterable<String> urls) {
    FocusScope.of(context).unfocus();
    setState(() {
      if (urls.every(_selected.contains)) {
        _selected.removeAll(urls);
      } else {
        _selected.addAll(urls);
      }
    });
  }

  Future<void> _apply(int hidden) async {
    FocusScope.of(context).unfocus();
    final ok = await _confirmSubscriptions(
        context, {for (final k in _selected) k: _index[k]!.name},
        restore: _archived, hidden: hidden);
    if (!mounted || !ok) return;
    Navigator.pop<_SubscriptionChange>(
        context, (urls: _selected, restore: _archived));
  }

  Widget _host(String host) {
    final urls = _groups[host]!;
    final count = urls.where(_selected.contains).length;
    final expanded = _expanded.contains(host);
    final total = _totals[host]!;
    final scope =
        urls.length == total ? '$total 项' : '匹配 ${urls.length}/$total 项';
    final preview = expanded
        ? count == 0
            ? scope
            : '$scope · 已选 $count 项'
        : '$scope · ${urls.take(2).map((k) => _index[k]!.name).join('、')}';
    return Material(
        key: ValueKey(host),
        color: panel,
        child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            horizontalTitleGap: 6,
            leading: Checkbox(
                semanticLabel: '选择 $host 的 ${urls.length} 项',
                tristate: true,
                value: count == 0
                    ? false
                    : count == urls.length
                        ? true
                        : null,
                onChanged: (_) => _toggle(urls)),
            title: Text(host, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(preview,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: muted, fontSize: 12)),
            trailing: Icon(expanded ? Icons.expand_less : Icons.expand_more),
            onTap: () {
              FocusScope.of(context).unfocus();
              setState(() {
                if (!_expanded.remove(host)) _expanded.add(host);
                _layoutRows();
              });
            }));
  }

  // The host is already in the header. Keep the part distinguishing adjacent
  // feeds visible even when the URL has a long shared directory prefix.
  String _shortPath(Uri uri) => locationLabel(uri, short: true);

  Widget _feed(String url) {
    final feed = _index[url]!;
    final status = _archived ? widget.storage.status(url)?.label : null;
    return CheckboxListTile(
        key: ValueKey(url),
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: const EdgeInsets.only(left: 24, right: 16),
        title: Text(feed.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(status ?? _shortPath(feed.uri),
            semanticsLabel: status ?? url,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: muted, fontSize: 12)),
        value: _selected.contains(url),
        onChanged: (_) => _toggle([url]));
  }

  Widget _searchBox() => Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: TextField(
          controller: _search,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
              isDense: true,
              hintText: '搜索域名或栏目',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空搜索',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() {
                            _search.clear();
                            _filter();
                          }))),
          onChanged: (_) => setState(_filter)));

  Widget _toolbar(bool all) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(children: [
        Expanded(
            child: !_archived && _scope != null
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: InputChip(
                        label: Text('$_scope · ${_matches.length}'),
                        deleteButtonTooltipMessage: '清除筛选',
                        onDeleted: () => setState(() {
                              _scope = null;
                              _filter();
                            })))
                : Text('${_groups.length} 站 · ${_matches.length} 项',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: muted))),
        TextButton(
            onPressed: _matches.isEmpty ? null : () => _toggle(_matches),
            child: Text(all ? '取消当前全选' : '全选当前结果'))
      ]));

  Widget _actions(int hidden) {
    final filtering = _search.text.isNotEmpty || (!_archived && _scope != null);
    return Padding(
        padding: const EdgeInsets.all(12),
        child: _selected.isEmpty
            ? Text(filtering ? '仅勾选符合筛选条件的栏目' : '勾选整站，点站名展开栏目',
                style: const TextStyle(color: muted))
            : Column(children: [
                if (hidden > 0)
                  Text('含当前结果外的 $hidden 项',
                      style: const TextStyle(color: rose, fontSize: 13)),
                Row(children: [
                  TextButton(
                      onPressed: () => setState(_selected.clear),
                      child: const Text('清空选择')),
                  const SizedBox(width: 8),
                  Expanded(
                      child: FilledButton(
                          style: FilledButton.styleFrom(
                              backgroundColor: _archived ? mint : rose,
                              foregroundColor: bg,
                              minimumSize: const Size(0, 48)),
                          onPressed: () => _apply(hidden),
                          child: Text(
                              '${_archived ? "恢复" : "移除"} ${_selected.length} 项')))
                ])
              ]));
  }

  Widget _body(BuildContext ctx, BoxConstraints size) {
    final hidden = _selected.where((url) => !_matches.contains(url)).length;
    final all =
        _matches.isNotEmpty && _selected.length - hidden == _matches.length;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final compact = keyboard && size.maxHeight < 290;
    return Column(children: [
      _searchBox(),
      if (!compact || size.maxHeight >= 160) _toolbar(all),
      Expanded(
          child: _rows.isEmpty
              ? const Center(child: Text('找不到匹配的订阅'))
              : ListView.builder(
                  key: ValueKey((_archived, _search.text, _scope)),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: _rows.length,
                  itemBuilder: (context, i) => _groups.containsKey(_rows[i])
                      ? _host(_rows[i])
                      : _feed(_rows[i]))),
      if (!compact) _actions(hidden)
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final other = _archived ? widget.storage.sites : widget.storage.archived;
    return Scaffold(
        appBar: AppBar(
            titleSpacing: 4,
            title: FittedBox(
                fit: BoxFit.scaleDown, child: Text(_archived ? '已移除' : '批量管理')),
            actions: [
              if (other.isNotEmpty)
                TextButton(
                    onPressed: () {
                      FocusScope.of(context).unfocus();
                      setState(() {
                        _search.clear();
                        _archived = !_archived;
                        _load();
                      });
                    },
                    child:
                        Text('${_archived ? "订阅中" : "已移除"} · ${other.length}')),
              const SizedBox(width: 8)
            ]),
        body: SafeArea(
            child: Center(
                child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: LayoutBuilder(builder: _body)))));
  }
}
