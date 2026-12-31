import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart'
    show Clipboard, MethodChannel, MissingPluginException, PlatformException;
import 'subscriptions.dart';
import 'brand.dart';
import 'updates.dart';
import 'catalog_index.dart';
import 'batch_planner.dart';
import 'engine/menu_survey.dart';
import 'browser.dart';
import 'storage/domain_vault.dart';
import 'checks.dart';
import 'parser.dart';
import 'photo.dart';
import 'pages.dart';
import 'library.dart';
import 'common_ui.dart';
import 'teach_page.dart';
import 'editor.dart';
import 'gallery.dart';
import 'reader.dart';

part 'home_components.dart';
part 'home_collections.dart';
part 'domain_screen.dart';
part 'source_picker.dart';
part 'add_source.dart';
part 'intake_memory.dart';
part 'enrollment.dart';
part 'manage_feed.dart';
part 'subscription_manager.dart';
part 'batch.dart';
part 'discover.dart';
part 'section_bundle.dart';

class Home extends StatefulWidget {
  final Future<Source> Function(Uri) read;
  const Home({super.key, this.read = readPage});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  late Subscriptions storage;
  Map<String, String> get subs => ready ? storage.sites : const {};
  Map<String, ReadPlan> get plans => storage.plans;
  FeedFilter _filter = FeedFilter.all;
  String _group = FeedCollections.all;
  String? _indexedGroup;
  String? _importError;
  CatalogIndex? _index;
  Object? _indexed;
  CatalogIndex get _catalogIndex {
    final selected = _searching ? FeedCollections.all : _group;
    if (!identical(_indexed, subs) ||
        _index == null ||
        _indexedGroup != selected) {
      _indexed = subs;
      _indexedGroup = selected;
      _index = CatalogIndex(
          ready
              ? storage.active
                  .where((f) => storage.collections.includes(f.key, selected))
              : const <Feed>[],
          status,
          pinned: ready ? storage.collections.pinned : null);
    }
    return _index!;
  }

  bool _checking = false;
  Cancellation? _checkJob;
  int _run = 0, _done = 0, _total = 0;

  bool live(String url) => storage.inSite(url);
  final _reports = <String, ({String revision, ReadReport status})>{};
  ReadReport status(String url) {
    final pending = _reports[url];
    if (pending != null && pending.revision == storage.revision(url)) {
      return pending.status;
    }
    return storage.status(url) ?? const ReadReport(Evidence.draft);
  }

  Future<void>? _flushing;
  Future<void> _flushReports() {
    if (_reports.isEmpty) return Future.value();
    return _flushing ??= _drainReports().whenComplete(() => _flushing = null);
  }

