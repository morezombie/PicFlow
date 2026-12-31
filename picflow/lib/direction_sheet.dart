part of 'gallery.dart';

/// A user can settle an ambiguous turn without reopening the editor. Offer
/// to persist a feature pattern only after a successful single-page append.
extension _DirectionSheet on _GalleryState {
  Future<void> _chooseDirection() async {
    final sequence = _feed;
    final options = sequence.directions;
    if (_busy || _editing || options == null) return;
    final before = _plan;
    final page = sequence.pagesRead;
    final count = sequence.length;
    final candidates = options.links.where(options.permits).toList()
      ..sort((a, b) => b.confidence.compareTo(a.confidence));
    if (candidates.isEmpty) return;
    final picked = await showModalBottomSheet<PageLink>(
        context: context,
        useSafeArea: true,
        builder: (ctx) => ListView.builder(
            shrinkWrap: true,
            itemCount: candidates.length + 1,
            itemBuilder: (_, index) {
              if (index == 0) {
                return ListTile(
                  title: const Text('从本页链接里选下一页'),
                  subtitle:
                      Text('当前 ${locationLabel(options.page)}\n本次选择只用于继续阅读。'),
                );
              }
              final item = candidates[index - 1];
              final seen = sequence.hasVisited(item.url);
              return ListTile(
                enabled: !seen,
                leading: Icon(seen ? Icons.history : Icons.arrow_forward),
                title: Text(seen ? '${item.label} · 已读过' : item.label,
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(locationLabel(item.url),
                    maxLines: 3, overflow: TextOverflow.ellipsis),
                onTap: seen ? null : () => Navigator.pop(ctx, item),
              );
            }));
    if (!mounted ||
        picked == null ||
        sequence != _feed ||
        _plan != before ||
        !_session.chooseDirection(options, picked)) return;
    final visible = _browserTurn;
    await _nextPage();
    if (!mounted ||
        _busy ||
        _editing ||
        _plan != before ||
        _feed != sequence ||
        _problem != null ||
        visible ||
        widget.repair == null ||
        sequence.length <= count ||
        sequence.pagesRead != page + 1 ||
        sequence.usedStale ||
        sequence.stop == StopReason.repeated ||
        sequence.stop == StopReason.changed) return;
    final turn = options.learn(picked);
    if (turn == null) return;
    final update =
        before.rememberTurn(turn, after: page == 1 ? null : options.form);
    if (update == null) return;
    final scope = before.sharedHere > 1
        ? '同层 ${before.sharedHere} 种读法'
        : page == 1
            ? '当前层'
            : '同格式后续页';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('新增 ${sequence.length - count} 项。让$scope记住翻页方向？'),
      action: SnackBarAction(
          label: '记住',
          onPressed: () {
            if (mounted && _feed == sequence && _plan == before) {
              unawaited(_rememberDirection(before, update));
            }
          }),
    ));
  }

  Future<void> _rememberDirection(ReadPlan before, ReadPlan update) async {
    final save = widget.repair;
    if (save == null || _editing || _busy) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('页面正在更新，本次翻页方向未保存。')));
      }
      return;
    }
    _changeView(() => _editing = true);
    try {
      await save(update);
      if (!mounted) return;
      _preview = null;
      _session.applyDirection(before, update);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已保存翻页方向')));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('未能保存翻页方向，已保留读取的内容。')));
      }
    } finally {
      if (mounted) _changeView(() => _editing = false);
    }
  }
}
