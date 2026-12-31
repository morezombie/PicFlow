part of 'editor.dart';

class _ParentPicker extends StatefulWidget {
  final Journey child;
  final ReadSource read;
  const _ParentPicker(this.child, this.read);

  @override
  State<_ParentPicker> createState() => _ParentPickerState();
}

class _ParentPickerState extends State<_ParentPicker> {
  final _address = TextEditingController();
  final _scroll = ScrollController();
  late final _lookup = ParentLookup(widget.child,
      reader: widget.read == readPage ? null : widget.read);
  Source get _entry =>
      widget.child.prefix.firstOrNull?.page.source ?? widget.child.page.source;
  late final _options = _suggestions();
  Cancellation? _load;
  ParentResult? _result;
  String? _error;

  List<ParentLink> _suggestions() {
    final result = <String, ParentLink>{};
    for (final ref in _entry.parents) {
      if (_lookup.eligible(ref.url)) result[sequenceIdentity(ref.url)] = ref;
    }
    for (final pair in _entry.sections.entries) {
      final uri = Uri.tryParse(pair.key);
      if (uri == null || !_lookup.eligible(uri)) continue;
      result.putIfAbsent(sequenceIdentity(uri),
          () => ParentLink(uri, pair.value, ParentRelation.category));
    }
    return result.values.toList(growable: false);
  }

  @override
  void dispose() {
    _load?.cancel();
    _address.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _cancel() {
    _load?.cancel();
    setState(() => _load = null);
  }

  Future<void> _open({Uri? target, bool more = false}) async {
    if (_load != null) return;
    final url = target ?? subscriptionUrl(_address.text);
    if (!more && (url == null || !_lookup.eligible(url))) {
      setState(() => _error = '请粘贴包含这件作品的同站栏目网址。');
      return;
    }
    FocusScope.of(context).unfocus();
    final signal = Cancellation();
    setState(() {
      _load = signal;
      _error = null;
    });
    try {
      final page =
          more ? await _lookup.more(signal) : await _lookup.start(url!, signal);
      if (!mounted || signal.cancelled) return;
      setState(() => _result = page);
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } on Abandoned {
      return;
    } catch (error) {
      if (mounted && !signal.cancelled) {
        setState(() => _error = error is FormatException
            ? error.message
            : subscriptionIssue(error, '栏目'));
      }
    } finally {
      if (mounted && identical(_load, signal)) setState(() => _load = null);
    }
  }

  void _choose(ParentResult result, ParentMatch match) {
    try {
      final updated = match.attach(result.page, widget.child);
      Navigator.pop(context, updated);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Widget _input() =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('从「${_entry.title}」找上一级',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text('选一个可能收录它的栏目。找到同一链接后，可以把这个栏目加在现有读法前面。'),
        const SizedBox(height: 16),
        TextField(
            controller: _address,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.go,
            keyboardType: TextInputType.url,
            onSubmitted: (_) => _open(),
            decoration: InputDecoration(
                labelText: '也可粘贴同站的栏目网址',
                suffixIcon: IconButton(
                    icon: const Icon(Icons.arrow_forward),
                    tooltip: '读取栏目',
                    onPressed: () => _open()))),
        const SizedBox(height: 12)
      ]);

  Widget _summary(ParentResult result) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(result.page.source.title,
            style: Theme.of(context).textTheme.titleLarge),
        Text(locationLabel(result.page.source.url),
            style: const TextStyle(color: muted)),
        const SizedBox(height: 12),
        Text(result.matches.isEmpty
            ? '第 ${result.number} 页未发现能选到该作品的范围。'
            : '在第 ${result.number} 页找到当前作品。选一组范围，以后从栏目首页开始阅读。'),
        if (result.matches.isEmpty && result.next != null)
          FilledButton.tonalIcon(
              onPressed: () => _open(more: true),
              icon: const Icon(Icons.arrow_forward),
              label: const Text('在下一页找')),
        TextButton(
            onPressed: () {
              setState(() {
                _result = null;
                _error = null;
              });
              if (_scroll.hasClients) _scroll.jumpTo(0);
            },
            child: const Text('换一个栏目'))
      ]);

  Widget _match(ParentResult result, ParentMatch match) {
    final group = match.group;
    return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(
            '首页 ${group.items.length} 项${group.stage.label} · ${group.reason}'),
        subtitle:
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(group.items.take(3).map((e) => e.label).join(' / '),
              maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 8),
          Wrap(spacing: 5, runSpacing: 5, children: [
            for (final entry in group.items.take(4))
              SampleThumb(entry, result.page.source.url, size: 48)
          ])
        ]),
        trailing: const Icon(Icons.add_circle_outline),
        onTap: () => _choose(result, match));
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final count = result?.matches.length ?? _options.length;
    return Scaffold(
        appBar: AppBar(title: const Text('订阅所在栏目')),
        body: SafeArea(
            child: Column(children: [
          if (_load != null) ...[
            const LinearProgressIndicator(),
            TextButton(onPressed: _cancel, child: const Text('停止读取'))
          ],
          if (_error case final message?)
            Padding(
                padding: const EdgeInsets.all(12),
                child: Text(message, style: const TextStyle(color: rose))),
          Expanded(
              child: AbsorbPointer(
                  absorbing: _load != null,
                  child: ListView.builder(
                      controller: _scroll,
                      itemCount: count + 1,
                      padding: const EdgeInsets.all(18),
                      itemBuilder: (_, index) {
                        if (index == 0) {
                          return result == null ? _input() : _summary(result);
                        }
                        if (result != null) {
                          return _match(result, result.matches[index - 1]);
                        }
                        final hint = _options[index - 1];
                        return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                                hint.title.isEmpty
                                    ? hint.relation.label
                                    : hint.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis),
                            subtitle: Text(
                                '${hint.relation.label} · ${locationLabel(hint.url, short: true)}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _open(target: hint.url));
                      })))
        ])));
  }
}
