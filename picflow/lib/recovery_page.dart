part of 'editor.dart';

sealed class RepairDecision {
  const RepairDecision();
}

class UseLayer extends RepairDecision {
  final ReadPlan plan;
  final AlbumPage? preview;
  const UseLayer(this.plan, this.preview);
}

class RebuildPath extends RepairDecision {
  final StudyPage? prepared;
  const RebuildPath(this.prepared);
}

/// Show the actual ordered items from a previously loaded page. A local
/// replacement is opt-in and does not navigate to any of the child works.
class RecoveryPage extends StatefulWidget {
  final ReadPlan plan;
  final Source sample;
  final Future<void> Function(ReadPlan) save;
  const RecoveryPage(this.plan, this.sample, this.save, {super.key});
  @override
  State<RecoveryPage> createState() => _RecoveryPageState();
}

class _RecoveryPageState extends SaveBoundary<RecoveryPage> {
  final _life = Cancellation();
  RecoveryDraft? draft;
  int selected = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    try {
      final options =
          await RecoveryDraft.prepare(widget.sample, widget.plan, _life);
      if (!mounted || _life.cancelled) return;
      if (options.offers.isEmpty) {
        _manual(options);
        return;
      }
      setState(() => draft = options);
    } on Abandoned {
      return;
    } catch (_) {
      if (mounted) _manual(null);
    }
  }

  void _manual(RecoveryDraft? options) {
    if (writing || !mounted) return;
    _life.cancel();
    Navigator.pop<RepairDecision>(
        context, RebuildPath(widget.sample.reusable ? options?.page : null));
  }

  Future<void> _accept(RecoveryOffer offer) async {
    UseLayer? result;
    final accepted = await accept(() async {
      final revised = widget.plan.reselect(offer.group.level);
      final sample = widget.sample;
      final projection = await projectRepair(sample, revised, _life);
      if (!mounted || _life.cancelled) return false;
      await widget.save(revised);
      result = UseLayer(revised, sample.reusable ? projection : null);
      return true;
    });
    if (accepted && mounted) Navigator.pop<RepairDecision>(context, result);
  }

  @override
  void dispose() {
    _life.cancel();
    super.dispose();
  }

  @override
  Widget content(BuildContext context) {
    final data = draft;
    final plan = widget.plan;
    final title = '第 ${plan.cursor + 1} 层 · ${plan.current.stage.label}';
    final shared = plan.sharedHere;
    final offer = data?.offers[selected];
    final group = offer?.group;
    final items = group?.items ?? const <Entry>[];
    return Scaffold(
        appBar: AppBar(title: Text('修复$title')),
        bottomNavigationBar: SafeArea(
            minimum: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton(
                      onPressed: offer == null ? null : () => _accept(offer),
                      child: Text('保存并只替换这一层 · ${items.length} 项')),
                  TextButton(
                      onPressed: () => _manual(data),
                      child: const Text('从这里重新选取，包括后面的层级')),
                ])),
        body: SafeArea(
            child: data == null || group == null
                ? const Center(child: CircularProgressIndicator())
                : CustomScrollView(key: ValueKey(selected), slivers: [
                    SliverToBoxAdapter(
                        child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('请确认这个范围是否更符合你的选择。',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w600)),
                                  const SizedBox(height: 6),
                                  Text(
                                      [
                                        if (shared > 1)
                                          '有 $shared 种读法共用这一层，保存会一起更新。',
                                        if (!plan.terminal)
                                          '已有下一层保持不变。这里还没有读取作品内部。',
                                        '保留翻页设置和排除条件。'
                                      ].join(),
                                      style: const TextStyle(color: muted)),
                                  if (data.offers.length > 1)
                                    SingleChildScrollView(
                                        scrollDirection: Axis.horizontal,
                                        child: Row(children: [
                                          for (final (i, candidate)
                                              in data.offers.indexed)
                                            Padding(
                                                padding: const EdgeInsets.only(
                                                    right: 6),
                                                child: ChoiceChip(
                                                    label: Text(
                                                        '范围 ${i + 1} · ${candidate.group.items.length} 项'),
                                                    selected: selected == i,
                                                    onSelected: (_) => setState(
                                                        () => selected = i)))
                                        ])),
                                  const SizedBox(height: 10),
                                  Text(group.reason,
                                      style: const TextStyle(color: mint)),
                                  if (group.result.notes
                                          .contains(Advisory.endUnknown) ||
                                      group.result.notes
                                          .contains(Advisory.navigation))
                                    const Text('原来的翻页方式未找到明确的下页。可选下方的重新选取来调整。',
                                        style: TextStyle(color: rose)),
                                ]))),
                    SliverList.builder(
                        itemCount: items.length,
                        itemBuilder: (_, i) {
                          final item = items[i];
                          return ListTile(
                              leading: SampleThumb(item, widget.sample.url,
                                  size: 54),
                              title: Text(item.label,
                                  maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                  locationLabel(item.url, short: true),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                              trailing: Text('${i + 1}',
                                  style: const TextStyle(color: muted)));
                        })
                  ])));
  }
}
