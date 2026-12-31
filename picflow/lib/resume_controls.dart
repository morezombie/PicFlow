part of 'gallery.dart';

extension _ResumeControls on _GalleryState {
  Future<void> _lookForPlace({bool inline = false}) async {
    if (!mounted || _busy || _editing) return;
    final list = _feed;
    final result = await _session.locate();
    if (!mounted ||
        !identical(list, _feed) ||
        ModalRoute.of(context)?.isCurrent != true) return;
    if (result == ResumeOutcome.found) {
      final index = _session.resumeIndex;
      if (index < 0 || inline) return;
      await _open(index, continueChapter: true);
    } else if (result != ResumeOutcome.cancelled) {
      final message = switch (result) {
        ResumeOutcome.error =>
          subscriptionIssue(_problem ?? const FormatException(), '后续页'),
        ResumeOutcome.paused => '已保留 ${list.length} 项。还没找到上次读的位置，可继续查找。',
        _ => '已加载的内容里没有上次阅读的项目，可手动选择。'
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Widget _findPlaceTile({bool inline = false}) {
    final searching = _session.locating;
    final hint = _session.place?.hint;
    return ListTile(
      leading: searching
          ? const SizedBox.square(
              dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.history, color: mint),
      title: Text(searching
          ? '正在查找上次阅读的位置'
          : hint == null
              ? '查找阅读位置'
              : '找回上次读到的第 ${hint + 1} 项'),
      subtitle: Text(searching
          ? '已读取 ${_feed.pagesRead} 页 · ${_feed.length} 项'
          : '沿网站的下一页查找，只打开同一项'),
      trailing: searching
          ? TextButton(
              onPressed: _session.stopLocating, child: const Text('停止'))
          : const Icon(Icons.arrow_forward),
      onTap: _busy ? null : () => _lookForPlace(inline: inline),
    );
  }

  Widget _pendingPosition() => Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Center(
          child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
        _findPlaceTile(inline: true),
        if (!_busy)
          TextButton(onPressed: _startAtBeginning, child: const Text('从头开始')),
        if (_moreFailed && !_busy)
          TextButton(onPressed: _details, child: const Text('查看读取详情')),
      ]))));
}
