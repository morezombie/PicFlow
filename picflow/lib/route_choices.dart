part of 'editor.dart';

typedef _Comparison = ({Journey preview, List<Journey> keep});

class _RouteChoices extends StatefulWidget {
  final Choosing state;
  final List<RouteBranch> retained;
  const _RouteChoices(this.state, this.retained);
  @override
  State<_RouteChoices> createState() => _RouteChoicesState();
}

class _RouteChoicesState extends State<_RouteChoices> {
  late final options = [widget.state.route!, ...widget.state.alternatives];
  late Journey preview = options.first;
  final keep = <Journey>{};
  RangeContrast? contrast;
  RangeContrast? _contrast(Journey path) {
    final group = path.choice;
    return group == null ? null : RangeContrast(path.page.source, group);
  }

  final branches = <Journey, RouteBranch>{};
  final known = <Journey>{};

  @override
  void initState() {
    super.initState();
    contrast = _contrast(preview);
    for (final option in options) {
      if (!option.finished || option.root != options.first.root) continue;
      try {
        final path = option.branch;
        branches[option] = path;
        if (widget.retained.any((saved) => saved.same(path))) known.add(option);
      } on FormatException {
        // A partially taught comic may still need another selection.
        // Allow inspection without offering to store an invalid branch.
      }
    }
  }

  void _select(Journey option) {
    setState(() {
      preview = option;
      contrast = _contrast(option);
      keep.remove(option);
    });
  }

  Widget _row(Journey option) {
    final choice = option.choice;
    final source = option.page.source;
    final delta = contrast?.compare(source, choice);
    final row = delta?.example ?? choice?.items.firstOrNull;
    final warning = option.evidence?.warning;
    final selected = preview == option;
    final caption = [
      if (delta != null) delta.description,
      if (option.prefix.lastOrNull?.sample case final entry?) entry.label,
      if (warning != null) warning,
      if (delta == null) source.title,
      if (choice != null) choice.reason,
    ].where((text) => text.isNotEmpty).toSet().join('\n');
    return ListTile(
        selected: selected,
        leading: row == null
            ? const Icon(Icons.account_tree_outlined)
            : SampleThumb(row, source.url, size: 46),
        title: Text(option.summary.isEmpty ? '回到目录' : option.summary),
        subtitle: Text(caption, maxLines: 5, overflow: TextOverflow.ellipsis),
        trailing: known.contains(option)
            ? const Text('已记')
            : selected
                ? const Icon(Icons.visibility_outlined, semanticLabel: '当前预览')
                : branches.containsKey(option)
                    ? Checkbox(
                        semanticLabel: '一并保留',
                        value: keep.contains(option),
                        onChanged: (v) => setState(() {
                              if (v == true) {
                                keep.add(option);
                              } else {
                                keep.remove(option);
                              }
                            }))
                    : const Icon(Icons.chevron_right),
        onTap: () => _select(option));
  }

  @override
  Widget build(BuildContext context) {
    final unique = <RouteBranch>[];
    for (final branch in [
      ...widget.retained,
      if (branches[preview] case final path?) path,
      for (final path in keep) branches[path]!,
    ]) {
      if (!unique.any((other) => other.same(branch))) unique.add(branch);
    }
    final full = unique.length > ReadPlan.maxBranches;
    return FractionallySizedBox(
        heightFactor: .81,
        child: SafeArea(
            child: Column(children: [
          const ListTile(
              title: Text('比较结果'),
              subtitle: Text('点一行切换预览。同页同类结果优先展示独有项。勾选想一起保留的读法，最后确认才保存。')),
          Expanded(
              child: ListView.separated(
                  itemCount: options.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) => _row(options[i]))),
          Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                      onPressed: full
                          ? null
                          : () => Navigator.pop<_Comparison>(context, (
                                preview: preview,
                                keep: keep.toList(growable: false)
                              )),
                      child: Text(full
                          ? '最多保留 ${ReadPlan.maxBranches} 种读法'
                          : keep.isEmpty
                              ? '查看所选结果'
                              : '保留勾选并预览 · 共 ${unique.length} 种读法')))),
        ])));
  }
}
