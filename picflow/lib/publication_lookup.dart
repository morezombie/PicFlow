part of 'gallery.dart';

mixin _LookupState<T extends StatefulWidget> on State<T> {
  ReadSession get owner;
  FeedSequence get directory;
  bool get chapterNames;
  late final _index = PublicationSearch<Entry>(chapters: chapterNames);
  late final AppLifecycleListener _lifecycle;
  bool _bound = false;
  @override
  void initState() {
    super.initState();
    owner.addListener(_changed);
    _lifecycle = AppLifecycleListener(onHide: leave);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (_bound || route == null) return;
    _bound = true;
    route.popped.then((_) => leave());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  String query = '';
  DirectoryScan? _scan;
  String? _feedback;
  bool get searching => _scan != null;
  List<int>? get rows =>
      _index.indices(directory.entries, query, (e) => e.searchTitle);
  int get hitCount => rows?.length ?? directory.length;

  void edit(String value) {
    final key = value.toLowerCase().trim();
    if (key == query) return;
    _scan?.stop();
    setState(() {
      _feedback = null;
      query = key;
    });
  }

  Future<void> _find() async {
    if (searching || !DirectoryScan.canStart(owner, directory)) return;
    FocusScope.of(context).unfocus();
    final task = DirectoryScan(owner, directory);
    final original = query;
    setState(() {
      _scan = task;
      _feedback = null;
    });
    final status = await task.find(
      single: query.isEmpty,
      hits: () => hitCount,
    );
    if (!mounted || task != _scan) return;
    setState(() {
      _scan = null;
      if (original == query) _feedback = status;
    });
  }

  Widget searchFooter({VoidCallback? manual}) {
    final scan = _scan;
    final more = DirectoryScan.canStart(owner, directory);
    final info = scan != null
        ? '已查 ${scan.pages} 页'
        : _feedback ??
            (owner.moreFailed
                ? '下一页读取中断'
                : (more ? null : directory.stop?.label)) ??
            '$hitCount 项匹配 · 已读 ${directory.pagesRead} 页';
    return SafeArea(
        top: false,
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Row(children: [
              Expanded(
                  child: Text(info,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: muted, fontSize: 13))),
              if (scan != null)
                TextButton(onPressed: scan.stop, child: const Text('停止查找'))
              else if (more)
                TextButton(
                    onPressed: _find,
                    child: Text(query.isEmpty
                        ? '加载下一页'
                        : '再查最多 ${DirectoryScan.maxPages} 页'))
              else if (manual != null && !owner.busy && directory.next != null)
                TextButton(onPressed: manual, child: const Text('继续加载目录')),
            ])));
  }

  void leave() => _scan?.stop();

  @override
  void dispose() {
    leave();
    owner.removeListener(_changed);
    _lifecycle.dispose();
    super.dispose();
  }
}
