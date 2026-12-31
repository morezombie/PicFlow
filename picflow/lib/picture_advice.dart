part of 'editor.dart';

extension _PictureHelp on _RuleEditorState {
  Widget _pictureHelp(Journey route, Proposal choice) {
    final help = _advice[choice] ??= PictureAdvice.forPage(route.page, choice);
    final wider = help.wider;
    final parent = help.landing;
    void use(Proposal group, {Entry? follow}) {
      if (!mounted || !identical(flow.route, route) || flow.busy) return;
      _remember();
      flow.choose(group);
      _resetView(restore: true);
      final next = flow.route;
      if (follow != null && next != null) unawaited(_open(next, follow));
    }

    Widget row(Entry item, String title, String description,
            VoidCallback action) =>
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: SampleThumb(item, route.page.source.url, size: 46),
            title: Text(title),
            subtitle:
                Text(description, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right),
            onTap: action);
    return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (parent != null && help.example != null)
            row(
                help.example!,
                parent.stage == Stage.films ? '这张图链接到视频' : '沿这张图的链接继续',
                '${parent.items.length} 项${parent.stage.label} · ${help.example!.label}',
                () =>
                    use(parent, follow: parent.branches ? help.example : null)),
          if (wider != null && help.extra != null)
            row(help.extra!, '查看包含这张图的 ${wider.items.length} 张图片',
                '点此预览更大范围，左侧是其中另一张。', () => use(wider)),
          if (parent == null && wider == null && !help.partial)
            Text(
                help.interactive
                    ? '当前只选到一张图，原网页可能还会继续加载。'
                    : route.page.source.inventory.pictures == 1
                        ? '此文档只识别到一张图，没有找到下一页。'
                        : '没有找到包含这张图的更大范围，可换组或手动点选。',
                style: const TextStyle(color: muted)),
        ]));
  }
}