  Future<void> _drainReports() async {
    try {
      while (_reports.isNotEmpty) {
        final batch = {..._reports};
        await storage.updateReports(batch);
        // A newer result for the same feed can arrive during the write.
        for (final pair in batch.entries) {
          if (_reports[pair.key] == pair.value) _reports.remove(pair.key);
        }
      }
      _index = null;
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: const Text('读取状态仅保留在本次会话中，订阅未受影响。'),
            action: SnackBarAction(
                label: '重试',
                onPressed: () {
                  if (mounted) unawaited(_flushReports());
                })));
      }
    }
  }

  Future<void> _original(String url) async {
    FocusScope.of(context).unfocus();
    try {
      await openOriginal(Uri.parse(url));
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _check() async {
    if (_checking) {
      _checkJob?.cancel();
      _run++;
      setState(() => _checking = false);
      await _flushReports();
      return;
    }
    final id = ++_run;
    final job = _checkJob = Cancellation();
    final feeds = {
      for (final u in subs.keys)
        if (storage.collections.includes(u, _group) &&
            !live(u) &&
            plans[u] != null &&
            !plans[u]!.needsBrowser)
          u: plans[u]!
    };
    final revisions = {
      for (final key in feeds.keys) key: storage.revision(key)!
    };
    if (feeds.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('原站直读栏目不做后台检测')));
      return;
    }
    if (feeds.length < _catalogIndex.entries.length) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('跳过需要打开浏览器的栏目')));
    }
    setState(() {
      _checking = true;
      _done = 0;
      _total = feeds.length;
    });
    try {
      await checkFeeds(
          feeds,
          (url, result) {
            if (!mounted || id != _run) return;
            setState(() {
              if (subs.containsKey(url) &&
                  storage.revision(url) == revisions[url] &&
                  result.supersedes(status(url))) {
                _reports[url] = (revision: revisions[url]!, status: result);
                _index = null;
              }
              _done++;
            });
          },
          stopped: () => !mounted || id != _run,
          check: (url, rule) {
            // A queued check may outlive a subscription removed in the meantime.
            if (storage.archived.containsKey('$url')) {
              return Future.value(status('$url'));
            }
            return checkFeed(url, rule, cancel: job);
          });
    } finally {
      if (mounted && id == _run) {
        setState(() => _checking = false);
        await _flushReports();
      }
    }
  }

  String? error;
  static const _share = MethodChannel('local.picflow/share');
  bool _reviewingShare = false;
  bool _readNotice = false;
  Future<void> _receiveShare() async {
    if (!mounted || !ready || _reviewingShare) return;
    _reviewingShare = true;
    try {
      while (mounted) {
        final text = await _share.invokeMethod<String>('take');
        if (!mounted || text == null) return;
        await edit(null, text);
      }
    } on MissingPluginException {
      // The share target is optional on non-Android platforms.
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('分享内容读取失败，请手动粘贴链接')));
      }
    } finally {
      _reviewingShare = false;
    }
  }

  bool ready = false;
  bool _booting = false, _canExport = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  Future<void> load() async {
    if (_booting || ready) return;
    _booting = true;
    _canExport = false;
    try {
      final dir = await getApplicationSupportDirectory();
      storage = Subscriptions(dir);
      _canExport = true;
      await Future.wait(
          [storage.load(), library.load(File('${dir.path}/library.json'))]);
      await _importStaged();
      if (storage.sites.isNotEmpty && storage.sites.length <= 10) {
        _expanded.add(Uri.parse(storage.sites.keys.first).host);
      }
      error = null;
      ready = true;
      if (mounted && Platform.isAndroid) {
        _share.setMethodCallHandler((call) async {
          if (call.method == 'ready') unawaited(_receiveShare());
        });
        unawaited(_receiveShare());
        if (Updates.enabled) unawaited(Updates.start(context));
      }
    } catch (e) {
      error = '本地订阅读取失败，原文件已保留。';
    } finally {
      _booting = false;
    }
    if (mounted) setState(() {});
  }

  Future<void> _domains() async {
    await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => _DomainScreen(storage,
              add: ready ? (host) => edit(null, 'https://$host/') : null,
              pick: _pickSources,
              open: _openFeed,
              manage: (key) => edit(key)),
        ));
    if (mounted) setState(() {});
  }

  Future<void> _manage(
      {bool archived = false, Set<String> visible = const {}}) async {
    FocusScope.of(context).unfocus();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final selected = [
      if (_group != FeedCollections.all) _group,
      if (_filter.label case final label?) label,
    ];
    final scope = _searching || archived || selected.isEmpty
        ? null
        : selected.join(' · ');
    final change = await Navigator.push<_SubscriptionChange>(
        context,
        MaterialPageRoute(
            builder: (_) => _SubscriptionManager(storage,
                archived: archived || subs.isEmpty,
                query: _query,
                visible: visible,
                scope: scope)));
    if (!mounted || change == null) return;
    await _move(change.urls, restore: change.restore);
  }

  Future<void> _remove(Iterable<String> urls) async {
    FocusScope.of(context).unfocus();
    final feeds = {
      for (final key in urls)
        if (subs.containsKey(key)) key: subs[key]!
    };
    if (feeds.isEmpty) return;
    final ok = await _confirmSubscriptions(context, feeds);
    if (ok && mounted) await _move(feeds.keys);
  }

  Future<void> _move(Iterable<String> urls,
      {bool restore = false, List<String>? undoOrder}) async {
    final messenger = ScaffoldMessenger.of(context);
    final before = restore ? null : subs.keys.toList(growable: false);
    final Set<String> changed;
    try {
      changed = await storage.setArchived(urls,
          value: !restore, undoOrder: undoOrder);
    } catch (_) {
      if (mounted) {
        setState(() {});
        messenger
            .showSnackBar(const SnackBar(content: Text('保存失败，订阅未更改。请检查手机存储。')));
      }
      return;
    }
    if (!mounted || changed.isEmpty) return;
    _handoff.clear();
    final reveal = restore && undoOrder == null;
    if (reveal || subs.isEmpty) _top();
    setState(() {
      if (!storage.collections.counts.containsKey(_group)) {
        _group = FeedCollections.all;
        _filter = FeedFilter.all;
      }
      if (reveal || subs.isEmpty) {
        _group = FeedCollections.all;
        _searching = false;
        _query = '';
        _filter = FeedFilter.all;
      }
      if (reveal && changed.length == 1) {
        _expanded.add(Uri.parse(changed.single).host);
      }
    });
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text('已${restore ? "恢复" : "移除"} ${changed.length} 个订阅'),
          action: restore
              ? null
              : SnackBarAction(
                  label: '撤销',
                  onPressed: () {
                    if (mounted) {
                      _move(changed, restore: true, undoOrder: before);
                    }
                  })));
  }

  void _published(List<Feed> updates, {String? replacing, bool focus = true}) {
    setState(() {
      if (replacing != null) _reports.remove(replacing);
      if (focus) {
        _group = FeedCollections.all;
        _filter = FeedFilter.all;
        _query = '';
        _searching = false;
        _expanded.addAll(updates.map((e) => e.url.host));
      }
    });
    if (replacing == null && focus) _top();
  }

  final _scroll = ScrollController();
  final _intake = _IntakeMemory();
  final _handoff = PreviewSlot();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _handoff.clear();
      library.flushVisits();
      if (ready) unawaited(_flushReports());
    }
  }

  @override
  void didHaveMemoryPressure() => _releasePages();

  void _releasePages() {
    _intake.clear();
    _handoff.clear();
    pages.clear();
  }

  @override
  void dispose() {
    _intake.dispose();
    _handoff.clear();
    WidgetsBinding.instance.removeObserver(this);
    library.flushVisits();
    _checkJob?.cancel();
    if (ready) unawaited(_flushReports());
    if (Platform.isAndroid) _share.setMethodCallHandler(null);
    _scroll.dispose();
    super.dispose();
  }

  void _switchGroup(String name) {
    setState(() {
      _group = name;
      _filter = FeedFilter.all;
      _expanded.clear();
    });
    _top();
  }

  void _updateExpansion(CatalogRows rows, bool expanded) {
    setState(() {
      if (expanded) {
        _expanded.clear();
      } else {
        _expanded.addAll(rows.groups.map((g) => g.host));
      }
    });
  }

  void _pinChanged(bool wasPinned) {
    setState(() {
      _index = null;
    });
    if (!wasPinned) _top();
  }

  void _top() {
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
  }

  void _search() {
    _top();
    setState(() {
      _searching = !_searching;
      _query = '';
    });
  }

  String _query = '';
  bool _searching = false;
  final _expanded = <String>{};

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !_searching,
      onPopInvoked: (popped) {
        if (!popped && _searching) _search();
      },
      child: _catalog(context));

  Widget _catalog(BuildContext context) {
    final catalog = _catalogIndex;
    final liveCount = catalog.live,
        availableCount = catalog.usable,
        repairCount = catalog.repair;
    final rows =
        catalog.view(_searching ? FeedFilter.all : _filter, _query, _expanded);
    return Scaffold(
      body: SafeArea(
          child: Center(
              child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: CustomScrollView(
            controller: _scroll,
            key: const PageStorageKey('home'),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverAppBar(
                floating: true,
                pinned: _searching,
                primary: false,
                automaticallyImplyLeading: false,
                titleSpacing: 16,
                toolbarHeight: 72,
                title: _searching
                    ? TextField(
                        autofocus: true,
                        decoration: const InputDecoration(
                            isDense: true,
                            prefixIcon: Icon(Icons.search),
                            hintText: '搜索栏目或域名'),
                        onChanged: (q) {
                          _top();
                          setState(() => _query = q.trim().toLowerCase());
                        })
                    : const BrandButton(),
                actions: [
                  if ((ready || error != null && _canExport) && !_searching)
                    PopupMenuButton<String>(
                        tooltip: '域名备份与本地数据',
                        icon: const Icon(Icons.tune_rounded),
                        onSelected: (item) {
                          if (item == 'updates') {
                            showUpdateSettings(context);
                          } else if (item == 'domains') {
                            _domains();
                          } else {
                            _localSettings(context, _releasePages);
                          }
                        },
                        itemBuilder: (_) => [
                              if (Updates.enabled)
                                const PopupMenuItem(
                                    value: 'updates', child: Text('检查更新与隐私')),
                              const PopupMenuItem(
                                  value: 'domains', child: Text('域名备份')),
                              if (ready)
                                const PopupMenuItem(
                                    value: 'local', child: Text('已看记录与缓存')),
                            ]),
                  if (ready && subs.isNotEmpty)
                    IconButton(
                        tooltip: _searching ? '关闭搜索' : '搜索订阅',
                        icon: Icon(
                            _searching ? Icons.close : Icons.search_rounded),
                        onPressed: _search),
                  if (!_searching && subs.isNotEmpty)
                    if (_compact)
                      IconButton.filled(
                        style: IconButton.styleFrom(
                            foregroundColor: const Color(0xff211b49)),
                        tooltip: '添加网站',
                        onPressed: ready ? () => edit() : null,
                        icon: const Icon(Icons.add_rounded),
                      )
                    else
                      Center(
                          child: FilledButton.icon(
                              onPressed: ready ? () => edit() : null,
                              icon: const Icon(Icons.add_rounded, size: 19),
                              label: const Text('添加网站'),
                              style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 39),
                                  shape: const StadiumBorder(),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12)))),
                  const SizedBox(width: 16),
                ],
              ),
              SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                  sliver: SliverToBoxAdapter(
                      child: Column(children: [
                    if (error != null)
                      Text(error!, style: const TextStyle(color: rose)),
                    if (error != null)
                      Wrap(children: [
                        TextButton(onPressed: load, child: const Text('重试')),
                        if (_canExport)
                          TextButton(
                              onPressed: _domains, child: const Text('导出域名备份')),
                      ]),
                    if (ready &&
                        !_searching &&
                        storage.unreadable > 0 &&
                        !_readNotice)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('已隔离 ${storage.unreadable} 条异常记录'),
                        subtitle: const Text('其余订阅可继续使用。点此查看待重建的域名。'),
                        onTap: _domains,
                        trailing: IconButton(
                          tooltip: '本次关闭提示',
                          icon: const Icon(Icons.close),
                          onPressed: () => setState(() => _readNotice = true),
                        ),
                      ),
                    if (ready && !_searching && storage.backupPending)
                      ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('域名备份需要处理'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _domains),
                    if (!ready && error == null)
                      const LinearProgressIndicator(),
                    if (ready && !_searching) _LibraryShortcuts(_releasePages),
                    if (!_searching) const SizedBox(height: 16),
                    if (_importError != null)
                      ListTile(
                          title: Text(_importError!,
                              style: const TextStyle(color: rose))),
                    if (subs.isNotEmpty)
                      _heading(rows.groups.length, rows.count, liveCount,
                          () => _manage(visible: rows.visible)),
                    if (!_searching && ready && subs.isNotEmpty) ...[
                      if (storage.collections.counts
                              .containsKey(FeedCollections.imported) ||
                          subs.length > 10)
                        _groupBar(rows),
                      if (availableCount > 0 ||
                          liveCount > 0 ||
                          repairCount > 0 ||
                          _filter != FeedFilter.all)
                        _FilterBar(
                            counts: {
                              FeedFilter.all: catalog.entries.length,
                              if (liveCount < catalog.entries.length ||
                                  _filter == FeedFilter.available)
                                FeedFilter.available: availableCount,
                              if (repairCount > 0 ||
                                  _filter == FeedFilter.repair)
                                FeedFilter.repair: repairCount,
                              if (liveCount > 0 || _filter == FeedFilter.live)
                                FeedFilter.live: liveCount,
                            },
                            selected: _filter,
                            select: (value) => setState(() => _filter = value)),
                    ],
                    if (_checking)
                      LinearProgressIndicator(
                          value: _done / _total, minHeight: 2),
                  ]))),
              if (ready && subs.isEmpty && !_searching)
                SliverToBoxAdapter(
                    child: _FirstSubscription(
                        hosts: storage.domains.previous.hosts,
                        add: () => edit(),
                        pick: _oldSite))
              else if (ready && rows.groups.isEmpty)
                SliverToBoxAdapter(
                    child: Padding(
                        padding: const EdgeInsets.all(26),
                        child: Text(
                            _filter == FeedFilter.live && !_searching
                                ? '暂无原站直读栏目'
                                : _filter == FeedFilter.available && !_searching
                                    ? '还没有显示过图片或播放过视频的栏目'
                                    : '找不到匹配的订阅',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: muted)))),
              if (ready)
                SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverList(
                        delegate: SliverChildBuilderDelegate((ctx, i) {
                      final row = rows[i];
                      final expanded = row.expanded, last = row.last;
                      final e = row.entry;
                      final header = e == null;
                      const r = Radius.circular(18);
                      return Padding(
                        key: ValueKey(e?.key ?? row.group.host),
                        padding: EdgeInsets.only(bottom: last ? 12 : 0),
                        child: Material(
                          color: header && expanded
                              ? const Color(0xff222231)
                              : panel,
                          borderRadius: BorderRadius.vertical(
                              top: header ? r : Radius.zero,
                              bottom: last ? r : Radius.zero),
                          clipBehavior: Clip.antiAlias,
                          child: e == null
                              ? _header(row.group, expanded)
                              : _feed(e),
                        ),
                      );
                    }, childCount: rows.length))),
              if (ready && storage.archived.isNotEmpty && !_searching)
                SliverToBoxAdapter(
                    child: Center(
                        child: TextButton.icon(
                            onPressed: () => _manage(archived: true),
                            icon: const Icon(Icons.restore, size: 18),
                            label: Text('已移除 · ${storage.archived.length}')))),
              const SliverToBoxAdapter(
                  child: Padding(
                      padding: EdgeInsets.fromLTRB(24, 14, 24, 36),
                      child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.lock_outline_rounded,
                                color: muted, size: 14),
                            SizedBox(width: 6),
                            Flexible(
                                child: Text('检测会直连各站，抽查图片或视频地址，结果仅存本机',
                                    style:
                                        TextStyle(color: muted, fontSize: 12))),
                          ]))),
            ]),
      ))),
    );
  }

  Widget _heading(int sites, int count, int liveCount, VoidCallback manage) {
    final check = _checking
        ? '停止 $_done/$_total'
        : _group == FeedCollections.all
            ? '检测全部'
            : '检测本组';
    final icon = Icon(
        _checking ? Icons.stop_circle_outlined : Icons.speed_rounded,
        size: 21,
        color: muted);
    return Row(children: [
      Expanded(
          child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
            Text(_searching ? '搜索结果' : '我的订阅',
                style:
                    const TextStyle(fontWeight: FontWeight.w800, fontSize: 21)),
            Text('$sites 站 · $count 项',
                style: const TextStyle(color: muted, fontSize: 13))
          ])),
      if (!_searching &&
          ready &&
          subs.isNotEmpty &&
          (liveCount < _catalogIndex.entries.length || _checking))
        IconButton(tooltip: check, onPressed: _check, icon: icon),
      if (ready && (subs.isNotEmpty || storage.archived.isNotEmpty))
        IconButton(
            tooltip: '批量管理',
            onPressed: manage,
            icon: const Icon(Icons.checklist_rounded, color: muted, size: 22)),
    ]);
  }

  Widget _header(CatalogGroup group, bool expanded) {
    final host = group.host;
    final entries = group.entries;
    final ok = group.usable;
    final summary = Text(
        ok > 0 ? '$ok/${entries.length} 可用' : '${entries.length} 项',
        style: TextStyle(color: ok > 0 ? _green : muted, fontSize: 12));
    final pinned = storage.collections.pinned(host);
    final tags = {
      for (final row in entries) ...storage.collections.labels(row.key)
    };
    final canAdd = !_searching;
    return InkWell(
      onLongPress: () => _remove(entries.map((e) => e.key)),
      onTap: _query.isNotEmpty
          ? null
          : () => setState(() {
                if (!_expanded.remove(host)) _expanded.add(host);
              }),
      child: Container(
          constraints: const BoxConstraints(minHeight: 62),
          padding:
              EdgeInsets.symmetric(horizontal: 14, vertical: canAdd ? 0 : 8),
          child: Row(children: [
            _SiteAvatar(host),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(host,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 15)),
                if (tags.isNotEmpty)
                  Text(tags.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: muted, fontSize: 12)),
                if (_compact) summary,
              ],
            )),
            const SizedBox(width: 6),
            if (!_compact) summary,
            if (canAdd) _siteMenu(group, pinned),
            if (_query.isEmpty)
              Icon(expanded ? Icons.expand_less : Icons.expand_more,
                  size: 20, color: muted)
          ])),
    );
  }

  bool get _compact =>
      MediaQuery.sizeOf(context).width <
      280 + MediaQuery.textScalerOf(context).scale(80);

  Widget _feed(CatalogEntry entry) {
    final e = entry.feed;
    final label = entry.status;
    final direct = e.original;
    return ListTile(
        dense: true,
        contentPadding: const EdgeInsets.only(left: 16, right: 4),
        minLeadingWidth: 10,
        horizontalTitleGap: 10,
        leading: Icon(direct ? Icons.language_rounded : Icons.circle,
            size: direct ? 16 : 7,
            color: direct
                ? mint
                : label.usable
                    ? _green
                    : label.evidence.needsAttention
                        ? rose
                        : muted),
        title: Text(e.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
        subtitle: direct && entry.qualifier == null
            ? null
            : Text(
                [
                  if (entry.qualifier != null) entry.qualifier!,
                  if (!direct) label.label
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: label.usable
                        ? _green
                        : label.evidence.needsAttention
                            ? rose
                            : muted,
                    fontSize: 12)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (direct)
            const Text('原站直读', style: TextStyle(color: muted, fontSize: 11)),
          if (browserAvailable && !direct)
            IconButton(
                key: ValueKey('original:${e.key}'),
                tooltip: '原网站',
                onPressed: () => _original(e.key),
                icon: const Icon(Icons.open_in_new_rounded,
                    size: 18, color: muted)),
          IconButton(
              tooltip: '管理订阅',
              icon: const Icon(Icons.more_horiz, color: muted),
              onPressed: () => edit(e.key)),
        ]),
        onLongPress: () => edit(e.key),
        onTap: () => _openFeed(e.key));
  }
}

