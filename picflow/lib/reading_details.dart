part of 'gallery.dart';

class _ReadingDetails extends StatelessWidget {
  final ReadPlan plan;
  final FeedSequence feed;
  final Object? problem;
  final bool repairable;
  const _ReadingDetails(this.plan, this.feed, this.problem,
      {required this.repairable});

  String _turn(Level level) => switch (level.turn.mode) {
        TurnMode.stop => '设置为仅此页',
        TurnMode.chosen => '按指定的翻页控件读取',
        TurnMode.infer => '自动判断后续页面'
      };

  @override
  Widget build(BuildContext context) {
    final error = problem;
    final counts = error is PageMismatch ? error.counts : feed.counts;
    final snapshot = error is PageMismatch ? error.inventory : feed.inventory;
    return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
        children: [
          Text('读取详情 · 第 ${plan.cursor + 1} 层',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
              '${plan.paths[plan.branch].display(plan.branch)} · ${plan.paths.length} 种已保存',
              style: const TextStyle(color: muted)),
          Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final (i, step) in plan.levels.indexed) ...[
                  if (i > 0)
                    const Icon(Icons.chevron_right, color: muted, size: 17),
                  Text(step.stage.label,
                      style: TextStyle(
                          color: i == plan.cursor ? mint : muted,
                          fontWeight: i == plan.cursor
                              ? FontWeight.w700
                              : FontWeight.normal)),
                ]
              ]),
          const Divider(height: 30),
          if (error != null) ...[
            Text(
                error is PageMismatch
                    ? error.toString()
                    : subscriptionIssue(error, '页面'),
                style: const TextStyle(color: rose)),
            const SizedBox(height: 10)
          ],
          if (snapshot != null) ...[
            Text(
                error is PageMismatch && error.inventory != null
                    ? '未能读取的页面'
                    : '最近读取的页面',
                style: const TextStyle(color: muted)),
            InventoryView(snapshot),
            if (counts != null) _SelectionSummary(counts),
            const SizedBox(height: 16)
          ],
          if (feed.pagesRead > 0) ...[
            Text('本层已读 ${feed.pagesRead} 页',
                style: const TextStyle(color: mint)),
            Text(
                '各页合计 ${feed.received} 项 · 跨页或分段去重 ${feed.duplicates} 项 · 显示 ${feed.length} 项'),
            if (!feed.titles.empty) Text('标题筛选隐藏了 ${feed.hidden} 项'),
            if (feed.usedStale) const Text('部分内容来自之前的缓存。'),
            const SizedBox(height: 12),
          ],
          Text('首页 · ${_turn(plan.current)}',
              style: const TextStyle(color: mint)),
          for (final next in plan.current.later.entries)
            Text('后续页 · ${next.key.label} · ${_turn(next.value)}',
                style: const TextStyle(color: mint)),
          if (feed.stop != null)
            Text(feed.stop!.label)
          else if (feed.next != null)
            const Text('已找到下一页。'),
          for (final note in feed.notes)
            Text(note.label, style: const TextStyle(color: muted)),
          const SizedBox(height: 16),
          const Text('以上仅统计链接。图片能否显示、视频能否播放，需打开后确认。',
              style: TextStyle(color: muted)),
          const SizedBox(height: 12),
          if (repairable && feed.next != null)
            FilledButton.tonalIcon(
                onPressed: () =>
                    Navigator.pop(context, _GalleryAction.following),
                icon: const Icon(Icons.last_page),
                label: const Text('重选后续页')),
          if (repairable)
            FilledButton.icon(
                onPressed: () => Navigator.pop(context, _GalleryAction.repair),
                icon: const Icon(Icons.tune),
                label: const Text('调整这一层')),
          if (browserAvailable)
            TextButton.icon(
                onPressed: () => Navigator.pop(context, _GalleryAction.collect),
                icon: const Icon(Icons.public),
                label: const Text('从原网页读取')),
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('关闭')),
        ]);
  }
}

class _SelectionSummary extends StatelessWidget {
  final SelectionCounts counts;
  const _SelectionSummary(this.counts);

  String _role(ContentRole role) => switch (role) {
        ContentRole.original => '正文图片',
        ContentRole.card => '卡片配图',
        ContentRole.poster => '封面',
        ContentRole.preview => '预告',
        ContentRole.chapter => '章节',
        ContentRole.directory => '目录',
        ContentRole.work => '作品链接',
        ContentRole.media => '视频',
        ContentRole.reader => '阅读入口',
        ContentRole.player => '播放入口',
      };

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('本次选区命中 ${counts.matched} 项 · 保留 ${counts.shown} 项'),
          if (counts.excluded.isNotEmpty)
            Text(
                '类型不同，已略过 ${counts.excluded.entries.map((e) => "${_role(e.key)} ${e.value} 项").join("、")}',
                style: const TextStyle(color: muted)),
          if (counts.repeated > 0) Text('合并本页重复目标 ${counts.repeated} 项'),
          if (counts.disallowed > 0)
            Text('跳过跨站目录、原页或无效链接 ${counts.disallowed} 项'),
        ]),
      );
}
