import 'dart:async';
import 'package:flutter/material.dart';
import 'browser.dart';
import 'checks.dart';
import 'parser.dart';
import 'engine/chapter_order.dart';
import 'photo.dart';
import 'pages.dart';
import 'read_session.dart';
import 'reading_track.dart' show ReadingSlot;
import 'library.dart';
import 'common_ui.dart';
import 'teach_page.dart';
import 'editor.dart';
import 'reader.dart';

part 'chapters.dart';
part 'publication_lookup.dart';
part 'resume_controls.dart';
part 'reading_details.dart';
part 'collection.dart';
part 'thread_cover.dart';
part 'gallery_layout.dart';
part 'direction_sheet.dart';

class Gallery extends StatefulWidget {
  final Uri url;
  final String title;
  final ReadPlan plan;
  final Future<void> Function(ReadPlan)? repair;
  final bool detail;
  final bool savedCopy;
  final VoidCallback? chapterShown;
  final bool continueChapter;
  final ValueChanged<ReadReport>? report;
  final Saved? album;
  final EditorPreview? preview;
  final VoidCallback? showEntrance, changeChapter;
  final ChapterLink? nextChapter;
  final Set<String> skipped;
  const Gallery(this.url, this.title,
      {super.key,
      this.report,
      this.preview,
      this.showEntrance,
      this.changeChapter,
      this.nextChapter,
      this.chapterShown,
      this.continueChapter = false,
      this.skipped = const {},
      this.detail = false,
      this.savedCopy = false,
      this.album,
      required this.plan,
      this.repair});
  @override
  State<Gallery> createState() => _GalleryState();
}

enum _GalleryAction {
  titles,
  chapters,
  thumbnails,
  following,
  repair,
  collect,
  original,
  refresh,
  entrance,
  details
}

class _GalleryState extends State<Gallery> {
  final _life = Cancellation();
  late EditorPreview? _preview = widget.preview;
  late final _session = ReadSession(widget.url, widget.plan,
      detail: widget.detail,
      store: pages,
      preferences: library,
      report: widget.report);
  ReadPlan get _plan => _session.plan;
  ReadPlan get _childPlan => _plan.child;
  Saved? get _album {
    final work = widget.album;
    if (work == null || work.item.url != widget.url || work.original) {
      return work;
    }
    return work.withPlan(_plan);
  }

  FeedSequence get _feed => _session.feed;
  bool get _busy => _session.busy;
  bool get _fetching => _session.fetching;
  bool get _appending => _session.appending;
  bool get _moreFailed => _session.moreFailed;
  Object? get _problem => _session.error;
  bool _editing = false;
  final _layouts = Expando<_GalleryLayout>();
  _GalleryLayout get _layout => _layouts[_feed] ??= _GalleryLayout();
  bool get _compact => _layout.compact;
  bool _manualEntrance = false;
  bool _chapterGrid = false;
  void _changeView(VoidCallback change) => setState(change);

  void _update() {
    if (!mounted) return;
    setState(() {});
    _readerRevision.value++;
  }

  Future<void> _revise(ReadPlan updated) async {
    final here = updated.at(_plan.cursor);
    await widget.repair?.call(here);
    if (mounted) {
      _preview = null;
      _session.revise(here);
    }
  }

  Future<ReadPlan?> _prepareRepair(RuleResult change, ReadPlan target) async {
    if (change.url != widget.url) {
      throw const FormatException('当前层网址已改变，请从订阅入口重新选取。');
    }
    final updated = await revisePlan(context, target, change.plan, widget.url);
    if (!mounted || updated == null) return null;
    await widget.repair?.call(updated);
    return updated;
  }

  Future<void> _following() async {
    final save = widget.repair;
    final next = _feed.next;
    if (_busy || _editing || save == null || next == null) return;
    _session.holdOrder();
    if (_session.locating) _session.stopLocating();
    if (_session.seeking) setState(_session.stopSeeking);
    _editing = true;
    try {
      final result = await Navigator.push<ContinuationResult>(
          context,
          MaterialPageRoute(
              builder: (_) => ContinuationEditor(
                    next,
                    _feed.lastPage ?? widget.url,
                    _plan,
                    save,
                    prior: _feed.includes,
                    captured:
                        pages.repairSample((url: next, plan: _plan.turnPage)),
                  )));
      if (!mounted || result == null) return;
      _preview = null;
      final before = _feed.length;
      _session.resumeWith(next, result.plan, result.page);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('已保存后续页规则，新增 ${_feed.length - before} 项'),
      ));
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  Future<void> _activate(ReadPlan updated, AlbumPage? cached) async {
    _session.revise(updated, local: true, preview: cached);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (cached == null) {
      await _load();
    } else {
      _prime();
    }
  }