class _LibraryShortcuts extends StatelessWidget {
  final VoidCallback releasePages;
  const _LibraryShortcuts(this.releasePages);
  static Future<void> _clear(BuildContext context) async {
    final choice = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('清除已看记录？'),
                content: const Text('将同时清除续读位置。收藏和点赞会保留，随机模式将重新从全部作品中抽取。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('取消')),
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('清除'))
                ]));
    if (choice == true) library.resetSeen();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: library,
      builder: (context, _) => Column(children: [
            Row(children: [
              for (final mark in Mark.values) ...[
                Expanded(
                    child: _QuickTile(
                        label: markName(mark),
                        value: '${library.count(mark)}',
                        color:
                            mark == Mark.saved ? const Color(0xffffc986) : rose,
                        icon: mark == Mark.saved
                            ? Icons.bookmark_rounded
                            : Icons.favorite_rounded,
                        action: () =>
                            openPage(context, CollectionScreen(mark)))),
                const SizedBox(width: 10)
              ],
              Expanded(
                  child: Semantics(
                      toggled: library.random,
                      button: true,
                      label: '随机模式',
                      child: _QuickTile(
                          label: '随机',
                          value: library.random ? '已开' : '已关',
                          color: mint,
                          icon: Icons.shuffle_rounded,
                          action: () => library.setRandom(!library.random))))
            ]),
            if (!library.remember)
              TextButton.icon(
                  onPressed: () => _localSettings(context, releasePages),
                  icon: const Icon(Icons.history_toggle_off),
                  label: const Text('已暂停记录浏览内容')),
            if (library.random)
              Row(children: [
                Expanded(
                    child: Text(
                        library.remember ? '只随机作品，图集内按原顺序' : '只随机作品，不记录新浏览',
                        style: const TextStyle(fontSize: 12, color: muted))),
                TextButton(
                    onPressed: () => _clear(context),
                    child: const Text('清除已看记录')),
              ]),
            if (library.error != null)
              ListTile(
                  title:
                      Text(library.error!, style: const TextStyle(color: rose)),
                  trailing: TextButton(
                      onPressed: library.retry, child: const Text('重试'))),
          ]));
}

