part of 'home.dart';

extension _CombinedSections on _HomeState {
  Future<bool> _combineSections(
      Source source, List<DirectoryRange> ranges, ReadingGoal goal) async {
    final current = storage.lookup('${source.url}');
    if (current != null && (current.original || current.plan == null)) {
      throw const FormatException('此页已保存为原站入口，请先在订阅管理中选择提取内容。');
    }
    final draft = DirectoryBundle(source, ranges, base: current?.plan);
    final result = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => _SectionBundle(draft,
              goal: goal,
              read: widget.read,
              title: current?.title ?? source.title,
              save: (plan, name) => _persist([
                    Feed(source.url, name,
                        plan: plan,
                        status: ReadReport(plan.needsBrowser
                            ? Evidence.browser
                            : Evidence.draft)),
                  ],
                      replacing: current?.key,
                      expected: current?.revision,
                      preview: PreviewDraft.landing(source, plan))),
        ));
    return result == true;
  }
}

class _SectionBundle extends StatefulWidget {
  final DirectoryBundle draft;
  final ReadingGoal goal;
  final ReadSource read;
  final String title;
  final Future<bool> Function(ReadPlan, String) save;
  const _SectionBundle(this.draft,
      {required this.title,
      required this.save,
      required this.read,
      required this.goal});
  @override
  State<_SectionBundle> createState() => _SectionBundleState();
}

class _SectionBundleState extends SaveBoundary<_SectionBundle> {
  DirectoryBundle get draft => widget.draft;
  late String _title = widget.title;

  Future<void> _edit(DirectoryRange range) async {
    if (writing || draft.known(range)) return;
    final page = draft.page;
    await Navigator.push<RuleResult>(
        context,
        MaterialPageRoute(
            builder: (_) => RuleEditor(page.url,
                    read: widget.read,
                    name: range.name,
                    initialPage: page,
                    directoryExamples: DirectorySeed.named(page, range),
                    goal: widget.goal == ReadingGoal.here
                        ? ReadingGoal.automatic
                        : widget.goal,
                    stageLabel: '加入分区', onSave: (choice) async {
                  if (!mounted) return false;
                  if (choice.url != page.url) {
                    throw const FormatException('分区需要保留当前入口。');
                  }
                  var plan = choice.plan;
                  if (choice.name != range.name && choice.name.isNotEmpty) {
                    plan = plan.rename(plan.branch, choice.name);
                  }
                  draft.choose(range, taught: plan);
                  setState(() {});
                  return true;
                })));
  }

  void _toggle(DirectoryRange range) {
    if (writing || draft.known(range)) return;
    if (draft.needsLesson(range)) {
      unawaited(_edit(range));
      return;
    }
    try {
      setState(() => draft.choose(range));
    } on FormatException catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _save() async {
    final saved = await accept(() => widget.save(
        draft.compile(), _title.isEmpty ? draft.page.url.host : _title));
    if (mounted && saved) Navigator.pop(context, true);
  }

  @override
  Widget content(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('合并同页分区')),
      body: SafeArea(
          child: Column(children: [
        Expanded(
            child: ListView.builder(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: draft.ranges.length + 1,
                itemBuilder: (_, i) {
                  if (i == 0) {
                    return Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 18),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TextFormField(
                                  initialValue: _title,
                                  autocorrect: false,
                                  decoration:
                                      const InputDecoration(labelText: '订阅名称'),
                                  onChanged: (s) => _title = s.trim()),
                              const SizedBox(height: 14),
                              Text(draft.base == null
                                  ? '保存为一条订阅，打开后可以切换分区。'
                                  : '保留已有读法和默认分区，新分区追加到这条订阅。'),
                              const Text('图片、视频可以直接勾选。作品和章节需要先选正文。'),
                            ]));
                  }
                  final range = draft.ranges[i - 1];
                  final known = draft.known(range);
                  final lesson = draft.needsLesson(range);
                  final active = draft.selected(range);
                  return ListTile(
                      enabled: !known,
                      leading:
                          SampleThumb(range.first, draft.page.url, size: 48),
                      title: Text(range.name,
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                          '${range.level.stage.label} · ${range.length} 项'),
                      onTap: () => _toggle(range),
                      trailing: known
                          ? const Text('已订阅')
                          : lesson
                              ? TextButton(
                                  onPressed: () => _edit(range),
                                  child: const Text('选正文'))
                              : Row(mainAxisSize: MainAxisSize.min, children: [
                                  TextButton(
                                      onPressed: () => _edit(range),
                                      child: Text(range.level.stage.branches
                                          ? '重选'
                                          : '预览')),
                                  Checkbox(
                                      value: active,
                                      onChanged: (_) => _toggle(range)),
                                ]));
                })),
        Padding(
            padding: const EdgeInsets.all(14),
            child: FilledButton(
                onPressed: draft.count == 0 ? null : _save,
                child: Text(
                    '保存 ${draft.count} 个分区 · 共 ${draft.pathCount}/${ReadPlan.maxBranches} 种读法'))),
      ])));
}
