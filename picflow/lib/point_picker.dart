part of 'editor.dart';

class _PointPicker extends StatefulWidget {
  final Journey route;
  final ReadingGoal goal;
  final VoidCallback back, advanced;
  final void Function(Proposal, Entry) select;

  const _PointPicker(
      {super.key,
      required this.route,
      required this.goal,
      required this.back,
      required this.advanced,
      required this.select});
  @override
  State<_PointPicker> createState() => _PointPickerState();
}

class _PointPickerState extends State<_PointPicker> {
  late final selection = PointSelection(widget.route.page, widget.goal,
      inside: widget.route.prefix.isNotEmpty);
  late Kind kind = selection.initial;
  Coach? _coach;
  bool busy = false;
  String query = '';
  bool searching = false;
  bool relatedOnly = false, skipGifs = false;

  void _queryChanged(String text) {
    final value = text.trim();
    setState(() {
      query = value;
      if (value.isNotEmpty) relatedOnly = false;
      if (value.contains('://')) {
        kind = selection.tabForLink(kind, value);
        if (skipGifs &&
            kind == Kind.image &&
            selection.search(kind, value).any((n) => n.has('hint:gif'))) {
          skipGifs = false;
        }
      }
    });
  }

  final search = TextEditingController();

  @override
  void dispose() {
    _coach?.close();
    search.dispose();
    super.dispose();
  }