  Future<void> _repair({ReadPlan? missing}) async {
    if (_editing || _busy) return;
    _editing = true;
    try {
      final save = widget.repair;
      final target = missing ?? _plan;
      if (missing != null && !_session.unavailable.contains(missing)) return;
      final sample = pages.repairSample(_session.firstRequest);
      if (sample != null &&
          save != null &&
          !target.needsVisiblePage &&
          target.current.also.isEmpty &&
          !target.current.template.empty) {
        final result = await Navigator.push<RepairDecision>(
            context,
            MaterialPageRoute(
                builder: (_) => RecoveryPage(target, sample, save)));
        if (!mounted || result == null) return;
        switch (result) {
          case UseLayer(:final plan, :final preview):
            _preview = null;
            await _activate(plan, preview);
            return;
          case RebuildPath(:final prepared):
            await _fullRepair(prepared, target);
            return;
        }
      }
      await _fullRepair(null, target);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text(e is FormatException ? e.message : '未保存新的读取范围，请稍后再试。')));
      }
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  Future<void> _fullRepair(StudyPage? prepared, ReadPlan target) async {
    ReadPlan? accepted;
    final change = await Navigator.push<RuleResult>(
        context,
        MaterialPageRoute(
            builder: (_) => RuleEditor(widget.url,
                    prepared: prepared,
                    name: widget.title,
                    repairDepth: _plan.cursor, onSave: (change) async {
                  accepted = await _prepareRepair(change, target);
                  return accepted != null;
                })));
    final updated = accepted;
    if (!mounted || change == null || updated == null) return;
    final preview = await change.preview?.resolve(updated, _life);
    if (!mounted) return;
    _preview = preview;
    final cached = _preview?.lookup((url: widget.url, plan: updated)) ??
        pages.peek((url: widget.url, plan: change.plan));
    if (!mounted) return;
    final shared = updated.alternatives(widget.url).skip(1).isNotEmpty;
    await _activate(updated, shared && _preview == null ? null : cached);
  }

  final _scroll = ScrollController();
  final _readerRevision = ValueNotifier(0);
  final _showTop = ValueNotifier(false);
  @override
  void initState() {
    super.initState();
    _session.addListener(_update);
    if (_session.restore(preview: _preview)) {
      _afterFirstFrame();
    } else {
      _load();
    }
    _scroll.addListener(_nearEnd);
  }

  @override
  void dispose() {
    _session.dispose();
    _life.cancel();
    _scroll.dispose();
    _showTop.dispose();
    _readerRevision.dispose();
    super.dispose();
  }

  void _afterFirstFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (widget.continueChapter &&
          _chapterBody &&
          _session.canLocate &&
          _started[_feed] == null) {
        unawaited(_lookForPlace(inline: true));
        return;
      }
      _prime();
      unawaited(_session.seekUnseen());
    });
  }

  void _nearEnd() {
    if (_scroll.offset != 0) _session.holdOrder();
    _showTop.value = _scroll.offset > _scroll.position.viewportDimension * 2;
    if (_scroll.position.extentAfter < 420 &&
        _scroll.offset > 60 &&
        _feed.automatic &&
        !_busy &&
        _problem == null &&
        ModalRoute.of(context)?.isCurrent == true) {
      _load(more: true);
    }
  }

  bool get _browserTurn =>
      browserAvailable &&
      (_feed.stop == StopReason.visible ||
          _moreFailed &&
              _problem is PageMismatch &&
              (_problem as PageMismatch).needsBrowser);

  Future<void> _nextPage() =>
      _browserTurn ? _readRendered(more: true) : _load(more: true);

  Future<void> _openBrowser({bool more = false}) async {
    final target = more ? _feed.next : widget.url;
    if (!_fetching && target != null) await showSite(context, target);
  }

  Future<void> _readRendered({bool more = false}) async {
    final target = more ? _feed.next : _feed.lastPage ?? widget.url;
    if (target == null || _busy || _editing) return;
    try {
      final first = _feed.pagesRead == 0;
      final result = await _session.collect(target, collectVisible);
      if (!mounted || result == null) return;
      if (first) _afterFirstFrame();
      final summary = result.added > 0
          ? '新增 ${result.added} 项'
          : result.updated
              ? '已更新已有内容'
              : '这段内容已在列表中';
      final extra = result.hidden > 0 ? '，筛掉 ${result.hidden} 项' : '';
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$summary$extra，当前显示 ${result.total} 项')));
    } on Exception catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text(e is FormatException ? e.message : '原网页读取未完成，已保留当前内容。')));
      }
    }
  }

  Future<void> _details() async {
    final response = await showModalBottomSheet<_GalleryAction>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (_) => _ReadingDetails(_plan, _feed, _problem,
            repairable: widget.repair != null));
    if (!mounted || _busy || _editing) return;
    if (response == _GalleryAction.repair) await _repair();
    if (response == _GalleryAction.following) await _following();
    if (response == _GalleryAction.collect) {
      await _readRendered(more: _moreFailed);
    }
  }

  bool get _canFilter =>
      widget.repair != null &&
      _plan.current.stage == Stage.works &&
      !_plan.current.entrance &&
      _feed.pagesRead > 0;

  Future<void> _titles() async {
    final save = widget.repair;
    if (save == null || _busy || _editing || !_canFilter) return;
    _editing = true;
    _session.holdOrder();
    _session.stopSeeking();
    final before = _plan;
    try {
      final rule = await chooseTitles(
          context, before.current.titles, _feed.unfiltered,
          shared: before.sharedHere);
      if (!mounted || rule == null || _busy || _plan != before) return;
      final next = before.filterTitles(rule);
      await save(next);
      if (!mounted) return;
      _preview = null;
      _session.changeTitles(next);
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text(e is FormatException ? e.message : '未能保存筛选，原列表已保留。')));
      }
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  Widget _actions() => PopupMenuButton<_GalleryAction>(
      tooltip: '阅读选项',
      enabled: !_busy && !_editing,
      onSelected: (action) {
        switch (action) {
          case _GalleryAction.titles:
            _titles();
            break;
          case _GalleryAction.chapters:
            widget.changeChapter?.call();
            break;
          case _GalleryAction.thumbnails:
            setState(() => _chapterGrid = !_chapterGrid);
            break;
          case _GalleryAction.details:
            _details();
            break;
          case _GalleryAction.entrance:
            widget.showEntrance?.call();
            break;
          case _GalleryAction.original:
            _openBrowser();
            break;
          case _GalleryAction.collect:
            _readRendered(more: _moreFailed);
            break;
          case _GalleryAction.following:
            _following();
            break;
          case _GalleryAction.repair:
            _repair();
            break;
          case _GalleryAction.refresh:
            _load(refresh: true);
            break;
        }
      },
      itemBuilder: (_) => [
            if (_canFilter)
              const PopupMenuItem(
                  value: _GalleryAction.titles, child: Text('按作品标题筛选')),
            if (widget.savedCopy)
              const PopupMenuItem(
                  enabled: false, child: Text('修订只影响这件收藏或点赞的作品')),
            if (widget.changeChapter != null)
              const PopupMenuItem(
                  value: _GalleryAction.chapters, child: Text('换章')),
            if (_chapterBody)
              PopupMenuItem(
                  value: _GalleryAction.thumbnails,
                  child: Text(_chapterGrid ? '回到正文' : '查看本章缩略图')),
            const PopupMenuItem(
                value: _GalleryAction.details, child: Text('读取详情')),
            if (widget.showEntrance != null)
              const PopupMenuItem(
                  value: _GalleryAction.entrance, child: Text('查看略过的入口')),
            if (browserAvailable)
              const PopupMenuItem(
                  value: _GalleryAction.collect, child: Text('从原网页分段读取')),
            if (widget.repair != null && _feed.next != null)
              const PopupMenuItem(
                  value: _GalleryAction.following, child: Text('重选后续页')),
            if (widget.repair != null)
              const PopupMenuItem(
                  value: _GalleryAction.repair, child: Text('调整这一层')),
            if (browserAvailable)
              const PopupMenuItem(
                  value: _GalleryAction.original, child: Text('浏览原网页')),
            const PopupMenuItem(
                value: _GalleryAction.refresh, child: Text('重新加载首页')),
          ]);

  Future<void> _load({bool more = false, bool refresh = false}) async {
    final outcome = await _session.load(more: more, refresh: refresh);
    if (!mounted) return;
    if (outcome == LoadOutcome.stale || outcome == LoadOutcome.preserved) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(outcome == LoadOutcome.stale
              ? '连接暂时失败，显示上次读取的内容'
              : '刷新失败，已保留当前内容'),
          action: SnackBarAction(
              label: '重试',
              onPressed: () {
                if (mounted) _load(refresh: true);
              })));
    }
    if (!more &&
        (outcome == LoadOutcome.delivered || outcome == LoadOutcome.stale)) {
      if (refresh) _preview = null;
      if (refresh && _scroll.hasClients) _scroll.jumpTo(0);
      if (!refresh && outcome == LoadOutcome.delivered) {
        _afterFirstFrame();
      } else {
        _prime();
      }
    }
  }

  void _applyCatalog() {
    if (_busy || _editing) return;
    if (!_session.applyCatalog()) {
      unawaited(_load(refresh: true));
      return;
    }
    _preview = null;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _prime();
  }

  Widget _catalogState() => switch (_session.catalogUpdate) {
        CatalogUpdate.none => const SizedBox.shrink(),
        CatalogUpdate.updating => const Text('正在更新上次打开的目录',
            style: TextStyle(color: muted, fontSize: 12)),
        CatalogUpdate.available => TextButton.icon(
            onPressed: _busy ? null : _applyCatalog,
            icon: const Icon(Icons.arrow_upward, size: 16),
            label: const Text('目录已更新，查看新列表')),
        CatalogUpdate.offline => TextButton.icon(
            onPressed: _busy ? null : () => _load(refresh: true),
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('上次打开的目录 · 重试')),
      };

  void _prime() {
    if (_feed.entries.isEmpty) return;
    final first = _feed.entries.first;
    if (first.kind == Kind.image) {
      _prepareFull(first.url, _feed.originOf(first));
    }
  }

  void _reshuffle() {
    if (_busy) return;
    _session.shuffle();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _prime();
  }

  Future<void> _prepareFull(Uri url, Uri ref) async {
    try {
      final bytes = await photos.fetch(url, ref,
          priority: Priority.preview, cancel: _life);
      if (mounted) {
        await precacheFullPhoto(context, url, ref, bytes);
      }
    } on Exception {/* The visible tile exposes retry. */}
  }

  void _onRead(ReadingSlot slot) {
    widget.chapterShown?.call();
    _session.readAt(slot.owner, slot.group,
        image: slot.expanded ? slot.media : null);
    if (_started[_feed] != null) _started[_feed] = slot.group;
  }

  final _started = Expando<int>();
  void _startAtBeginning() => setState(() => _started[_feed] = 0);

  Widget _resume(int index) {
    final chapter = _plan.current.stage == Stage.chapters;
    final target = _feed.entries[index];
    return ListTile(
      dense: true,
      leading: const Icon(Icons.history, color: mint),
      trailing: const Icon(Icons.arrow_forward),
      title: Text(
          chapter ? '继续阅读 · ${target.label}' : '继续阅读 · 第 ${index + 1} 项',
          maxLines: 1,
          overflow: TextOverflow.ellipsis),
      onTap: () => _open(index, continueChapter: true),
    );
  }

  Future<void> _open(int index, {bool continueChapter = false}) async {
    _session.holdOrder();
    if (_session.locating) _session.stopLocating();
    if (_session.seeking) setState(_session.stopSeeking);
    final item = _feed.entries[index];
    final page = _feed.originOf(item);
    if (item.kind == Kind.video) {
      await openPage(
          context,
          Playback(item, page,
              plan: _session.routeFor(item),
              album: _album,
              report: widget.report));
      if (mounted) setState(() {});
      return;
    }
    if (item.chapter &&
        item is! PanelLink &&
        _plan.current.stage == Stage.chapters) {
      final list = _feed;
      await openPage(
          context,
          _ChapterHost(_session, list, index, _nextPage, (i, change, next) {
            final selected = list.entries[i];
            return Gallery(selected.url, selected.label,
                detail: true,
                changeChapter: change,
                nextChapter: next,
                continueChapter: continueChapter && i == index,
                chapterShown: () => _session.readAt(selected, i),
                preview: _preview,
                report: widget.report,
                plan: _childPlan,
                repair: widget.repair == null ? null : _revise,
                savedCopy: widget.savedCopy,
                album: Saved(selected, list.originOf(selected), _childPlan));
          }));
      if (mounted) setState(() {});
      return;
    }
    final screen = item.kind == Kind.album && item is! PanelLink
        ? Gallery(item.url, item.label,
            detail: true,
            preview: _preview,
            report: widget.report,
            plan: _childPlan,
            repair: widget.repair == null ? null : _revise,
            savedCopy: widget.savedCopy,
            album: Saved(item, page, _childPlan))
        : ValueListenableBuilder<int>(
            valueListenable: _readerRevision,
            builder: (_, __, ___) => Reader(_feed.entries, index, page,
                resume: continueChapter ? _session.place : null,
                onRead: _onRead,
                contents: _feed.contents,
                startAsStrip: item.section?.chapter == true,
                originOf: _feed.originOf,
                routeFor: _session.routeFor,
                chooseDirection:
                    _feed.directions == null ? null : _chooseDirection,
                repairMore: widget.repair == null ? null : _following,
                panelPlan: _childPlan,
                repairPanel:
                    widget.repair != null && _plan.current.stage == Stage.panels
                        ? _revise
                        : null,
                browserPreview: _preview,
                album: _album,
                stop: _feed.stop,
                autoMore: _feed.automatic && !_browserTurn,
                browserTurn: _browserTurn,
                report: widget.report,
                title: widget.title,
                failed: _moreFailed,
                fetching: _fetching,
                more: _feed.next == null || item.kind == Kind.video
                    ? null
                    : _nextPage));
    await openPage(context, screen);
    if (mounted) setState(() {});
  }

  Widget _card(int i) {
    final entry = _feed.entries[i];
    final saved = Saved(entry, _feed.originOf(entry), _session.routeFor(entry));
    return _MediaTile(
        key: ValueKey(entry.url),
        saved: saved,
        compact: _compact,
        onOpen: () => _open(i));
  }

  bool get _chapterBody =>
      widget.album?.item.chapter == true &&
      _session.formats.isEmpty &&
      (_plan.current.stage == Stage.pictures ||
          _plan.current.stage == Stage.panels);

  bool get _chapters => _plan.current.stage == Stage.chapters;

  bool get _textList => _chapters || _layout.listFor(_feed);

  Future<void> _findTitle() async {
    _session.holdOrder();
    if (_session.locating) _session.stopLocating();
    if (_session.seeking) setState(_session.stopSeeking);
    final directory = _feed;
    final key = await showModalBottomSheet<Uri>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _TitleSearch(_session, directory, chapters: _chapters));
    if (!mounted || key == null || !identical(directory, _feed)) return;
    final index = _feed.entries.indexWhere((e) => e.url == key);
    if (index >= 0) await _open(index);
  }

  Widget _chapter(int i) {
    final chapter = _feed.entries[i];
    final seen = library.seen(chapter);
    return ListTile(
      key: ValueKey(chapter.url),
      leading: Icon(
          seen ? Icons.check_circle_outline : Icons.menu_book_outlined,
          color: seen ? muted : mint),
      title: Text(chapter.label, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _open(i),
    );
  }

  String _readingName(ReadPlan branch) => branch.label.isNotEmpty
      ? branch.label
      : '${branch.current.stage.label} · 读法 ${branch.branch + 1}';

  Widget _unavailableReadings() {
    final missing = _session.unavailable;
    final preferred = _session.missingPreferred;
    final title = preferred == null
        ? '有 ${missing.length} 种读法未匹配'
        : '默认「${_readingName(preferred)}」未匹配';
    return ListTile(
        dense: true,
        leading: const Icon(Icons.info_outline, size: 20, color: muted),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: preferred == null
            ? null
            : Text('暂时显示「${_readingName(_plan)}」',
                maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: widget.repair == null
            ? null
            : PopupMenuButton<ReadPlan>(
                tooltip: '选择需要重选的读法',
                enabled: !_busy && !_editing,
                onSelected: (target) => _repair(missing: target),
                itemBuilder: (_) => [
                  for (final path in missing)
                    PopupMenuItem(
                        value: path, child: Text('重选 · ${_readingName(path)}')),
                ],
                child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                    child: Text('单独重选', style: TextStyle(color: mint))),
              ));
  }

  Widget _formats() {
    final formats = _session.formats;
    final counts = <Stage, int>{};
    for (final option in formats) {
      final stage = option.resolved!.current.stage;
      counts[stage] = (counts[stage] ?? 0) + 1;
    }
    final ordinals = <Stage, int>{};
    return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
            children: formats.map((option) {
          final selected = _plan == option.resolved;
          final stage = option.resolved!.current.stage;
          final number = ordinals[stage] = (ordinals[stage] ?? 0) + 1;
          final suffix = counts[stage]! > 1 ? ' $number' : '';
          final caption = option.resolved!.label.isNotEmpty
              ? option.resolved!.label
              : '${stage.label}$suffix';
          return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                  selected: selected,
                  label: Text('$caption · ${_session.count(option)}'),
                  onSelected: _busy
                      ? null
                      : (_) {
                          if (selected) return;
                          _switchFormat(option);
                        }));
        }).toList()));
  }

  Widget _toolbar() {
    final unread = _session.unread;
    final unseen = _session.seeking && unread == 0 ? '正在找未看作品' : '$unread 未看';
    final shuffle = _session.shuffleAvailable
        ? IconButton(
            tooltip: '重新打乱，未看作品优先',
            onPressed: _feed.length < 2 || _busy ? null : _reshuffle,
            icon: const Icon(Icons.shuffle_rounded, color: mint))
        : const SizedBox.shrink();
    if (_textList) {
      return Row(children: [
        Expanded(
            child: Text(
                _chapters
                    ? '章节目录 · ${_feed.length} 章 · $unread 未读'
                    : '${_feed.length} 件作品 · $unseen',
                style: const TextStyle(color: mint, fontSize: 14),
                maxLines: 1,
                overflow: TextOverflow.ellipsis)),
        shuffle,
        if (!_chapters)
          IconButton(
              tooltip: '显示封面',
              icon: const Icon(Icons.grid_view_rounded),
              onPressed: () => _changeLayout(list: false)),
        Tooltip(
            message: _chapters ? '搜索章节' : '查找作品',
            child: TextButton.icon(
                onPressed: _busy && !_appending ? null : _findTitle,
                icon: const Icon(Icons.search, size: 18),
                label: const Text('查找'))),
      ]);
    }
    return Row(children: [
      Expanded(
          child: Text('${_feed.length} 项 · $unseen',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: muted, fontSize: 13))),
      shuffle,
      if (_feed.worksOnly)
        IconButton(
            tooltip: '查找作品',
            icon: const Icon(Icons.search),
            onPressed: _busy && !_appending ? null : _findTitle),
      if (_feed.worksOnly && _feed.noCovers)
        IconButton(
            tooltip: '仅显示标题',
            icon: const Icon(Icons.list),
            onPressed: () => _changeLayout(list: true)),
      if (_feed.contents.visible)
        TextButton.icon(
            icon: const Icon(Icons.format_list_numbered, size: 18),
            label: Text('目录 ${_feed.contents.length}'),
            onPressed: () async {
              final list = _feed;
              final i = await chooseSection(context, list.contents);
              if (mounted && list == _feed && i != null && i < list.length) {
                await _open(i);
              }
            }),
      IconButton(
          tooltip: _compact ? '大图布局' : '紧凑布局',
          icon: Icon(_compact ? Icons.grid_view_rounded : Icons.apps_rounded,
              color: muted),
          onPressed: () => _changeLayout(compact: !_compact))
    ]);
  }

  Widget _footer() {
    if (_problem case final problem?) {
      return RetryWindow(problem, builder: (context, paused) {
        final canRepair =
            widget.repair != null && _moreFailed && _feed.next != null;
        final needsBrowser = problem is PageMismatch && problem.needsBrowser;
        final mismatch = problem is PageMismatch;
        return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(children: [
              Text(_moreFailed ? '下一页暂未读到，前面的内容已保留' : '刷新失败，保留当前页面',
                  style: const TextStyle(color: rose)),
              Text(subscriptionIssue(problem, _moreFailed ? '下一页' : '首页'),
                  textAlign: TextAlign.center),
              Wrap(alignment: WrapAlignment.center, children: [
                if (!paused && _moreFailed && _feed.directions != null)
                  TextButton.icon(
                      onPressed: _chooseDirection,
                      icon: const Icon(Icons.alt_route),
                      label: const Text('换个翻页方向')),
                if (canRepair && mismatch && !needsBrowser)
                  FilledButton.tonalIcon(
                      onPressed: _following,
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('只重选后续页')),
                if (browserAvailable && !paused)
                  TextButton.icon(
                      onPressed: () => _readRendered(more: _moreFailed),
                      icon: const Icon(Icons.public),
                      label: const Text('从原网页读取')),
                if (canRepair && (!mismatch || needsBrowser))
                  TextButton(
                      onPressed: _following, child: const Text('重选后续页，保留首页')),
                TextButton.icon(
                    onPressed: paused
                        ? null
                        : () => _load(more: _moreFailed, refresh: !_moreFailed),
                    icon: const Icon(Icons.refresh),
                    label: Text(paused ? '等待网站恢复' : '重试')),
              ])
            ]));
      });
    }
    if (_fetching) {
      return const Center(
          child: SizedBox.square(
              dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)));
    }
    return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text('已读 ${_feed.pagesRead} 页 · ${_feed.length} 项',
          style: const TextStyle(color: muted, fontSize: 13)),
      if (_feed.stop case final reason?)
        Text(reason.label,
            style: const TextStyle(color: muted), textAlign: TextAlign.center),
      if (_feed.directions != null)
        FilledButton.tonalIcon(
            onPressed: _busy ? null : _chooseDirection,
            icon: const Icon(Icons.alt_route),
            label: Text(_feed.next == null ? '指定下一页' : '换个翻页方向')),
      if (_feed.next != null)
        TextButton.icon(
            onPressed: _nextPage,
            icon: const Icon(Icons.expand_more),
            label: const Text('加载下一页'))
      else
        TextButton.icon(
            onPressed: () => _scroll.animateTo(0,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOut),
            icon: const Icon(Icons.vertical_align_top),
            label: const Text('回到顶部')),
      if (browserAvailable &&
          (_feed.stop == StopReason.dynamic ||
              _feed.stop == StopReason.uncertain))
        TextButton.icon(
            onPressed: () => _readRendered(),
            icon: const Icon(Icons.public),
            label: const Text('从原网页继续读取')),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final loading = _feed.pagesRead == 0;
    final entry = _session.entrance;
    if (!_manualEntrance &&
        entry != null &&
        widget.skipped.length < 3 &&
        !widget.skipped.contains(entry.identity) &&
        entry.identity != sequenceIdentity(widget.url)) {
      return Gallery(entry.url, widget.title,
          key: ValueKey(entry.url),
          report: widget.report,
          album: _album,
          detail: true,
          preview: _preview,
          plan: _childPlan,
          repair: widget.repair == null ? null : _revise,
          savedCopy: widget.savedCopy,
          changeChapter: widget.changeChapter,
          nextChapter: widget.nextChapter,
          chapterShown: widget.chapterShown,
          continueChapter: widget.continueChapter,
          skipped: {...widget.skipped, sequenceIdentity(widget.url)},
          showEntrance: () {
        if (mounted) setState(() => _manualEntrance = true);
      });
    }
    // Autoplay only when opening a work or a deliberately selected video.
    // An unconfigured website may have an incidental or promotional clip.
    if (widget.showEntrance == null &&
        _session.formats.isEmpty &&
        _session.unavailable.isEmpty &&
        _plan.current.stage == Stage.films &&
        _feed.length == 1 &&
        _feed.entries.single.kind == Kind.video &&
        _feed.next == null) {
      final movie = _feed.entries.single;
      return Playback(movie.withLabel(widget.title), _feed.originOf(movie),
          album: _album, plan: _plan, report: widget.report);
    }
    // A one-panel web page should not require a fresh tap after every turn.
    // Use the first page's layout so an append never replaces the reader.
    if (!loading &&
        _session.formats.isEmpty &&
        _session.unavailable.isEmpty &&
        !_chapterGrid &&
        (_chapterBody ||
            _feed.startsWithSinglePanel &&
                _feed.entries.first.kind == Kind.image)) {
      if (_started[_feed] == null) {
        if (_session.locating || _session.canLocate) return _pendingPosition();
        final previous = _session.resumeIndex;
        _started[_feed] =
            (widget.continueChapter || _feed.startsWithSinglePanel) &&
                    previous > 0
                ? previous
                : 0;
      }
      final resume = _started[_feed]!;
      return Reader(_feed.entries, resume > 0 ? resume : 0, widget.url,
          onRead: _onRead,
          resume: widget.continueChapter ? _session.place : null,
          key: ObjectKey(_feed),
          browserPreview: _preview,
          contents: _feed.contents,
          startAsStrip: _chapterBody,
          changeChapter: widget.changeChapter,
          nextChapter: widget.nextChapter,
          repairPanel:
              widget.repair != null && _plan.current.stage == Stage.panels
                  ? _revise
                  : null,
          originOf: _feed.originOf,
          routeFor: _session.routeFor,
          chooseDirection: _feed.directions == null ? null : _chooseDirection,
          repairMore: widget.repair == null ? null : _following,
          title: widget.title,
          panelPlan: _childPlan,
          album: _album,
          report: widget.report,
          options: _actions(),
          stop: _feed.stop,
          autoMore: _feed.automatic && !_browserTurn,
          browserTurn: _browserTurn,
          more: _feed.next == null ? null : _nextPage,
          fetching: _fetching,
          failed: _moreFailed);
    }
    final resumeAt = _session.resumeIndex;
    final width = MediaQuery.sizeOf(context).width;
    final cols = _layout.columns(width);
    return Scaffold(
        floatingActionButton: ValueListenableBuilder<bool>(
            valueListenable: _showTop,
            builder: (_, shown, __) => shown
                ? FloatingActionButton.small(
                    heroTag: null,
                    tooltip: '回到顶部',
                    onPressed: () => _scroll.animateTo(0,
                        duration: const Duration(milliseconds: 320),
                        curve: Curves.easeOut),
                    child: const Icon(Icons.vertical_align_top))
                : const SizedBox.shrink()),
        appBar: AppBar(
          titleSpacing: 2,
          title:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 17)),
            Text(widget.url.host,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: muted, fontSize: 12, fontWeight: FontWeight.w400)),
          ]),
          actions: [
            if (widget.album != null) MarkButtons(_album!),
            _actions(),
          ],
        ),
        body: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _session.holdOrder(),
            child: SafeArea(
                child: loading && _problem != null
                    ? PageLoadError(
                        error: _problem!,
                        editUrl: widget.repair == null ? null : _repair,
                        editLabel: '重选这一层',
                        browseLabel: '从原网页读取',
                        browse: () => _readRendered(),
                        retry: () => _load(refresh: true))
                    : Column(children: [
                        if (loading || _fetching && !_appending)
                          const LinearProgressIndicator(minHeight: 2),
                        _catalogState(),
                        if (_session.formats.isNotEmpty) _formats(),
                        if (!_feed.titles.empty)
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.filter_list, color: mint),
                            title: Text(_feed.length == 0
                                ? '已读内容里没有符合条件的作品'
                                : '按标题隐藏了 ${_feed.hidden} 项'),
                            trailing: _canFilter
                                ? TextButton(
                                    onPressed: _busy ? null : _titles,
                                    child: const Text('改筛选'))
                                : null,
                          ),
                        if (_session.unavailable.isNotEmpty)
                          _unavailableReadings(),
                        Padding(
                            padding: const EdgeInsets.only(left: 16, right: 4),
                            child: loading
                                ? const Align(
                                    alignment: Alignment.centerLeft,
                                    child: SizedBox(
                                        height: 48,
                                        child: Center(
                                            widthFactor: 1,
                                            child: Text('正在读取内容…',
                                                style:
                                                    TextStyle(color: muted)))))
                                : _toolbar()),
                        if (_feed.notes.isNotEmpty && !loading)
                          ListTile(
                              dense: true,
                              onTap: _details,
                              title: Text(_feed.notes.first.label,
                                  style: const TextStyle(color: muted)),
                              trailing: widget.repair == null
                                  ? null
                                  : TextButton(
                                      onPressed: _repair,
                                      child: const Text('调整范围'))),
                        Expanded(
                            child: RefreshIndicator(
                          onRefresh: () => _load(refresh: true),
                          child: CustomScrollView(
                              key: PageStorageKey<Object>(_layout.position),
                              controller: _scroll,
                              cacheExtent: 140,
                              physics: const AlwaysScrollableScrollPhysics(),
                              slivers: [
                                if (_session.locating || _session.canLocate)
                                  SliverToBoxAdapter(child: _findPlaceTile())
                                else if (resumeAt > 0 ||
                                    resumeAt == 0 && _chapters)
                                  SliverToBoxAdapter(child: _resume(resumeAt)),
                                if (_textList)
                                  SliverFixedExtentList(
                                      itemExtent: _rowHeight,
                                      delegate: SliverChildBuilderDelegate(
                                          (_, i) => _chapter(i),
                                          childCount: _feed.length))
                                else
                                  SliverPadding(
                                      padding: EdgeInsets.symmetric(
                                          horizontal: _compact ? 6 : 12),
                                      sliver: SliverGrid(
                                        gridDelegate:
                                            SliverGridDelegateWithFixedCrossAxisCount(
                                                crossAxisCount: cols,
                                                childAspectRatio:
                                                    _compact ? 0.8 : 0.71,
                                                crossAxisSpacing:
                                                    _compact ? 5 : 10,
                                                mainAxisSpacing:
                                                    _compact ? 5 : 12),
                                        delegate: SliverChildBuilderDelegate(
                                            (_, i) => loading
                                                ? DecoratedBox(
                                                    decoration: BoxDecoration(
                                                        color: panel,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(14)))
                                                : _card(i),
                                            childCount: loading
                                                ? cols * 3
                                                : _feed.length),
                                      )),
                                if (!loading)
                                  SliverToBoxAdapter(
                                      child: Padding(
                                          padding: const EdgeInsets.all(18),
                                          child: _footer())),
                              ]),
                        ))
                      ]))));
  }
}

