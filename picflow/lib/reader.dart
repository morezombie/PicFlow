import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'browser.dart';
import 'parser.dart';
import 'photo.dart';
import 'pages.dart';
import 'reading_track.dart';
import 'inline_contents.dart';
import 'strip_reader.dart';
import 'media_origin.dart';
import 'library.dart';
import 'common_ui.dart';
import 'teach_page.dart';

part 'playback.dart';
part 'contents_picker.dart';
part 'reader_footer.dart';
part 'reading_ahead.dart';

typedef ChapterLink = ({String title, VoidCallback open});

class Reader extends StatefulWidget {
  final List<Entry> items;
  final int start;
  final Uri ref;
  final Uri Function(Entry)? originOf;
  final String title;
  final ReadPlan? panelPlan;
  final EditorPreview? browserPreview;
  final InlineContents? contents;
  final ReadingPlace? resume;
  final Saved? album;
  final VoidCallback? more, chooseDirection;
  final VoidCallback? repairMore, changeChapter;
  final ChapterLink? nextChapter;

  /// Only fired after visible media has actually decoded.
  final ValueChanged<ReadingSlot>? onRead;
  final bool startAsStrip;
  final Future<void> Function(ReadPlan)? repairPanel;
  final ReadPlan Function(Entry)? routeFor;
  final bool fetching, failed, autoMore, browserTurn;
  final StopReason? stop;
  final Widget? options;
  final ValueChanged<ReadReport>? report;
  const Reader(this.items, this.start, this.ref,
      {super.key,
      this.title = '',
      this.panelPlan,
      this.resume,
      this.browserPreview,
      this.contents,
      this.album,
      this.originOf,
      this.more,
      this.chooseDirection,
      this.repairMore,
      this.changeChapter,
      this.nextChapter,
      this.onRead,
      this.startAsStrip = false,
      this.repairPanel,
      this.routeFor,
      this.report,
      this.fetching = false,
      this.autoMore = true,
      this.browserTurn = false,
      this.stop,
      this.options,
      this.failed = false});
  @override
  State<Reader> createState() => _ReaderState();
}

class _ReaderState extends State<Reader> with WidgetsBindingObserver {
  late int index = widget.start;
  ReadingPlace? _resume;
  ReadingTrack _track = ReadingTrack();
  // Keep only geometry after an offscreen comic image has been evicted.
  final _ratios = <ReadingSlot, double>{};
  Cancellation _panelRequest = Cancellation();
  Object? _panelError;
  Uri _origin(Entry item) => widget.originOf?.call(item) ?? widget.ref;

  ReadPlan? _route(ReadingSlot slot) =>
      slot.plan ?? widget.routeFor?.call(slot.owner) ?? widget.panelPlan;

  Saved get selection {
    final slot = _track[index];
    final e = slot.pending ? slot.owner : slot.media;
    final label =
        widget.title.isEmpty ? e.label : '${widget.title} · ${e.label}';
    return Saved(e.withLabel(label), slot.origin, _route(slot));
  }

