part of 'editor.dart';

class _ExampleSheet extends StatefulWidget {
  final Journey route;
  const _ExampleSheet(this.route);
  @override
  State<_ExampleSheet> createState() => _ExampleSheetState();
}

class _ExampleSheetState extends State<_ExampleSheet> {
  final input = TextEditingController();
  List<ExampleMatch> matches = const [];
  String? message;
  Cancellation? _job;

  @override
  void dispose() {
    _job?.cancel();
    input.dispose();
    super.dispose();
  }

  void _reset() {
    _job?.cancel();
    setState(() {
      _job = null;
      matches = const [];
      message = null;
    });
  }

  Future<void> _paste() async {
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      final url = subscriptionUrl(clip?.text ?? '');
      if (url == null) {
        setState(() => message = '请先复制一件作品、图片或视频的完整链接。');
        return;
      }
      input.text = url.toString();
      await _locate();
    } on PlatformException {
      if (mounted) setState(() => message = '请长按输入框粘贴。');
    }
  }

  Future<void> _locate() async {
    FocusScope.of(context).unfocus();
    _reset();
    final url = subscriptionUrl(input.text);
    if (url == null) {
      setState(() => message = '请填写一个完整的 HTTPS 链接。');
      return;
    }
    final job = Cancellation();
    setState(() => _job = job);
    try {
      final found = await findExample(widget.route, url, cancel: job);
      if (!mounted || job.cancelled) return;
      matches = found;
      if (matches.isEmpty) {
        message =
            '在已打开的 ${widget.route.prefix.length + 1} 层里没找到这个链接。可回到包含它的目录，或在原网页直接点选。';
      }
    } on Abandoned {
      return;
    } catch (_) {
      if (mounted && !job.cancelled) message = '无法定位样例，可以在页面中手选。';
    } finally {
      if (mounted && _job == job) setState(() => _job = null);
    }
  }

  Widget _row(ExampleMatch match) {
    final step = widget.route.at(match.depth);
    final page = step.page.source;
    final node = page.nodes[match.id];
    final item = node.entry;
    return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: SampleThumb(item, page.url, size: 50),
        title: Text(item.label, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
            '第 ${match.depth + 1} 层 · ${areaName(node.area)} · ${kindName(item.kind)}${match.alternative ? " · 同一媒体的另一版本" : ""}'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.pop(context, match));
  }

  @override
  Widget build(BuildContext context) => Padding(
      padding: EdgeInsets.fromLTRB(
          18, 4, 18, MediaQuery.viewInsetsOf(context).bottom + 12),
      child: FractionallySizedBox(
          heightFactor: .78,
          child: ListView.builder(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              itemCount: matches.length + 1,
              itemBuilder: (_, i) {
                if (i != 0) return _row(matches[i - 1]);
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('用链接举例',
                          style: TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      const Text('粘贴你想看的作品链接。只在已读页面中查找位置，选中后可以再排除不想看的内容。',
                          style: TextStyle(color: muted)),
                      const SizedBox(height: 12),
                      TextField(
                          controller: input,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.search,
                          onChanged: (_) => _reset(),
                          onSubmitted: (_) => _locate(),
                          decoration: InputDecoration(
                              hintText: '作品或媒体链接',
                              suffixIcon: TextButton(
                                  onPressed: _paste, child: const Text('粘贴')))),
                      const SizedBox(height: 10),
                      SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                              onPressed: _job != null ? null : _locate,
                              child: Text(_job != null ? '正在定位…' : '查找样例'))),
                      const SizedBox(height: 10),
                      if (message != null)
                        Text(message!, style: const TextStyle(color: muted)),
                      if (matches.isNotEmpty)
                        const Text('选一个位置作为「想要」的样例',
                            style: TextStyle(color: mint)),
                    ]);
              })));
}
