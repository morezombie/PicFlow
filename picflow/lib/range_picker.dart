part of 'editor.dart';

/// A sheet search changes the visible candidates only. The original
/// selection is changed by the caller after a user taps a candidate.
class _RangePicker extends StatefulWidget {
  final Journey current;
  final VoidCallback manual;
  const _RangePicker(this.current, this.manual);
  @override
  State<_RangePicker> createState() => _RangePickerState();
}

class _RangePickerState extends State<_RangePicker> {
  String? section;
  Stage? stage;
  String query = '';
  RangeIndex get index => widget.current.page.ranges;
  late final _lookup = RangeQuery(index);

  Widget _filters(List<String> names, bool typed) {
    final offset = typed ? 1 : 0;
    final height = MediaQuery.textScalerOf(context).scale(16) + 38;
    return SizedBox(
        height: height,
        child: ListView.builder(
            key: ValueKey(stage),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: names.length + offset,
            itemBuilder: (ctx, i) {
              if (typed && i == 0) {
                return Row(mainAxisSize: MainAxisSize.min, children: [
                  PopupMenuButton<Stage>(
                      tooltip: '按内容类型筛选',
                      onSelected: (value) => setState(() {
                            stage = value;
                            if (section != null &&
                                !index.titlesFor(value).contains(section)) {
                              section = null;
                            }
                          }),
                      itemBuilder: (_) => [
                            for (final value in index.stages)
                              CheckedPopupMenuItem(
                                  value: value,
                                  checked: value == stage,
                                  child: Text(value.label))
                          ],
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(stage?.label ?? '全部类型',
                            style: const TextStyle(color: mint)),
                        const Icon(Icons.expand_more, color: mint)
                      ])),
                  if (stage != null)
                    IconButton(
                        icon: const Icon(Icons.close, size: 16),
                        tooltip: '取消类型筛选',
                        onPressed: () => setState(() => stage = null)),
                  const SizedBox(width: 12),
                ]);
              }
              final name = names[i - offset];
              return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                      label: Text(name),
                      selected: section == name,
                      onSelected: (on) =>
                          setState(() => section = on ? name : null)));
            }));
  }

  @override
  Widget build(BuildContext context) {
    final options = _lookup.search(section: section, stage: stage, text: query);
    final names = index.titlesFor(stage);
    final typed = index.stages.length > 1;
    final searching = index.canSearch;
    return Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: FractionallySizedBox(
            heightFactor: .85,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Row(children: [
                        Expanded(
                            child: Text('选择本层内容 · ${options.length}',
                                style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700))),
                        TextButton.icon(
                            icon:
                                const Icon(Icons.touch_app_outlined, size: 18),
                            label: const Text('自己标记'),
                            onPressed: () {
                              Navigator.pop(context);
                              widget.manual();
                            }),
                      ])),
                  if (searching)
                    Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 6),
                        child: TextField(
                            decoration: const InputDecoration(
                                isDense: true,
                                prefixIcon: Icon(Icons.search),
                                hintText: '搜索本页栏目、范围或任意作品标题'),
                            onChanged: (s) => setState(() => query = s))),
                  if (typed || names.length > 1 || section != null)
                    _filters(names, typed),
                  Expanded(
                      child: options.isEmpty
                          ? const Center(child: Text('没有符合筛选条件的范围'))
                          : ListView.builder(
                              key: ValueKey((section, stage, query)),
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              itemCount: options.length,
                              itemBuilder: (_, i) {
                                final option = options[i];
                                final first = _lookup.sample(option);
                                final name = index.title(option);
                                return ListTile(
                                    leading: SampleThumb(
                                        first, widget.current.page.source.url,
                                        size: 52),
                                    title: Text(
                                        [
                                          if (name != null) name,
                                          option.stage.label,
                                          '${option.items.length} 项'
                                        ].join(' · '),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis),
                                    subtitle: Text(
                                        '${option.reason.replaceFirst("「$name」 · ", "")}\n${first.label}',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis),
                                    trailing: option == widget.current.choice
                                        ? const Icon(Icons.check, color: mint)
                                        : const Icon(Icons.arrow_forward_ios,
                                            size: 14),
                                    onTap: () =>
                                        Navigator.pop(context, option));
                              }))
                ])));
  }
}
