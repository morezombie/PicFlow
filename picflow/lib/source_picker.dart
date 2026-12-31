part of 'home.dart';

typedef _ReviewSelection = Future<bool> Function(
    Map<String, String>, ReadingGoal, BatchDraft);

/// The selection screens share membership, not the catalog's mutable
/// storage. Refresh the exact set when returning from a single-site edit.
class _IntakeCatalog {
  Set<String> existing;
  final Future<Set<String>> Function(Uri, ReadingGoal) open;
  _IntakeCatalog(this.existing, this.open);
  Future<void> visit(Uri entry, ReadingGoal goal) async {
    existing = await open(entry, goal);
  }
}

/// The first screen never opens the supplied addresses. Reading menus and
/// reading actual works are separate actions, both scoped to checked rows.
class _SourcePicker extends StatefulWidget {
  final ReadingGoal goal;
  final List<Uri> urls;
  final _IntakeCatalog catalog;
  final ReadSource read;
  final _ReviewSelection review;
  const _SourcePicker(this.urls,
      {required this.goal,
      required this.read,
      required this.catalog,
      required this.review});
  @override
  State<_SourcePicker> createState() => _SourcePickerState();
}

class _SourcePickerState extends State<_SourcePicker> {
  final _search = ListSearch<MenuItem>(allWords: true);
  final _selected = <String, MenuItem>{};
  final _draft = BatchDraft();
  late final List<MenuItem> _rows = [
    for (final url in widget.urls)
      MenuItem(
          url,
          url.path.isEmpty || url.path == '/'
              ? url.host
              : '${url.host} · ${locationLabel(url, short: true)}',
          entrance: true),
  ];
  String _text = '';
  bool _opening = false;
  late ReadingGoal _goal = widget.goal;

  Future<void> _open(bool menus) async {
    if (_opening || _selected.isEmpty) return;
    _opening = true;
    FocusScope.of(context).unfocus();
    try {
      final selected = _selected.values.toList();
      final bool? done;
      if (menus) {
        done = await Navigator.push<bool>(
            context,
            MaterialPageRoute(
                builder: (_) => _MenuPicker(widget, selected, _goal)));
      } else {
        final entries = {
          for (final row in selected)
            if (!widget.catalog.existing.contains(row.key))
              row.url.toString(): row.title,
        };
        if (entries.isEmpty) return;
        done = await widget.review(entries, _goal, _draft);
      }
      if (mounted && done == true) Navigator.pop(context, true);
    } finally {
      _opening = false;
      if (mounted && ModalRoute.of(context)?.isCurrent == true) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _search.filter(_rows, _text, (e) => e.search);
    final selected = _selected.length;
    final direct = selected > 0 &&
        _selected.keys.every((key) => !widget.catalog.existing.contains(key));
    final all = visible.isNotEmpty &&
        visible.every((row) => _selected.containsKey(row.key));
    return Scaffold(
      appBar: AppBar(title: Text('选择入口 · 已选 $selected')),
      body: SafeArea(
          child: Column(children: [
        Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: TextField(
                decoration: const InputDecoration(
                    hintText: '搜索站点和路径', prefixIcon: Icon(Icons.search)),
                onChanged: (text) => setState(() => _text = text))),
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              Expanded(
                  child: TextButton.icon(
                      icon: const Icon(Icons.tune),
                      label: Text(_goal.title),
                      onPressed: () async {
                        final goal = await chooseGoal(context, _goal);
                        if (mounted && goal != null) {
                          setState(() => _goal = goal);
                        }
                      })),
              TextButton(
                  onPressed: visible.isEmpty
                      ? null
                      : () => setState(() {
                            for (final row in visible) {
                              if (all) {
                                _selected.remove(row.key);
                              } else {
                                _selected[row.key] = row;
                              }
                            }
                          }),
                  child: Text(all ? '取消当前结果' : '选中结果 ${visible.length}')),
            ])),
        Expanded(
            child: ListView.builder(
                itemCount: visible.length,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemBuilder: (_, i) {
                  final row = visible[i];
                  return CheckboxListTile(
                    key: ValueKey(row.key),
                    value: _selected.containsKey(row.key),
                    title: Text(row.url.authority,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                        [
                          locationLabel(row.url),
                          if (widget.catalog.existing.contains(row.key))
                            '已订阅，可选新栏目'
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    onChanged: (value) => setState(() {
                      if (value == true) {
                        _selected[row.key] = row;
                      } else {
                        _selected.remove(row.key);
                      }
                    }),
                  );
                })),
      ])),
      bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                      selected == 0 || direct
                          ? '读栏目只访问勾选的入口。直接预览还会读取作品页，保存前可以再选。'
                          : '包含已订阅的入口，可继续读取里面的栏目。',
                      style: const TextStyle(color: muted)),
                  const SizedBox(height: 6),
                  FilledButton(
                      onPressed: selected == 0 ? null : () => _open(true),
                      child: Text('读取 $selected 个入口的栏目')),
                  if (direct)
                    TextButton(
                        onPressed: () => _open(false),
                        child: const Text('直接预览勾选的链接')),
                ]),
          )),
    );
  }
}

class _MenuPicker extends StatefulWidget {
  final _SourcePicker intake;
  final List<MenuItem> checked;
  final ReadingGoal goal;
  const _MenuPicker(this.intake, this.checked, this.goal);
  @override
  State<_MenuPicker> createState() => _MenuPickerState();
}