class _MediaTile extends StatelessWidget {
  final Saved saved;
  final bool compact;
  final VoidCallback onOpen;
  const _MediaTile(
      {super.key,
      required this.saved,
      required this.compact,
      required this.onOpen});
  @override
  Widget build(BuildContext context) {
    final item = saved.item;
    final album = item.kind == Kind.album;
    return Material(
        color: panel,
        borderRadius: BorderRadius.circular(compact ? 10 : 16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
            onTap: onOpen,
            onLongPress: () => showModalBottomSheet<void>(
                context: context,
                builder: (_) => SafeArea(
                    child: ListTile(
                        title: Text(item.label,
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                        trailing: MarkButtons(saved)))),
            child: Stack(fit: StackFit.expand, children: [
              if (item.kind == Kind.video && item.cover != item.url)
                _cover(saved),
              if (item.kind == Kind.video)
                const Icon(Icons.play_circle_fill_rounded,
                    size: 52, color: mint)
              else
                _cover(saved),
              Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                      child: DecoratedBox(
                          decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                Colors.transparent,
                                Color(0xb8000000)
                              ])),
                          child: Padding(
                              padding: EdgeInsets.fromLTRB(compact ? 7 : 11,
                                  album ? 30 : 16, 8, compact ? 6 : 10),
                              child: Text(
                                  item.kind == Kind.video
                                      ? '视频 · ${item.label}'
                                      : item.label,
                                  maxLines: compact ? 1 : 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: compact ? 12 : 14,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white)))))),
              Positioned(
                  top: 7,
                  left: 7,
                  right: 7,
                  child: IgnorePointer(
                      child: ListenableBuilder(
                          listenable: library,
                          builder: (context, _) {
                            final seen = library.seen(item);
                            final liked = library.has(Mark.liked, item.url);
                            final pinned = library.has(Mark.saved, item.url);
                            if (!seen && !liked && !pinned) {
                              return const SizedBox.shrink();
                            }
                            return Align(
                                alignment: Alignment.topLeft,
                                child: DecoratedBox(
                                    decoration: BoxDecoration(
                                        color: Colors.black54,
                                        borderRadius:
                                            BorderRadius.circular(14)),
                                    child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 4),
                                        child: Wrap(spacing: 4, children: [
                                          if (seen)
                                            const Icon(Icons.check_rounded,
                                                semanticLabel: '已看',
                                                color: Colors.white,
                                                size: 15),
                                          if (pinned)
                                            const Icon(Icons.bookmark_rounded,
                                                semanticLabel: '已收藏',
                                                color: mint,
                                                size: 15),
                                          if (liked)
                                            const Icon(Icons.favorite_rounded,
                                                semanticLabel: '已点赞',
                                                color: rose,
                                                size: 15),
                                        ]))));
                          })))
            ])));
  }
}