  @override
  void didUpdateWidget(Reader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.items, widget.items)) {
      // A segment can fill a gap before the current image. Retain its
      // identity, not the numeric position from the old presentation.
      final anchor = _track[index];
      final ready = <ReadingSlot>{};
      final ratios = <ReadingSlot, double>{};
      final previous = _recorded;
      _recorded = null;
      _prefetch.cancel();
      final update = widget.panelPlan == oldWidget.panelPlan
          ? _track.reconcile(oldWidget.items, widget.items, _origin, anchor,
              (from, to) {
              if (from.media.url != to.media.url) return;
              if (_ready.contains(from)) ready.add(to);
              if (_ratios[from] case final size?) ratios[to] = size;
              if (identical(previous, from)) _recorded = to;
            })
          : null;
      _ready
        ..clear()
        ..addAll(ready);
      _ratios
        ..clear()
        ..addAll(ratios);
      _track = update?.track ?? (ReadingTrack()..append(widget.items, _origin));
      final start = update?.index ??
          widget.items
              .indexWhere((row) => row.identity == anchor.owner.identity);
      zoomed = false;
      preview = null;
      if (update == null) _resume = anchor.expanded ? widget.resume : null;
      _resetViewport(start < 0 ? 0 : start);
      _visit(index, _direction);
      return;
    }
    final count = _track.length;
    _track.append(widget.items, _origin);
    if (count != _track.length) _warmNeighbor();
  }

  Future<void> _resolve(int n, ReadingSlot slot, Cancellation cancel,
      {bool visible = false, bool refresh = false}) async {
    try {
      final plan = widget.panelPlan;
      if (plan == null) throw const FormatException('请重新选择逐页图片的范围');
      final key = slot.key(plan);
      final page = visible
          ? await readVisiblePage(key, collectVisible, cancel,
              extending: slot.continuation != null)
          : (refresh ? null : widget.browserPreview?.lookup(key)) ??
              await pages.load(key, cancel: cancel, refresh: refresh);
      if (!mounted ||
          n != index ||
          cancel.cancelled ||
          page == null ||
          !identical(slot, _track[n])) return;
      final place = _resume;
      if (place != null && place.hasFrame && place.includes(slot.owner)) {
        final more = visible
            ? const <AlbumPage>[]
            : await _track.followMarker(page, place, cancel);
        if (!mounted || n != index || cancel.cancelled) return;
        _resume = null;
        _expand(n, slot, page, ahead: more, marker: place);
      } else {
        _expand(n, slot, page);
      }
    } on Abandoned {
      return;
    } catch (e) {
      if (!mounted || n != index || cancel.cancelled) return;
      setState(() => _panelError = e);
    }
  }

  void _expand(int n, ReadingSlot slot, AlbumPage page,
      {List<AlbumPage> ahead = const [], ReadingPlace? marker}) {
    final oldCount = _track.length;
    var end = _track.expand(n, slot, page);
    for (final part in ahead) {
      if (end >= _track.length) break;
      final next = _track[end];
      if (!next.pending ||
          next.group != slot.group ||
          !_track.canExpand(next, part)) break;
      end = _track.expand(end, next, part);
    }
    if (_strip && n < _anchor && _track.length != oldCount) _anchor = n;
    if (marker != null) {
      for (var i = n; i < end; i++) {
        if (!marker.shows(_track[i].media)) continue;
        if (i != n) _resetViewport(i);
        break;
      }
    }
    setState(() {
      preview = null;
      _panelError = null;
    });
    _visit(index, 1);
  }

  Future<void> _correctPanel(ReadingSlot slot) async {
    final save = widget.repairPanel;
    final base = widget.panelPlan;
    if (save == null || base == null) return;
    _panelRequest.cancel();
    _prefetch.cancel();
    final key = slot.key(base);
    final repair = await Navigator.push<ContinuationResult>(
        context,
        MaterialPageRoute(
            builder: (_) => ContinuationEditor(
                key.url, slot.origin, base.prefer(key.plan.branch), save,
                captured: pages.repairSample(key),
                panelBody: slot.continuation == null,
                accepts: (sample) => _track.canExpand(slot, sample))));
    if (!mounted || repair == null || _track[index] != slot) return;
    _expand(index, slot, repair.page);
  }

  Future<void> _retryPanel(int n, ReadingSlot slot,
      {bool visible = false}) async {
    if (!mounted || n != index || !identical(_track[n], slot)) return;
    final previous = _panelError;
    _panelRequest.cancel();
    _prefetch.cancel();
    final signal = _panelRequest = Cancellation();
    setState(() => _panelError = null);
    await _resolve(n, slot, signal, visible: visible, refresh: true);
    if (mounted &&
        !signal.cancelled &&
        n == index &&
        identical(_track[n], slot) &&
        _panelError == null) {
      // Dismissing the native window restores the same retry card.
      setState(() => _panelError = previous);
    }
  }

  Widget _placeholder(int n, ReadingSlot slot) {
    final error = _panelError;
    if (n != index || error == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return PageLoadError(
        error: error,
        editLabel: slot.continuation == null ? '重选正文图' : '重选后续页',
        editUrl: widget.repairPanel == null ? null : () => _correctPanel(slot),
        browseLabel: '从网页读入当前页',
        browse: () => _retryPanel(n, slot, visible: true),
        original: () => showSite(context, slot.target),
        retry: () => _retryPanel(n, slot));
  }

  // Decoding a neighbour is not a visit. A cached, already decoded
  // neighbour still becomes a visit when the viewport moves onto it.
  final _ready = <ReadingSlot>{};
  ReadingSlot? _recorded;
  bool hidden = false;
  bool zoomed = false;
  double? preview;
  final _prefetch = _ReadingAhead();
  int _direction = 1;
  bool _foreground = true;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _prefetch.cancel();
    } else {
      _warmNeighbor();
    }
  }

  @override
  void didHaveMemoryPressure() => _prefetch.cancel();
  late bool _strip = widget.startAsStrip;
  late int _anchor = widget.start;
  PageController? _pager;
  PageController get controller =>
      _pager ??= PageController(initialPage: index, keepPage: false);
  void _toggleAxis() {
    if (_strip) {
      _pager?.dispose();
      _pager = null;
    }
    setState(() {
      _strip = !_strip;
      _anchor = index;
      preview = null;
      zoomed = false;
    });
    _visit(index, 1);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _track.append(widget.items, _origin);
    _resume = widget.resume;
    _visit(index, 1);
  }

  void _visit(int n, int direction) {
    _panelRequest.cancel();
    _panelRequest = Cancellation();
    _panelError = null;
    final slot = _track[n];
    if (_ready.contains(slot)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(slot, _track[index])) _record(slot);
      });
    }
    if (slot.pending) unawaited(_resolve(n, slot, _panelRequest));
    // Request a single continuation while the last two panels are visible.
    if (n >= _track.length - 2 &&
        !slot.pending &&
        direction > 0 &&
        widget.autoMore &&
        widget.more != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            index == n &&
            !widget.fetching &&
            !widget.failed &&
            !widget.browserTurn &&
            widget.autoMore) {
          widget.more?.call();
        }
      });
    }
    _direction = direction;
    _prefetch.cancel();
    _warmNeighbor();
  }

  void _warmNeighbor() {
    if (!_foreground || !_ready.contains(_track[index])) return;
    final adjacent = index + _direction;
    if (adjacent < 0 || adjacent >= _track.length) return;
    final current = _track[index], near = _track[adjacent];
    _prefetch.schedule(
        neighbor: near,
        panel: widget.panelPlan,
        preview: widget.browserPreview,
        strip: _strip,
        visible: () {
          if (!mounted ||
              !_foreground ||
              !identical(current, _track[index]) ||
              ModalRoute.of(context)?.isCurrent != true) return null;
          return context;
        });
  }

  void _shown(ReadingSlot slot) {
    if (!mounted) return;
    _ready.add(slot);
    if (identical(_track[index], slot)) {
      _record(slot);
      _warmNeighbor();
    }
  }

  void _record(ReadingSlot slot) {
    if (identical(slot, _recorded)) return;
    _recorded = slot;
    library.record(slot.media);
    if (slot.expanded) library.record(slot.owner);
    final work = widget.album;
    if (work != null) library.record(work.item);
    widget.onRead?.call(slot);
    widget.report?.call(ReadReport.now(Evidence.displayed));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _prefetch.cancel();
    _panelRequest.cancel();
    _pager?.dispose();
    super.dispose();
  }

  void _move(int n) {
    if (n == index || n >= _track.length || !mounted) return;
    _resume = null;
    final direction = n > index ? 1 : -1;
    setState(() {
      index = n;
      zoomed = false;
      preview = null;
    });
    _visit(n, direction);
  }

  void _resetViewport(int target) {
    index = _anchor = target;
    _jumpRevision++;
    final old = _pager;
    _pager = null;
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  int _jumpRevision = 0;
  void _jump(int target) {
    if (target < 0 || target >= _track.length) return;
    setState(() {
      preview = null;
      if (_strip) {
        _anchor = target;
        _jumpRevision++;
      }
    });
    if (_strip) {
      _move(target);
    } else if (controller.hasClients) {
      controller.jumpToPage(target);
    }
  }

  Widget _progress(int current, int count) {
    final contents = widget.contents;
    final status = widget.more == null && _track.unresolved == 0
        ? '${current + 1} / $count'
        : '第 ${current + 1} 项';
    final counter =
        Text(status, maxLines: 1, style: const TextStyle(fontSize: 16));
    if (contents == null ||
        !contents.visible ||
        widget.items.first is PanelLink) return counter;
    final span = contents.at(current);
    return InkWell(
        onTap: () async {
          final target = await chooseSection(context, contents, current: index);
          if (mounted && target != null && contents == widget.contents) {
            _jump(target);
          }
        },
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(span?.part.title ?? '本页目录',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: mint)),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: counter),
            const Icon(Icons.expand_more, size: 17)
          ])
        ]));
  }

  Widget _frame(BuildContext ctx, int n) {
    final slot = _track[n];
    if (slot.pending) {
      final waiting = _placeholder(n, slot);
      return _strip
          ? SizedBox(height: MediaQuery.sizeOf(ctx).height * .8, child: waiting)
          : waiting;
    }
    final item = slot.media;
    final route = _route(slot);
    if (item.kind == Kind.video) {
      return Center(
          child: FilledButton.icon(
              onPressed: () => pushScreen(
                  context,
                  Playback(item, slot.origin,
                      plan: route, album: widget.album, report: widget.report)),
              icon: const Icon(Icons.play_arrow),
              label: const Text('播放视频')));
    }
    final photo = Photo(item.url, slot.origin, false,
        artwork: item,
        strip: _strip,
        zoomed: !_strip && zoomed && n == index,
        priorRatio: _ratios[slot],
        onRatio: (ratio) => _ratios[slot] = ratio,
        origin: route == null ? null : MediaOrigin(slot.origin, route, item),
        key: ValueKey(item.url),
        onShown: () => _shown(slot));
    void toggle() => setState(() => hidden = !hidden);
    if (_strip) {
      return GestureDetector(
          behavior: HitTestBehavior.opaque, onTap: toggle, child: photo);
    }
    return _ZoomPhoto(
        key: ValueKey((slot.group, item.url)),
        onTap: toggle,
        onZoom: (value) {
          if (n == index && zoomed != value) setState(() => zoomed = value);
        },
        child: photo);
  }

  @override
  Widget build(BuildContext context) {
    final count = _track.length;
    final controls = !hidden || _track[index].media.kind == Kind.video;
    final current = preview?.round() ?? index;
    final slider = controls &&
        count > 1 &&
        widget.more == null &&
        _track[index].media.kind != Kind.video;
    final footer = _track[count - 1].pending
        ? null
        : _ReaderFooter(widget, strip: _strip, slider: slider);
    return Scaffold(
        backgroundColor: Colors.black,
        extendBodyBehindAppBar: true,
        appBar: controls
            ? AppBar(
                backgroundColor: Colors.black54,
                title: _progress(current, count),
                actions: [
                  if (_track[index].media.kind != Kind.video)
                    IconButton(
                        onPressed: _toggleAxis,
                        tooltip: _strip ? '切换横向翻页' : '切换纵向长卷',
                        icon: Icon(_strip
                            ? Icons.view_carousel_outlined
                            : Icons.view_stream_outlined)),
                  MarkButtons(widget.album ?? selection),
                  if (widget.options case final options?) options
                ],
                centerTitle: true)
            : null,
        body: Stack(fit: StackFit.expand, children: [
          if (_strip)
            StripReader(
                key: ValueKey((_anchor, _jumpRevision)),
                start: _anchor,
                footer: footer,
                count: count,
                buildItem: _frame,
                onCurrent: _move)
          else
            PageView.builder(
                key: ValueKey(_jumpRevision),
                controller: controller,
                physics: zoomed ? const NeverScrollableScrollPhysics() : null,
                onPageChanged: _move,
                itemCount: count,
                itemBuilder: _frame),
          if (!_strip &&
              index == count - 1 &&
              footer != null &&
              (controls || widget.more != null))
            Positioned(bottom: 0, left: 0, right: 0, child: footer),
          if (slider)
            Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: ColoredBox(
                    color: Colors.black54,
                    child: SafeArea(
                        top: false,
                        child: Slider(
                            value: current.toDouble(),
                            max: (count - 1).toDouble(),
                            semanticFormatterCallback: (v) =>
                                '第 ${v.round() + 1} 张',
                            onChanged: (v) => setState(() => preview = v),
                            onChangeEnd: (v) => _jump(v.round())))))
        ]));
  }
}

