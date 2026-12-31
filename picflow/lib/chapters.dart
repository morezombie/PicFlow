part of 'gallery.dart';

/// One route for a whole chapter list. Changing chapters disposes the old
/// view and its pending image requests, without growing the Navigator stack.
class _ChapterHost extends StatefulWidget {
  final ReadSession session;
  final FeedSequence feed;
  final int start;
  final Future<void> Function() extend;
  final Widget Function(int index, VoidCallback switcher, ChapterLink? next)
      chapter;
  const _ChapterHost(
      this.session, this.feed, this.start, this.extend, this.chapter);
  @override
  State<_ChapterHost> createState() => _ChapterHostState();
}

class _ChapterHostState extends State<_ChapterHost> {
  late int current = widget.start;
  late final order = ChapterOrder(widget.feed.entries);
  bool reversed = false;
  Future<void> _choose() async {
    final choice = await showModalBottomSheet<int>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _ChapterPicker(widget.session, widget.feed, current,
            widget.extend, order, reversed, (value) => reversed = value));
    if (mounted) {
      setState(() {
        if (choice != null) current = choice;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final index = current;
    final target = order.next(index);
    final ChapterLink? link = target == null
        ? null
        : (
            title: widget.feed.entries[target].label,
            open: () {
              if (!mounted ||
                  current != index ||
                  order.next(index) != target ||
                  ModalRoute.of(context)?.isCurrent != true) return;
              setState(() => current = target);
            }
          );
    return KeyedSubtree(
        key: ValueKey(widget.feed.entries[index].url),
        child: widget.chapter(index, _choose, link));
  }
}

class _ChapterPicker extends StatefulWidget {
  final ReadSession session;
  final FeedSequence feed;
  final int index;
  final Future<void> Function() extend;
  final ChapterOrder order;
  final bool reversed;
  final ValueChanged<bool> onReverse;
  const _ChapterPicker(this.session, this.feed, this.index, this.extend,
      this.order, this.reversed, this.onReverse);
  @override
  State<_ChapterPicker> createState() => _ChapterPickerState();
}

class _ChapterPickerState extends State<_ChapterPicker>
    with _LookupState<_ChapterPicker> {
  @override
  ReadSession get owner => widget.session;
  @override
  FeedSequence get directory => widget.feed;
  @override
  bool get chapterNames => true;
  late bool reversed = widget.reversed;
  bool loading = false;
  String? note;
  final _scroll = ScrollController(keepScrollOffset: false);
  final _text = TextEditingController();
  double _rowHeight = 72;

  @override
  void initState() {
    super.initState();
    _locate();
  }

  void _locate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || query.isNotEmpty) return;
      final row = reversed ? directory.length - 1 - widget.index : widget.index;
      final viewport = _scroll.position;
      final centered = (row + .5) * _rowHeight - viewport.viewportDimension / 2;
      _scroll.jumpTo(centered.clamp(0.0, viewport.maxScrollExtent).toDouble());
    });
  }

  void _current() {
    FocusScope.of(context).unfocus();
    _text.clear();
    edit('');
    _locate();
  }

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _more() async {
    if (loading || widget.feed.next == null) return;
    final before = widget.feed.length;
    setState(() {
      loading = true;
      note = null;
    });
    try {
      await widget.extend();
    } finally {
      if (mounted) {
        setState(() {
          loading = false;
          if (widget.feed.length == before) {
            note = '没有追加章节。可返回目录重选范围或重试。';
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final available = MediaQuery.sizeOf(context).height - keyboard;
    _rowHeight = 28 + MediaQuery.textScalerOf(context).scale(16) * 3;
    final compact = available < 460 || keyboard > 0;
    final entries = widget.feed.entries;
    final current = widget.index;
    final hits = rows;
    final count = hits?.length ?? entries.length;
    final previous = widget.order.next(current, previous: true);
    final next = widget.order.next(current);
    final direction = widget.order.direction(current) ?? (reversed ? -1 : 1);
    Widget neighbor(int i, String label) => Expanded(
            child: OutlinedButton(
          onPressed: i < 0 || i >= entries.length || loading
              ? null
              : () => Navigator.pop(context, i),
          child: Text(
              i < 0 || i >= entries.length
                  ? label
                  : '$label · ${entries[i].label}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis),
        ));
    return SafeArea(
        child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
          heightFactor: compact ? .98 : .83,
          child: Column(children: [
            if (!compact) ...[
              ListTile(
                onTap: _current,
                leading: const Icon(Icons.my_location_outlined),
                title: Text(entries[current].label,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                    '${reversed ? "反向显示" : "网站顺序"} · 点此定位第 ${current + 1} 项'),
                trailing: IconButton(
                    tooltip: reversed ? '恢复网站顺序' : '反向显示章节',
                    onPressed: loading
                        ? null
                        : () {
                            if (_scroll.hasClients) _scroll.jumpTo(0);
                            setState(() => reversed = !reversed);
                            widget.onReverse(reversed);
                            _locate();
                          },
                    icon: Icon(Icons.swap_vert, color: reversed ? mint : null)),
              ),
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(children: [
                    neighbor(previous ?? current - direction,
                        previous == null ? '相邻项' : '上一章'),
                    const SizedBox(width: 8),
                    neighbor(next ?? current + direction,
                        next == null ? '相邻项' : '下一章'),
                  ])),
            ],
            Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: 12, vertical: compact ? 2 : 12),
                child: TextField(
                  controller: _text,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                      isDense: compact,
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: compact
                          ? IconButton(
                              tooltip: '定位当前章节',
                              icon: const Icon(Icons.my_location_outlined),
                              onPressed: _current)
                          : null,
                      hintText: '查 ${entries.length} 章 · 标题或 #12'),
                  onChanged: (text) {
                    if (_scroll.hasClients) _scroll.jumpTo(0);
                    edit(text);
                  },
                )),
            Expanded(
                child: ListView.builder(
                    controller: _scroll,
                    itemExtent: _rowHeight,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: count,
                    itemBuilder: (_, n) {
                      final pos = reversed ? count - 1 - n : n;
                      final i = hits?[pos] ?? pos;
                      final item = entries[i];
                      return ListTile(
                        selected: i == current,
                        enabled: !loading,
                        leading: Icon(
                            i == current
                                ? Icons.menu_book
                                : library.seen(item)
                                    ? Icons.check_circle_outline
                                    : Icons.circle_outlined,
                            size: 18),
                        title: Text(item.label,
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                        onTap: () => Navigator.pop(context, i),
                      );
                    })),
            if (count == 0 && available > 240) const Text('已加载目录里没有匹配项'),
            if (note != null && !compact)
              Text(note!, style: const TextStyle(color: muted)),
            if (loading)
              const LinearProgressIndicator()
            else
              searchFooter(manual: _more),
          ])),
    ));
  }
}
