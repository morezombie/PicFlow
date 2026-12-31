part of 'teach_page.dart';

Future<Turn?> chooseTurn(BuildContext context, Source source, Proposal? choice,
    ValueChanged<String> message) {
  const engine = Interpreter();
  final hits = choice?.result.hits ?? const <Occurrence>[];
  final links = engine.turns(source, hits);
  final notes = <Advisory>{};
  final automatic = engine.continuation(source, const Turn.auto(), notes,
      directory: choice?.branches ?? true, hits: hits);
  return showModalBottomSheet<Turn>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => ListView.builder(
          shrinkWrap: true,
          itemCount: links.length + 3,
          itemBuilder: (_, index) {
            if (index == 0) {
              return const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                  child: Text('本层如何翻页',
                      style: TextStyle(
                          fontSize: 20, fontWeight: FontWeight.w700)));
            }
            if (index == 1) {
              return ListTile(
                  leading: const Icon(Icons.auto_awesome_outlined),
                  title: const Text('自动判断'),
                  subtitle: Text(
                      automatic == null
                          ? notes.firstOrNull?.label ?? '当前范围没有下一页链接。'
                          : '将前往 ${locationLabel(automatic)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  onTap: () => Navigator.pop(ctx, const Turn.auto()));
            }
            if (index == 2) {
              return ListTile(
                  leading: const Icon(Icons.stop_circle_outlined),
                  title: const Text('仅此页'),
                  onTap: () => Navigator.pop(ctx, const Turn.off()));
            }
            final link = links[index - 3];
            return ListTile(
                title: Text(link.label),
                trailing: Icon(link.url == automatic
                    ? Icons.auto_awesome_outlined
                    : Icons.arrow_forward),
                subtitle: Text(locationLabel(link.url),
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: () {
                  try {
                    Navigator.pop(
                        ctx, engine.chooseTurn(source, link, hits: hits));
                  } on FormatException catch (e) {
                    Navigator.pop(ctx);
                    message(e.message);
                  }
                });
          }));
}

/// A continuation has one known parent and a fixed content type. A choice
/// here never starts the whole subscription wizard or follows child links.
class ContinuationEditor extends StatefulWidget {
  final Uri target;
  final Uri parent;
  final ReadPlan? plan;
  final FollowingRequest? draft;
  final int? depth;
  final Future<void> Function(ReadPlan)? save;
  final bool panelBody;
  final Source? captured;
  final bool Function(Entry)? prior;
  final bool Function(AlbumPage)? accepts;
  const ContinuationEditor(this.target, this.parent, ReadPlan program,
      Future<void> Function(ReadPlan) commit,
      {super.key,
      this.panelBody = false,
      this.accepts,
      this.captured,
      this.prior})
      : plan = program,
        save = commit,
        draft = null,
        depth = null;
  const ContinuationEditor.beforeSave(
      this.target, this.parent, FollowingRequest group, int index,
      {super.key, this.prior, this.captured})
      : draft = group,
        depth = index,
        plan = null,
        save = null,
        accepts = null,
        panelBody = false;
  Level get current => draft?.owner.level ?? plan!.current;
  @override
  State<ContinuationEditor> createState() => _ContinuationEditorState();
}

typedef ContinuationResult = ({ReadPlan plan, AlbumPage page});

class _ContinuationEditorState extends SaveBoundary<ContinuationEditor> {
  final _session = StudySession(priority: Priority.opened);
  MarkDraft _marks = MarkDraft();
  StudyPage? _page;
  List<Proposal> _options = const [];
  Set<Proposal> _compatible = const {};
  bool _restored = false;
  int? _overlap;
  void _choose(Proposal? option) {
    _choice = option;
    final previous = widget.prior;
    _overlap = previous == null || option == null
        ? null
        : option.items.take(96).where(previous).length;
    _turn = option != null && _compatible.contains(option)
        ? option.level.turn
        : const Turn.auto();
  }

  Proposal? _choice;
  bool _loading = false;
  Object? _error;
  Turn _turn = const Turn.auto();
  Stage get stage => widget.current.stage;

  @override
  void initState() {
    super.initState();
    if (widget.captured?.reusable != true &&
        clientRoute(widget.target) &&
        browserAvailable) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _open(browser: true);
      });
    } else {
      _open(sample: widget.captured);
    }
  }

  @override
  void dispose() {
    _session.close();
    super.dispose();
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _open({bool browser = false, Source? sample}) async {
    if (_loading || writing) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final StudyPage read;
      final matches = <Proposal>{};
      final reuse =
          sample != null && sample.url == widget.target && sample.reusable;
      if (reuse && widget.draft != null) {
        read = await _session.index(sample);
      } else if (reuse) {
        final expected =
            widget.panelBody ? widget.plan! : widget.plan!.turnPage;
        final draft =
            await RecoveryDraft.prepare(sample, expected, _session.life);
        read = draft.page;
        matches.addAll(draft.offers.map((o) => o.group));
      } else if (browser) {
        final source = await openBrowser(widget.target);
        if (!mounted || source == null) return;
        if (sequenceIdentity(source.url) != sequenceIdentity(widget.target)) {
          throw const FormatException('请留在要修复的网页，进入其他作品后不能沿用这里的规则。');
        }
        read = await _session.index(source);
      } else {
        read = await _session.open(widget.target,
            parent: widget.parent, refresh: true);
      }
      if (!mounted) return;
      final options = [
        ...matches,
        ...read.groups.where((p) => p.stage.kind == stage.kind)
      ];
      final prior = widget.prior;
      final preferred = prior == null
          ? options.firstOrNull
          : options
                  .where((group) => group.items.take(96).any((e) => !prior(e)))
                  .firstOrNull ??
              options.firstOrNull;
      setState(() {
        _page = read;
        _marks = MarkDraft();
        _options = options;
        _restored = reuse;
        _compatible = matches;
        _choose(preferred);
      });
    } on Abandoned {
      return;
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _teach() async {
    final page = _page!;
    final chosen = await Navigator.push<Proposal>(
        context,
        MaterialPageRoute(
          builder: (_) => TeachPage(page,
              draft: _marks, preferred: stage.kind, fixedKind: true),
        ));
    if (mounted && chosen != null) {
      setState(() {
        _choose(chosen);
        _options = [
          chosen,
          ..._options.where((p) => !p.level.taught || _compatible.contains(p))
        ];
      });
    }
  }

  Future<void> _pickTurn() async {
    final result = await chooseTurn(context, _page!.source, _choice, _message);
    if (mounted && result != null) setState(() => _turn = result);
  }

  Future<void> _save({bool reset = false}) async {
    final page = _page!;
    final draft = widget.draft;
    if (draft != null) {
      FollowingChoice? selection;
      final applied = await accept(() async {
        selection = await FollowingChoice.create(
            draft, page, reset ? null : _choice!, _turn, _session.life);
        return true;
      });
      if (mounted && applied) Navigator.pop(context, selection);
      return;
    }
    final program = widget.plan!;
    ContinuationResult? result;
    final saved = await accept(() async {
      final next = reset
          ? program.following(page.source.form, null)
          : PageLesson(program, page, _choice!, _turn)
              .apply(firstPanel: widget.panelBody);
      final AlbumPage sample;
      try {
        if (widget.panelBody) {
          final projection = const Interpreter().run(page.source, next.current);
          sample = AlbumPage(
              page.source.url, projection.next, projection.entries,
              resolved: next,
              notes: projection.notes,
              counts: projection.counts,
              inventory: page.source.inventory,
              poster: page.source.poster);
        } else {
          sample =
              buildPage((url: widget.target, plan: next.turnPage), page.source);
        }
      } on PageMismatch catch (e) {
        throw FormatException(e.message);
      }
      if (sample.entries.isEmpty || widget.accepts?.call(sample) == false) {
        throw const FormatException('此范围没有新的正文图片，请重新选择。');
      }
      await widget.save!(next);
      result = (plan: next, page: sample);
      return true;
    });
    if (mounted && saved) Navigator.pop(context, result);
  }

  @override
  Widget content(BuildContext context) {
    final page = _page;
    final selected = _choice;
    final form = page?.source.form;
    final first = widget.draft?.prior[form];
    final hasKind = page?.source.postings[stage.kind]?.isNotEmpty == true;
    return Scaffold(
      appBar: AppBar(title: Text(widget.panelBody ? '重选逐页正文' : '重选后续页')),
      bottomNavigationBar: SafeArea(
          child: Padding(
        padding: const EdgeInsets.all(12),
        child: FilledButton(
          onPressed: selected == null || _loading ? null : () => _save(),
          child: Text(selected == null
              ? '请选择内容'
              : widget.draft != null
                  ? '使用这个范围预览后续页'
                  : widget.panelBody
                      ? '保存并读取 ${selected.items.length} 张图'
                      : '保存并追加 ${selected.items.length} 项（自动去重）'),
        ),
      )),
      body: SafeArea(
          child: CustomScrollView(slivers: [
        SliverToBoxAdapter(
            child: Column(children: [
          ListTile(
            title: Text(
                '第 ${(widget.depth ?? widget.plan!.cursor) + 1} 层 · ${stage.label}'),
            subtitle: Text(widget.panelBody
                ? '同一条漫画路径将使用新正文范围。已展开的图片和章节目录保留。\n${locationLabel(widget.target)}'
                : [
                    if (form != null)
                      '只修改后续页中的${form.label}，保留首页和其他格式。'
                    else
                      '保留首页和已有列表。',
                    if (first != null) '第 $first 页也是这种格式。下次打开时，同类页面都会使用本次选择。',
                    locationLabel(widget.target),
                  ].join('\n')),
          ),
          if (_restored && !_loading)
            const ListTile(
                leading: Icon(Icons.history), title: Text('使用刚才读取的页面，未重新请求')),
          if (_loading)
            const LinearProgressIndicator()
          else ...[
            if (_error != null)
              ListTile(
                  title: Text(
                      _error is FormatException
                          ? (_error as FormatException).message
                          : Evidence.of(_error!).title,
                      style: const TextStyle(color: rose))),
            if (page != null && !hasKind)
              ListTile(title: Text('此页未找到${stage.label}。请查看是否需要在原网页加载。')),
            Wrap(spacing: 8, children: [
              TextButton(onPressed: _open, child: const Text('重新读取')),
              if (browserAvailable)
                TextButton(
                    onPressed: () => _open(browser: true),
                    child: const Text('从原网页读取')),
              if (hasKind)
                TextButton(onPressed: _teach, child: const Text('自己点选')),
              if (!widget.panelBody &&
                  page != null &&
                  widget.current.later.containsKey(page.source.form))
                TextButton(
                    onPressed: () => _save(reset: true),
                    child: const Text('此格式恢复与首页相同')),
            ]),
          ],
          if (page != null && selected != null && !_loading) ...[
            SizedBox(
                height: 54,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  itemCount: _options.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final item = _options[i];
                    final prefix = _compatible.contains(item) ? '沿用原条件 · ' : '';
                    return ChoiceChip(
                      label:
                          Text('$prefix${item.reason} · ${item.items.length}'),
                      selected: selected == item,
                      onSelected: (_) => setState(() => _choose(item)),
                    );
                  },
                )),
            if (_overlap case final repeated? when repeated > 0)
              ListTile(
                leading: const Icon(Icons.filter_none),
                title: Text(selected.items.length > 96
                    ? '前 96 项里有 $repeated 项已在列表'
                    : '其中 $repeated 项已在列表'),
                subtitle: const Text('追加时自动跳过已显示的内容。'),
              ),
            ListTile(
              leading: const Icon(Icons.last_page),
              title: Text(switch (_turn.mode) {
                TurnMode.infer => '自动判断下一页',
                TurnMode.stop => '读到此页即停止',
                TurnMode.chosen => '已指定下一页',
              }),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pickTurn,
            ),
          ],
        ])),
        if (selected != null && page != null && !_loading)
          SliverList.builder(
            itemCount: selected.items.length,
            itemBuilder: (_, i) {
              final item = selected.items[i];
              return ListTile(
                leading: SampleThumb(item, page.source.url, size: 48),
                title: Text(item.label,
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(widget.prior?.call(item) == true
                    ? '第 ${i + 1} 项 · 已在列表'
                    : '第 ${i + 1} 项'),
              );
            },
          ),
      ])),
    );
  }
}