class _ZoomPhoto extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoom;
  const _ZoomPhoto(
      {super.key,
      required this.child,
      required this.onTap,
      required this.onZoom});
  @override
  State<_ZoomPhoto> createState() => _ZoomPhotoState();
}

class _ZoomPhotoState extends State<_ZoomPhoto> {
  final transform = TransformationController();
  Offset point = Offset.zero;
  bool get zoomed => transform.value.getMaxScaleOnAxis() > 1.01;
  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onDoubleTapDown: (d) => point = d.localPosition,
      onDoubleTap: () {
        transform.value = zoomed
            ? Matrix4.identity()
            : (Matrix4.identity()
              ..translate(-point.dx * 1.5, -point.dy * 1.5)
              ..scale(2.5));
        widget.onZoom(zoomed);
      },
      child: InteractiveViewer(
          transformationController: transform,
          maxScale: 5,
          onInteractionEnd: (_) => widget.onZoom(zoomed),
          child: widget.child));
}

String markName(Mark m) => m == Mark.saved ? '收藏' : '点赞';

class MarkButtons extends StatelessWidget {
  final Saved selection;
  const MarkButtons(this.selection, {super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: library,
      builder: (context, child) => Row(
          mainAxisSize: MainAxisSize.min,
          children: Mark.values.map((m) {
            final active = library.has(m, selection.item.url);
            final bookmark = m == Mark.saved;
            return IconButton(
                tooltip: '${active ? '取消' : ''}${markName(m)}',
                color: active ? (bookmark ? mint : Colors.pinkAccent) : muted,
                icon: Icon(bookmark
                    ? (active ? Icons.bookmark : Icons.bookmark_border)
                    : (active ? Icons.favorite : Icons.favorite_border)),
                onPressed:
                    library.locked ? null : () => library.toggle(m, selection));
          }).toList()));
}
