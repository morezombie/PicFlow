part of 'read_session.dart';

/// One explicit request against the current directory. It owns its network
/// ticket, never opens a browser and never follows a guessed page number.
class DirectoryScan {
  final ReadSession session;
  final FeedSequence source;
  final Cancellation _stop = Cancellation();
  final int _start;
  int get pages => source.pagesRead - _start;
  bool get cancelled => _stop.cancelled;
  bool _expired = false;
  static const maxPages = 4;
  DirectoryScan(this.session, this.source) : _start = source.pagesRead;

  void stop() => _stop.cancel();

  static bool canStart(ReadSession session, FeedSequence source) =>
      !session._closed &&
      identical(session.feed, source) &&
      !session.busy &&
      !session.moreFailed &&
      !source.usedStale &&
      !session.plan.turnPage.needsVisiblePage &&
      source.next != null &&
      (source.automatic || source.stop == StopReason.filtered);

  Future<String> find({
    required bool single,
    required int Function() hits,
  }) async {
    if (cancelled || !canStart(session, source)) return '目录已变化，请返回目录';
    final before = hits();
    final task = session._begin(source.next!, ReadingPhase.paging);
    final detach = _stop.listen(task.cancel.cancel);
    final timer = Timer(const Duration(seconds: 12), () {
      _expired = true;
      stop();
    });
    try {
      while (pages < (single ? 1 : maxPages)) {
        task.cancel.check();
        if (!identical(source, session.feed)) return '目录已切换';
        final result = await session._advance(task.cancel);
        task.cancel.check();
        session._progress();
        if (result.page.stale) {
          session.report?.call(
              ReadReport.now(Evidence.stale, depth: session.plan.cursor));
          return '显示缓存，已暂停查找';
        }
        if (result.page.notes.contains(Advisory.changed)) {
          return '页面版式有变化，已暂停查找';
        }
        if (hits() > before) return '新增 ${hits() - before} 项';
        if (source.next == null ||
            !source.automatic && source.stop != StopReason.filtered) {
          return source.stop?.label ?? '已读完目录';
        }
      }
      return single ? '这一页没有新内容' : '后 $pages 页没有匹配项';
    } on Abandoned {
      return _expired ? '查找超时，已保留读取的内容' : '已停止';
    } catch (error) {
      if (task.cancel.cancelled) return '已停止';
      session._error = error;
      session._moreFailed = true;
      return '读取中断，返回目录可处理';
    } finally {
      timer.cancel();
      detach();
      session._finish(task);
    }
  }
}
