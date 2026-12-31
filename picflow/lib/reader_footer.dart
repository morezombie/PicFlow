part of 'reader.dart';

/// A strip puts the actions *after* the last image. In a horizontal pager
/// there is no space beyond the image, so use the same actions as controls.
class _ReaderFooter extends StatelessWidget {
  final Reader reader;
  final bool strip, slider;
  const _ReaderFooter(this.reader, {required this.strip, required this.slider});

  Widget? _actions() {
    final next = reader.more;
    if (next != null) {
      if (reader.fetching) {
        return const SizedBox.square(
            dimension: 24, child: CircularProgressIndicator(strokeWidth: 2));
      }
      return Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: [
          if (reader.browserTurn)
            FilledButton.icon(
                onPressed: next,
                icon: const Icon(Icons.public),
                label: const Text('从原网页读取下一页'))
          else
            FilledButton(
                onPressed: next,
                child: Text(reader.failed
                    ? '下一页加载失败，重试'
                    : reader.stop == StopReason.unchanged
                        ? '内容重复，继续翻页'
                        : '加载下一页')),
          if (reader.chooseDirection case final choose?)
            TextButton(onPressed: choose, child: const Text('换个方向')),
          if ((reader.failed || !reader.autoMore) && reader.repairMore != null)
            FilledButton.tonal(
                onPressed: reader.repairMore, child: const Text('重选后续页')),
        ],
      );
    }
    if (reader.chooseDirection case final choose?) {
      return FilledButton.tonalIcon(
          onPressed: reader.fetching ? null : choose,
          icon: const Icon(Icons.alt_route),
          label: const Text('指定下一页'));
    }
    final stop = reader.stop;
    if (stop != null && stop != StopReason.complete) {
      return Text(stop.label, textAlign: TextAlign.center);
    }
    if (reader.changeChapter == null) return null;
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      FilledButton.tonalIcon(
        onPressed: reader.changeChapter,
        icon: const Icon(Icons.menu_book_outlined),
        label: const Text('换章'),
      ),
      if (reader.nextChapter case final link?) ...[
        const SizedBox(width: 8),
        Flexible(
            child: FilledButton.icon(
          onPressed: link.open,
          icon: const Icon(Icons.skip_next_rounded),
          label: Text('下一章 · ${link.title}',
              maxLines: 1, overflow: TextOverflow.ellipsis),
        )),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final actions = _actions();
    if (actions == null && !strip) return const SizedBox.shrink();
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            12, actions == null ? 0 : 12, 12, slider ? 66 : 12),
        child: actions == null
            ? null
            : Center(
                heightFactor: 1,
                child: ColoredBox(color: Colors.black54, child: actions),
              ),
      ),
    );
  }
}
