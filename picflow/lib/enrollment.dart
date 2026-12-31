part of 'home.dart';

/// Coordinates nested routes. The URL sheet and directory route stay mounted
/// until the durable write succeeds. Cancellation never means "subscribed".
extension _Enrollment on _HomeState {
  Set<String> get _activeAddresses =>
      subs.keys.map((key) => pageIdentity(Uri.parse(key))).toSet();

  Future<void> _oldSite() async {
    final site = await showModalBottomSheet<String>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (_) => _PreviousSites(storage.domains.previous.hosts));
    if (site == null || !mounted) return;
    await edit(null, 'https://$site/', ReadingGoal.automatic, true);
  }

  Future<void> edit(
      [String? key,
      String? shared,
      ReadingGoal goal = ReadingGoal.automatic,
      bool start = false]) async {
    if (key == null) {
      final existing = {
        for (final feed in storage.active) pageIdentity(feed.url): feed
      };
      final selected = await showModalBottomSheet<_ExistingAction>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (_) => _AddSource(
              shared: shared,
              start: start,
              previous: storage.domains.previous.hosts,
              goal: goal,
              memory: _intake,
              pick: _pickSources,
              existing: existing,
              read: widget.read,
              onSubmit: _add));
      if (selected != null && mounted && storage.lookup(selected.key) != null) {
        if (selected.manage) {
          await edit(selected.key);
        } else {
          await _openFeed(selected.key);
        }
      }
      return;
    }
    final record = storage.lookup(key);
    if (record == null) return;
    await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) =>
            _ManageFeed(record, _activeAddresses, apply: (change) async {
              if (!mounted) return false;
              switch (change.action) {
                case _Change.remove:
                  await _remove([key]);
                  return storage.lookup(key) == null;
                case _Change.select:
                  return _preview(change.url,
                      name: change.name,
                      replacing: key,
                      expected: record.revision,
                      base: change.plan);
                case _Change.save:
                  final same = change.url == record.url;
                  return _persist([
                    Feed(change.url, change.name,
                        plan: same ? change.plan : null,
                        original: change.original,
                        status: same && change.plan == record.plan
                            ? record.status
                            : change.plan == null
                                ? null
                                : const ReadReport(Evidence.draft))
                  ], replacing: key, expected: record.revision);
              }
            }));
  }

  Future<bool> _add(_AddRequest request) async {
    final url = request.url;
    switch (request.action) {
      case _AddAction.extra:
        final existing = storage.lookup(url.toString());
        final plan = existing?.plan;
        if (existing == null || plan == null || existing.original) {
          throw const FormatException('订阅已变化，请重新打开。');
        }
        final goal = await chooseGoal(context, ReadingGoal.automatic);
        if (!mounted || goal == null) return false;
        return _preview(url,
            name: existing.title,
            goal: goal,
            replacing: existing.key,
            expected: existing.revision,
            base: plan,
            appendOnly: true,
            startInBrowser: clientRoute(url));
      case _AddAction.guided:
        return _preview(url,
            goal: request.goal, guided: true, prepared: request.arrival?.study);
      case _AddAction.preview:
        return _preview(url,
            goal: request.goal, prepared: request.arrival?.study);
      case _AddAction.teach:
        return _preview(url, goal: request.goal, startInBrowser: true);
      case _AddAction.sections:
        return _chooseSections(url,
            goal: request.goal, prepared: request.arrival?.directory);
      case _AddAction.webSections:
        return _chooseSections(url, fromWeb: true, goal: request.goal);
      case _AddAction.original:
        final suffix = readable(locationPath(url))
            .split('/')
            .where((s) => s.isNotEmpty)
            .lastOrNull;
        return _persist([
          Feed(url, suffix == null ? url.host : '${url.host} · $suffix',
              original: true)
        ]);
    }
  }

  Future<bool> _chooseSections(Uri start,
      {bool fromWeb = false,
      ReadingGoal goal = ReadingGoal.automatic,
      DirectoryPage? prepared}) async {
    final draft = BatchDraft();
    final result = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
            builder: (_) => Discover(start,
                bundle: (source, ranges) =>
                    _combineSections(source, ranges, goal),
                fromWeb: fromWeb,
                original: browserAvailable
                    ? (items) => _storeOriginal(start, items)
                    : null,
                prepared: prepared,
                goal: goal,
                existing: subs.keys.toSet(),
                group: (lesson) {
                  final source = lesson.page, group = lesson.range;
                  final active = storage.lookup(source.url.toString());
                  final base = active?.plan;
                  final append = group != null &&
                      active != null &&
                      base != null &&
                      !active.original;
                  return _preview(source.url,
                      initial: source,
                      directoryExamples: lesson,
                      replacing: append ? active.key : null,
                      expected: append ? active.revision : null,
                      appendOnly: append,
                      base: append ? base : null,
                      name: append ? active.title : '',
                      suggested: group == null
                          ? source.title
                          : '${source.title} · ${group.name}',
                      goal: goal == ReadingGoal.here
                          ? ReadingGoal.automatic
                          : goal);
                },
                read: widget.read,
                subscribe: (items, snapshot) => _batch(items, goal, draft,
                    snapshots: snapshot, direct: true),
                review: (items, snapshot) async {
                  if (items.length == 1) {
                    final chosen = items.entries.single;
                    return _preview(Uri.parse(chosen.key),
                        initial: snapshot[chosen.key],
                        goal: goal,
                        suggested: chosen.value);
                  }
                  return _batch(items, goal, draft, snapshots: snapshot);
                })));
    return result == true;
  }

  Future<bool> _batch(
      Map<String, String> items, ReadingGoal goal, BatchDraft draft,
      {Map<String, Source> snapshots = const {}, bool direct = false}) async {
    final saved = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
            builder: (_) => BatchPreview(items,
                direct: direct,
                draft: draft,
                snapshots: snapshots,
                goal: goal,
                read: widget.read,
                save: (batch) => _persist([
                      for (final e in batch.entries)
                        Feed(Uri.parse(e.key), e.value.name,
                            plan: e.value.plan,
                            original: e.value is BatchOriginal,
                            status: e.value.status)
                    ]))));
    return saved == true;
  }

  Future<bool> _pickSources(List<Uri> addresses,
      [ReadingGoal goal = ReadingGoal.automatic]) async {
    if (!mounted || !ready || addresses.isEmpty) return false;
    final initial = _activeAddresses;
    final catalog = _IntakeCatalog(initial, (url, intent) async {
      if (mounted && ready) await edit(null, url.toString(), intent);
      return _activeAddresses;
    });
    final result = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
            builder: (_) => _SourcePicker(addresses,
                goal: goal,
                read: widget.read,
                catalog: catalog,
                review: _batch)));
    return result == true ||
        catalog.existing.any((key) => !initial.contains(key));
  }

  Future<bool> _preview(Uri url,
      {String? replacing,
      String? expected,
      ReadPlan? base,
      Source? initial,
      StudyPage? prepared,
      bool startInBrowser = false,
      bool appendOnly = false,
      bool guided = false,
      DirectorySeed? directoryExamples,
      ReadingGoal goal = ReadingGoal.automatic,
      String? suggested,
      String name = ''}) async {
    if (replacing == null && _activeAddresses.contains(pageIdentity(url))) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('此页已在订阅中')));
      return false;
    }
    bool original = false;
    final result = await Navigator.push<RuleResult>(
        context,
        MaterialPageRoute(
            builder: (ctx) => RuleEditor(url,
                    guided: guided,
                    read: widget.read,
                    allowParent: replacing == null && !appendOnly,
                    initialPage: initial?.url == url ? initial : null,
                    prepared: prepared,
                    startInBrowser: startInBrowser,
                    directoryExamples: directoryExamples,
                    goal: goal,
                    name: name,
                    suggestedName: suggested, onSave: (result) async {
                  var plan = result.plan;
                  final range = directoryExamples?.range;
                  if (range != null &&
                      plan.root &&
                      plan.label.isEmpty &&
                      plan.current.match.require
                          .containsAll(range.level.match.require)) {
                    final occupied = [
                      ...?base?.paths,
                      ...plan.paths,
                    ].map((p) => p.label.toLowerCase()).toSet();
                    var label = range.name;
                    for (var n = 2;
                        occupied.contains(label.toLowerCase());
                        n++) {
                      label = '${range.name} $n';
                    }
                    plan = plan.rename(plan.branch, label);
                  }
                  if (appendOnly) {
                    if (base == null || url != result.url) {
                      throw const FormatException('请在相同订阅入口追加。');
                    }
                    plan = base.additional(plan);
                  } else if (base != null &&
                      replacing == result.url.toString()) {
                    final updated =
                        await revisePlan(ctx, base, plan, result.url);
                    if (!mounted || updated == null) return false;
                    plan = updated;
                  }
                  return _persist([
                    Feed(result.url, result.name,
                        plan: plan, status: result.check)
                  ],
                      replacing: replacing,
                      expected: expected,
                      preview: result.preview);
                },
                    onOriginal: replacing != null || !browserAvailable
                        ? null
                        : () async {
                            original = await _storeOriginal(
                                url, {'$url': suggested ?? url.host});
                            return original;
                          })));
    return original || result != null;
  }

  Future<bool> _storeOriginal(Uri start, Map<String, String> selected) async {
    final rows = <Feed>[];
    for (final pair in selected.entries) {
      final target = Uri.parse(pair.key);
      if (!pageAllowed(target, from: start) || !documentLink(target)) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('请选择本站的普通网页')));
        }
        return false;
      }
      rows.add(Feed(target, pair.value, original: true));
    }
    return _persist(rows);
  }

  Future<bool> _persist(List<Feed> items,
      {String? replacing, String? expected, PreviewDraft? preview}) async {
    if (items.isEmpty) return false;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final count =
          await storage.put(items, replacing: replacing, expected: expected);
      if (!mounted) return count > 0;
      if (count == 0) {
        messenger
            .showSnackBar(const SnackBar(content: Text('所选页面已在订阅中，原有设置已保留。')));
        return false;
      }
      if (replacing == null) unawaited(Updates.report(Metric.subscribe));
      _published(items, replacing: replacing);
      _handoff.clear();
      if (preview != null &&
          items.length == 1 &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        final feed = items.single;
        if (feed.plan case final plan?) {
          _handoff.start(feed.url, feed.revision, plan, preview);
        }
      }
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(replacing != null
                ? '已更新订阅'
                : items.length == 1
                    ? '已订阅 · ${items.first.title}'
                    : '新增 $count 个订阅'),
            action: items.length != 1
                ? null
                : SnackBarAction(
                    label: '打开',
                    onPressed: () {
                      if (mounted) _openFeed(items.first.key);
                    })));
      return true;
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(
            content: Text(
                e is FormatException ? e.message : '未能保存，请检查本机存储。输入内容已保留。')));
      }
      return false;
    }
  }

  Future<void> _readSite(Uri url) async {
    try {
      final item = await browseSite(url);
      if (mounted && item != null) {
        await _storeOriginal(url, {item.key: item.value});
      }
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _openFeed(String key) async {
    FocusScope.of(context).unfocus();
    final item = storage.lookup(key);
    if (item == null) return;
    if (item.original) {
      await _readSite(item.url);
      return;
    }
    final plan = item.plan;
    if (plan == null) {
      await edit(key);
      return;
    }
    var current = item.revision;
    final preview = await _handoff.take(key, current);
    if (!mounted || storage.revision(key) != current) return;
    await openPage(
        context,
        Gallery(item.url, item.title, plan: plan, preview: preview,
            repair: (updated) async {
          final replacement = Feed(item.url, item.title,
              plan: updated, status: const ReadReport(Evidence.draft));
          await storage.put([replacement], replacing: key, expected: current);
          current = replacement.revision;
          if (mounted) _published([replacement], replacing: key, focus: false);
        }, report: (value) {
          if (!mounted ||
              storage.revision(key) != current ||
              status(key).evidence == value.evidence &&
                  status(key).depth == value.depth ||
              !value.supersedes(status(key))) return;
          _reports[key] = (revision: current, status: value);
          _index = null;
          unawaited(_flushReports());
        }));
  }
}