  Future<void> _choose(Occurrence node) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      var group = selection.match(node);
      if (group == null) {
        final source = selection.page.source;
        final coach = _coach ??= Coach(source);
        final guide =
            await coach.ask(Lesson(source, wanted: [node.id]), narrow: false);
        if (!mounted) return;
        group = guide.proposal;
      }
      if (skipGifs && kind == Kind.image) {
        group = group.withoutGifs(selection.page.source);
      }
      final entry =
          group.items.where((item) => item.url == node.entry.url).firstOrNull;
      if (entry == null) throw const FormatException('没能定位这一项，请换一个示例');
      widget.select(group, entry);
    } on Abandoned {
      return;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text(e is FormatException ? e.message : '未找到同类内容，请换一个示例')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String label(Kind k) =>
      switch (k) { Kind.album => '作品', Kind.image => '图片', Kind.video => '视频' };

  void _back() {
    if (searching) {
      search.clear();
      setState(() {
        query = '';
        searching = false;
      });
    } else {
      widget.back();
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = selection.page.source;
    final rows = selection.rows[kind] ?? const <Occurrence>[];
    final matches = selection.search(kind, query);
    final shown = kind == Kind.album && relatedOnly
        ? matches.where(PointSelection.secondary).toList()
        : kind == Kind.image && skipGifs
            ? matches.where((n) => !n.has('hint:gif')).toList()
            : matches;
    final uniqueLink = shown.length == 1 && query.contains('://');
    final related = kind == Kind.album &&
        selection.recommendations > 0 &&
        selection.recommendations < rows.length;
    final motion = kind == Kind.image &&
        selection.gifs > 0 &&
        selection.gifs < rows.length;
    final title = switch (kind) {
      Kind.album => widget.route.prefix.isEmpty ? '点一篇想看的作品' : '点一篇作品或章节',
      Kind.image => '点一张正文图',
      Kind.video => '点一个想看的视频',
    };
    final parent = widget.route.prefix.lastOrNull;
    final empty = selection.rows.isEmpty;
    return PopScope(
        canPop: !searching && parent == null,
        onPopInvoked: (popped) {
          if (!popped) _back();
        },
        child: Scaffold(
            appBar: AppBar(
                leading: BackButton(onPressed: _back),
                title: searching
                    ? TextField(
                        controller: search,
                        autofocus: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                            hintText: '搜标题或粘贴链接',
                            suffixIcon: query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清空搜索',
                                    onPressed: () {
                                      search.clear();
                                      setState(() => query = '');
                                    },
                                    icon: const Icon(Icons.clear))),
                        onChanged: _queryChanged,
                      )
                    : Text(source.url.host),
                actions: [
                  if (!searching && !empty)
                    IconButton(
                        tooltip: '查找',
                        icon: const Icon(Icons.search),
                        onPressed: () => setState(() => searching = true)),
                  IconButton(
                      tooltip: '高级调整',
                      icon: const Icon(Icons.tune),
                      onPressed: busy ? null : widget.advanced),
                ]),
            body: SafeArea(
                child: Center(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: CustomScrollView(
                            key: PageStorageKey((
                              source.url,
                              kind,
                              query.isNotEmpty,
                              relatedOnly,
                              skipGifs
                            )),
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            slivers: [
                              SliverPadding(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 8, 16, 12),
                                  sliver: SliverToBoxAdapter(
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                        if (parent != null)
                                          Text(
                                              '已找到同类${parent.stage.label} · 本页 ${parent.group.items.length} 项',
                                              style: const TextStyle(
                                                  color: mint,
                                                  fontWeight: FontWeight.w600)),
                                        const SizedBox(height: 6),
                                        Text(empty ? '这页未找到可选内容' : title,
                                            style: const TextStyle(
                                                fontSize: 23,
                                                fontWeight: FontWeight.w700)),
                                        const SizedBox(height: 6),
                                        Text(
                                            empty
                                                ? '点右上角高级调整，可尝试在原网页上选择。'
                                                : query.isNotEmpty
                                                    ? '本页匹配 ${shown.length} 项，共 ${rows.length} 项'
                                                    : kind == Kind.album
                                                        ? '点作品进入下一层，也可以搜索标题或粘贴链接。'
                                                        : kind == Kind.image
                                                            ? '选正文中的一张，预览整组图片。请跳过封面和广告。'
                                                            : '选一个示例，确认预览后再订阅。',
                                            style:
                                                const TextStyle(color: muted)),
                                        if (selection.rows.length > 1)
                                          Wrap(spacing: 8, children: [
                                            for (final k in selection.rows.keys)
                                              ChoiceChip(
                                                  showCheckmark: false,
                                                  label: Text(label(k)),
                                                  selected: k == kind,
                                                  onSelected: busy
                                                      ? null
                                                      : (_) => setState(() {
                                                            kind = k;
                                                            search.clear();
                                                            query = '';
                                                          })),
                                          ]),
                                        if (related && query.isEmpty)
                                          FilterChip(
                                              selected: relatedOnly,
                                              label: Text(
                                                  '只看侧栏和推荐 · ${selection.recommendations}'),
                                              onSelected: busy
                                                  ? null
                                                  : (v) => setState(
                                                      () => relatedOnly = v)),
                                        if (motion)
                                          FilterChip(
                                              selected: skipGifs,
                                              label: Text(
                                                  '订阅时跳过 GIF · ${selection.gifs} 张'),
                                              onSelected: busy
                                                  ? null
                                                  : (v) => setState(
                                                      () => skipGifs = v)),
                                        if (uniqueLink &&
                                            kind == Kind.image &&
                                            shown.single.entry.url !=
                                                Uri.tryParse(query))
                                          const Text('已匹配网页中的图片，点下方图片确认。',
                                              style: TextStyle(color: mint)),
                                        if (busy)
                                          const LinearProgressIndicator(),
                                        if (!empty && shown.isEmpty)
                                          const Text(
                                              '这页没有匹配项。请确认作品在当前页，或改用标题中的几个字。'),
                                      ]))),
                              if (kind == Kind.image)
                                SliverPadding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12),
                                    sliver: SliverGrid.builder(
                                        gridDelegate:
                                            const SliverGridDelegateWithMaxCrossAxisExtent(
                                                maxCrossAxisExtent: 164,
                                                mainAxisSpacing: 6,
                                                crossAxisSpacing: 6,
                                                childAspectRatio: .8),
                                        itemCount: shown.length,
                                        itemBuilder: (context, i) {
                                          final node = shown[i];
                                          return Semantics(
                                              button: true,
                                              label: '选择图片 ${i + 1}',
                                              child: InkWell(
                                                  key: ValueKey(node.entry.url),
                                                  onTap: () => _choose(node),
                                                  child: ClipRRect(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              10),
                                                      child: IgnorePointer(
                                                          child: CoverArt(
                                                              node.entry,
                                                              source.url)))));
                                        }))
                              else
                                SliverList.builder(
                                    itemCount: shown.length,
                                    itemBuilder: (context, i) {
                                      final node = shown[i];
                                      return ListTile(
                                          key: ValueKey(node.entry.url),
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                  horizontal: 16, vertical: 5),
                                          leading: IgnorePointer(
                                              child: SampleThumb(
                                                  node.entry, source.url,
                                                  size: 56)),
                                          subtitle: kind == Kind.album &&
                                                  PointSelection.secondary(node)
                                              ? const Text('侧栏与推荐',
                                                  style: TextStyle(color: mint))
                                              : node.entry.label == '作品' ||
                                                      node.entry.label == '视频'
                                                  ? Text(
                                                      locationLabel(node.entry.url,
                                                          short: true),
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis)
                                                  : null,
                                          title: Text(node.entry.label,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis),
                                          trailing: const Icon(
                                              Icons.chevron_right,
                                              color: muted),
                                          onTap: () => _choose(node));
                                    }),
                              const SliverToBoxAdapter(
                                  child: SizedBox(height: 20)),
                            ]))))));
  }
}
