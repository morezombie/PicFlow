part of 'gallery.dart';

class CollectionScreen extends StatefulWidget {
  final Mark mark;
  const CollectionScreen(this.mark, {super.key});
  @override
  State<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends State<CollectionScreen> {
  String query = '';
  bool searching = false;
  Kind? filter;
  final _search = ListSearch<Saved>(allWords: true);
  List<Saved>? _last;
  final _kinds = <Kind, List<Saved>>{};
  List<Saved> _items(List<Saved> all) {
    if (!identical(all, _last)) {
      _kinds.clear();
      _last = all;
    }
    final kind = filter;
    final base = kind == null
        ? all
        : _kinds.putIfAbsent(
            kind,
            () => all
                .where((row) => row.item.kind == kind)
                .toList(growable: false));
    return _search.filter(
        base, query, (saved) => '${saved.item.searchTitle} ${saved.page.host}');
  }

  String label(Kind kind) => switch (kind) {
        Kind.album => '相册',
        Kind.image => '图片',
        Kind.video => '视频'
      };

  Future<void> _openWork(Saved work) async {
    var expected = work.plan!;
    await openPage(
        context,
        Gallery(work.item.url, work.item.label,
            detail: true,
            plan: expected,
            album: work,
            savedCopy: true, repair: (updated) async {
          await library.reviseWork(work, expected, updated);
          expected = updated;
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('仅更新了这件作品的收藏和点赞读法')));
          }
        }));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(
          title: searching
              ? TextField(
                  autofocus: true,
                  decoration:
                      const InputDecoration(hintText: '搜索标题或域名', isDense: true),
                  onChanged: (value) =>
                      setState(() => query = value.trim().toLowerCase()),
                )
              : Text('我的${markName(widget.mark)}'),
          actions: [
            IconButton(
                tooltip: searching ? '关闭搜索' : '搜索',
                onPressed: () => setState(() {
                      searching = !searching;
                      query = '';
                    }),
                icon: Icon(searching ? Icons.close : Icons.search))
          ]),
      body: SafeArea(
          child: ListenableBuilder(
              listenable: library,
              builder: (context, _) {
                final all = library.entries(widget.mark);
                if (all.isEmpty) {
                  return Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(
                        widget.mark == Mark.saved
                            ? Icons.bookmark_border_rounded
                            : Icons.favorite_border_rounded,
                        size: 52,
                        color: muted),
                    const SizedBox(height: 16),
                    Text('还没有${markName(widget.mark)}',
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 18)),
                    const SizedBox(height: 8),
                    const Text('长按封面或打开大图即可添加', style: TextStyle(color: muted))
                  ]));
                }
                final list = _items(all);
                return Column(children: [
                  SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(children: [
                        for (final kind in [null, ...Kind.values])
                          Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                  label: Text(kind == null
                                      ? '全部 ${all.length}'
                                      : label(kind)),
                                  showCheckmark: false,
                                  selected: kind == filter,
                                  onSelected: (_) =>
                                      setState(() => filter = kind)))
                      ])),
                  Expanded(
                      child: list.isEmpty
                          ? const Center(
                              child: Text('没有匹配的内容',
                                  style: TextStyle(color: muted)))
                          : ListView.builder(
                              key: ValueKey((filter, query)),
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              itemCount: list.length,
                              itemBuilder: (context, i) {
                                final saved = list[i], item = saved.item;
                                return ListTile(
                                    key: ValueKey(item.url),
                                    contentPadding: const EdgeInsets.symmetric(
                                        vertical: 6, horizontal: 14),
                                    leading: SizedBox.square(
                                        dimension: 54,
                                        child: ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            child: saved.original
                                                ? const ColoredBox(
                                                    color: panel,
                                                    child: Icon(Icons.public,
                                                        color: mint))
                                                : item.kind == Kind.video &&
                                                        item.cover == item.url
                                                    ? const ColoredBox(
                                                        color: panel,
                                                        child: Icon(
                                                            Icons
                                                                .play_circle_outline,
                                                            color: mint))
                                                    : _cover(saved))),
                                    title: Text(item.label,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis),
                                    subtitle: Text(
                                        '${label(item.kind)} · ${saved.page.host}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis),
                                    trailing: MarkButtons(saved),
                                    onTap: () {
                                      if (saved.original ||
                                          item.kind == Kind.album &&
                                              saved.plan == null) {
                                        browseSite(saved.page,
                                                target: item.url,
                                                allowSubscription: false)
                                            .catchError((Object error) {
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(SnackBar(
                                                    content: Text(
                                                        error.toString())));
                                          }
                                          return null;
                                        });
                                      } else if (item.kind == Kind.album) {
                                        _openWork(saved);
                                      } else if (item.kind == Kind.video) {
                                        openPage(
                                            context,
                                            Playback(item, saved.page,
                                                plan: saved.plan));
                                      } else {
                                        openPage(
                                            context,
                                            Reader([item], 0, saved.page,
                                                panelPlan: saved.plan));
                                      }
                                    });
                              }))
                ]);
              })));
}