Future<void> _forgetWebData(BuildContext context) async {
  final accepted = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('清理所有内置网页的数据？'),
      content: const Text('清理图流内置浏览器的 Cookie、网页缓存和网站存储。可能需要重新登录或验证。订阅和收藏保留。'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true), child: const Text('清理')),
      ],
    ),
  );
  if (accepted != true || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  Navigator.pop(context);
  try {
    await clearSiteData();
    if (messenger.mounted) {
      messenger.showSnackBar(const SnackBar(content: Text('已向系统提交网页数据清理请求')));
    }
  } on FormatException catch (e) {
    if (messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

Future<void> _localSettings(BuildContext context, VoidCallback releasePages) =>
    showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
            child: ListenableBuilder(
                listenable: library,
                builder: (_, __) => ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                        children: [
                          const Padding(
                              padding: EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 8),
                              child: Text('已看记录与缓存',
                                  style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold))),
                          SwitchListTile(
                              value: library.remember,
                              onChanged:
                                  library.locked ? null : library.setRemember,
                              title: const Text('记录已看内容'),
                              subtitle: const Text('本机记录已看内容和续读位置。暂停后保留已有记录。')),
                          ListTile(
                              title: const Text('清除已看和续读记录'),
                              leading: const Icon(Icons.history),
                              subtitle: const Text('收藏、点赞和订阅都保留'),
                              onTap: () => _LibraryShortcuts._clear(ctx)),
                          ListTile(
                              title: const Text('清理图集与图片缓存'),
                              leading:
                                  const Icon(Icons.cleaning_services_outlined),
                              subtitle:
                                  const Text('清除暂存链接、页面和图片。原网页的登录状态不受影响。'),
                              onTap: () {
                                releasePages();
                                photos.clear();
                                PaintingBinding.instance.imageCache.clear();
                                Navigator.pop(ctx);
                                ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content: Text('已清理图集与图片缓存')));
                              }),
                          if (browserAvailable)
                            ListTile(
                              leading: const Icon(Icons.cookie_outlined),
                              title: const Text('清理内置网页数据'),
                              subtitle: const Text('所有站点的 Cookie、网页缓存和网站存储'),
                              onTap: () => _forgetWebData(ctx),
                            ),
                          const Padding(
                              padding: EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 8),
                              child: Text(
                                  '订阅、收藏和点赞会记录网址。导出域名时只写站点名，不写网址路径或查询参数。',
                                  style: TextStyle(color: muted, fontSize: 13)))
                        ]))));