class _TitleSearch extends StatefulWidget {
  final ReadSession session;
  final FeedSequence source;
  final bool chapters;
  const _TitleSearch(this.session, this.source, {required this.chapters});

  @override
  State<_TitleSearch> createState() => _TitleSearchState();
}

class _TitleSearchState extends State<_TitleSearch>
    with _LookupState<_TitleSearch> {
  @override
  ReadSession get owner => widget.session;
  @override
  FeedSequence get directory => widget.source;
  @override
  bool get chapterNames => widget.chapters;
  @override
  Widget build(BuildContext context) {
    final matches = rows;
    final count = matches?.length ?? directory.length;
    return Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: FractionallySizedBox(
            heightFactor: 0.9,
            child: Column(children: [
              Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: TextField(
                      autofocus: true,
                      autocorrect: false,
                      onChanged: edit,
                      decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search),
                          hintText: widget.chapters ? '章节名或编号，如 #12' : '输入作品名',
                          suffixIcon: IconButton(
                              tooltip: '关闭',
                              icon: const Icon(Icons.close),
                              onPressed: () => Navigator.pop(context))))),
              Expanded(
                  child: count == 0
                      ? const Center(child: Text('已加载的目录里没有匹配项'))
                      : ListView.builder(
                          key: ValueKey(query),
                          itemCount: count,
                          itemBuilder: (_, i) {
                            final entry = directory.entries[matches?[i] ?? i];
                            return ListTile(
                                title: Text(entry.label,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis),
                                trailing: Icon(library.seen(entry)
                                    ? Icons.check_circle_outline
                                    : Icons.chevron_right),
                                onTap: () {
                                  leave();
                                  Navigator.pop(context, entry.url);
                                });
                          })),
              searchFooter(),
            ])));
  }
}

Future<void> openPage(BuildContext context, Widget screen) async {
  if (screen is Gallery && directVideo(screen.url)) {
    screen = Playback(
        Entry(screen.url, screen.url, screen.title, Kind.video), screen.url,
        report: screen.report);
  }
  if (screen is Reader && screen.items[screen.start].kind == Kind.video) {
    screen = Playback(screen.items[screen.start], screen.ref,
        album: screen.album, report: screen.report);
  }
  await pushScreen(context, screen);
}