class _MenuPickerState extends State<_MenuPicker> with WidgetsBindingObserver {
  final _search = ListSearch<MenuItem>(allWords: true);
  final _chosen = <String, MenuItem>{};
  final _draft = BatchDraft();
  String _query = '';
  bool _selectedOnly = false;
  bool _status = false;
  bool _leaving = false;
  late final _survey = MenuSurvey(
      widget.checked.map((item) => item.url), _update,
      read: widget.intake.read == readPage ? null : widget.intake.read);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_survey.start());
  }

  void _update() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_survey.running &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden)) {
      setState(_survey.stop);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _survey.stop();
    super.dispose();
  }

  Future<void> _review() async {
    if (_leaving || _chosen.isEmpty) return;
    _leaving = true;
    FocusScope.of(context).unfocus();
    setState(_survey.stop);
    try {
      final saved = await widget.intake.review({
        for (final row in _chosen.values)
          row.url.toString(): row.entrance && row.title == row.url.host
              ? row.title
              : '${row.url.host} · ${row.title}',
      }, widget.goal, _draft);
      if (mounted && saved) Navigator.pop(context, true);
    } finally {
      _leaving = false;
    }
  }

  Future<void> _single(Uri url) async {
    if (_leaving) return;
    _leaving = true;
    FocusScope.of(context).unfocus();
    setState(_survey.stop);
    try {
      await widget.intake.catalog.visit(url, widget.goal);
    } finally {
      _leaving = false;
      if (mounted) {
        setState(() {
          _chosen.removeWhere(
              (key, _) => widget.intake.catalog.existing.contains(key));
        });
      }
    }
  }

  Widget _statusRow(int i) {
    final url = widget.checked[i].url;
    final failed = _survey.issue(url);
    return ListTile(
      leading: _survey.busy(url)
          ? const SizedBox.square(
              dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
          : Icon(
              failed == null
                  ? _survey.menu(url) == null
                      ? Icons.more_horiz
                      : Icons.done
                  : Icons.info_outline,
              color: failed == null ? muted : rose),
      title: Text(url.authority, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${locationLabel(url)}\n${_survey.description(url)}'),
      trailing: _survey.busy(url)
          ? null
          : TextButton(
              onPressed: () => _single(url),
              child: Text(
                  widget.intake.catalog.existing.contains(pageIdentity(url))
                      ? '查看'
                      : '单独添加')),
    );
  }

  Widget _option(MenuItem item) {
    final subscribed = widget.intake.catalog.existing.contains(item.key);
    return CheckboxListTile(
      key: ValueKey(item.key),
      title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
          [
            item.url.authority,
            if (item.entrance) '入口',
            locationLabel(item.url, short: true),
            if (subscribed) '已订阅'
          ].join(' · '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis),
      value: _chosen.containsKey(item.key),
      onChanged: subscribed
          ? null
          : (yes) => setState(() {
                if (yes == true) {
                  _chosen[item.key] = item;
                } else {
                  _chosen.remove(item.key);
                }
              }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final survey = _survey;
    final filtered = _search.filter(survey.rows, _query, (row) => row.search);
    final shown = _selectedOnly
        ? filtered.where((row) => _chosen.containsKey(row.key)).toList()
        : filtered;
    final details = _status || survey.rows.isEmpty;
    return Scaffold(
      appBar: AppBar(
          title: Text('选栏目 · ${survey.processed}/${survey.entries.length}'),
          actions: [
            if (survey.running)
              TextButton(
                  onPressed: () => setState(survey.stop),
                  child: const Text('暂停'))
            else if (!survey.full && !survey.complete)
              TextButton(
                  onPressed: () => survey.start(), child: const Text('继续'))
            else if (!survey.full && survey.canRetry)
              TextButton(
                  onPressed: () => survey.start(retry: true),
                  child: const Text('重试暂时失败项')),
          ]),
      body: SafeArea(
          child: Column(children: [
        if (survey.running)
          LinearProgressIndicator(
              value: survey.processed / survey.entries.length),
        Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
            child: Row(children: [
              Expanded(
                  child: Text(
                      '${survey.rows.length} 个入口和栏目'
                      '${survey.failures > 0 ? " · ${survey.failures} 项未读" : ""}',
                      style: const TextStyle(color: muted))),
              if (survey.rows.isNotEmpty)
                TextButton(
                    onPressed: () => setState(() => _status = !_status),
                    child: Text(_status
                        ? '返回勾选'
                        : survey.hasProblems
                            ? '处理未读项'
                            : '各站进度')),
            ])),
        if (survey.full)
          const Padding(
              padding: EdgeInsets.all(12),
              child: Text('本批栏目过多，暂时只列出部分内容。可返回缩小范围。',
                  style: TextStyle(color: rose))),
        if (!details)
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextFormField(
                  initialValue: _query,
                  onChanged: (text) => setState(() => _query = text),
                  decoration: InputDecoration(
                      hintText: '搜索站点或栏目',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: FilterChip(
                          label: const Text('只看已选'),
                          selected: _selectedOnly,
                          onSelected: (value) =>
                              setState(() => _selectedOnly = value))))),
        if (!details && shown.isEmpty)
          const Expanded(child: Center(child: Text('没有匹配的栏目')))
        else
          Expanded(
              child: ListView.builder(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: details ? widget.checked.length : shown.length,
                  itemBuilder: (_, i) =>
                      details ? _statusRow(i) : _option(shown[i]))),
      ])),
      bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton(
                  onPressed: _chosen.isEmpty ? null : _review,
                  child: Text('预览已选 ${_chosen.length} 项')))),
    );
  }
}
