part of 'reader.dart';

Future<int?> chooseSection(BuildContext context, InlineContents contents,
        {int? current}) =>
    showModalBottomSheet<int>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _ContentsPicker(contents, current));

class _ContentsPicker extends StatefulWidget {
  final InlineContents contents;
  final int? current;
  const _ContentsPicker(this.contents, this.current);
  @override
  State<_ContentsPicker> createState() => _ContentsPickerState();
}

class _ContentsPickerState extends State<_ContentsPicker> {
  String input = '';
  @override
  Widget build(BuildContext context) {
    final contents = widget.contents;
    final filtered = input.isEmpty ? null : contents.search(input);
    final count = filtered?.length ?? contents.length;
    return Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: FractionallySizedBox(
            heightFactor: .77,
            child: Column(children: [
              ListTile(
                  leading: const Icon(Icons.format_list_numbered),
                  title: Text('本页目录 · ${contents.length} 组'),
                  subtitle: const Text('按网站顺序排列，点选即可从该组开头阅读。')),
              if (contents.length > 8)
                Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                        decoration: const InputDecoration(
                            isDense: true,
                            prefixIcon: Icon(Icons.search),
                            hintText: '搜索章节或图集'),
                        onChanged: (value) =>
                            setState(() => input = value.trim()))),
              Expanded(
                  child: count == 0
                      ? const Center(child: Text('没有匹配的分组'))
                      : ListView.builder(
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: count,
                          itemBuilder: (_, i) {
                            final span = filtered?[i] ?? contents[i];
                            final selected = widget.current != null &&
                                span.contains(widget.current!);
                            return ListTile(
                                selected: selected,
                                leading: Icon(span.part.chapter
                                    ? Icons.menu_book_outlined
                                    : Icons.collections_outlined),
                                title: Text(span.part.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis),
                                subtitle: Text(span.length == 1
                                    ? '第 ${span.first + 1} 项'
                                    : '第 ${span.first + 1}–${span.last + 1} 项'),
                                trailing: selected
                                    ? const Icon(Icons.bookmark)
                                    : Text('${span.length} 项'),
                                onTap: () =>
                                    Navigator.pop(context, span.first));
                          }))
            ])));
  }
}
