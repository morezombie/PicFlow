import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'parser.dart';
import 'media_origin.dart';
import 'photo_store.dart';
export 'photo_store.dart';
import 'decode_budget.dart';

// A failed speculative decode must not poison a later visible request.
Future<void> precacheFullPhoto(
        BuildContext context, Uri url, Uri ref, Uint8List bytes) =>
    precacheImage(_PhotoImage(bytes), context,
        onError: (_, __) => photos.evict(url, ref, ifCurrent: bytes));

class _PhotoImage extends MemoryImage {
  final DecodeBudget budget;
  Size? get tile => budget.tile;
  _PhotoImage(super.bytes, [Size? tile, bool zoom = false])
      : budget = DecodeBudget(tile, zoom);

  @override
  ImageStreamCompleter loadImage(MemoryImage key, ImageDecoderCallback decode) {
    return super.loadImage(key, (buffer, {getTargetSize}) {
      return decode(buffer, getTargetSize: (w, h) {
        photos.measured(bytes, Size(w.toDouble(), h.toDouble()));
        return budget.size(w, h);
      });
    });
  }

  @override
  bool operator ==(Object other) =>
      other is _PhotoImage && bytes == other.bytes && budget == other.budget;

  @override
  int get hashCode => Object.hash(bytes, budget);
}

class Photo extends StatefulWidget {
  final Uri url, ref;
  final bool thumb;
  final bool strip, zoomed;
  final Uri? fallback;
  final Entry? artwork;
  final MediaOrigin? origin;
  final int requestedWidth, requestedHeight;
  final VoidCallback? onShown;
  final double? priorRatio;
  final ValueChanged<double>? onRatio;
  const Photo(this.url, this.ref, this.thumb,
      {super.key,
      this.strip = false,
      this.zoomed = false,
      this.fallback,
      this.onShown,
      this.priorRatio,
      this.onRatio,
      this.artwork,
      this.origin,
      this.requestedHeight = 0,
      this.requestedWidth = 0});
  @override
  State<Photo> createState() => _PhotoState();
}

class _PhotoState extends State<Photo> {
  Uint8List? _bytes;
  Uint8List? _visiblePreview;
  String? _error;
  late Uri _current;
  List<Uri> _alternatives = [];
  Entry? _renewed;
  bool _reduced = false;
  double? _earlyRatio;
  double _placeholderRatio(Uint8List? bytes) {
    final measured =
        bytes == null ? null : photos.dimensions(bytes)?.aspectRatio;
    return (measured ??
            widget.priorRatio ??
            _earlyRatio ??
            widget.artwork?.renditions.ratio ??
            .72)
        .clamp(.025, 8.0)
        .toDouble();
  }

  Uri get _primary => _renewed?.url ?? widget.url;
  bool _shown = false;
  int _generation = 0;
  Cancellation _consumer = Cancellation();
  bool _upgrading = false;
  bool _detailFailed = false;

  @override
  void dispose() {
    _consumer.cancel();
    ++_generation;
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(Photo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.url != oldWidget.url ||
        widget.fallback != oldWidget.fallback ||
        widget.ref != oldWidget.ref ||
        widget.thumb != oldWidget.thumb) {
      _renewed = null;
      _start();
    } else if (widget.thumb &&
        (widget.requestedHeight > oldWidget.requestedHeight ||
            widget.requestedWidth > oldWidget.requestedWidth)) {
      _upgrading = false;
    }
  }

  void _start() {
    _upgrading = false;
    _visiblePreview = null;
    final item = _renewed ?? widget.artwork;
    final options = item?.renditions ?? const Renditions.empty();
    final primary = _primary;
    final fallback =
        widget.fallback ?? (item?.kind == Kind.image ? item?.cover : null);
    _alternatives = options.alternatives(primary,
        thumb: widget.thumb,
        width: Renditions.coverWidth(
            widget.requestedWidth, widget.requestedHeight, options.ratio),
        fallback: fallback);
    if (widget.thumb && item != null) {
      final cached = photos.suitable(
          item, widget.ref, widget.requestedWidth, widget.requestedHeight);
      if (cached != null && cached != primary) {
        _alternatives.remove(cached);
        _alternatives.insert(0, primary);
        _begin(cached);
        return;
      }
    }
    _begin(primary);
  }

  void _begin(Uri target) {
    _detailFailed = false;
    _consumer.cancel();
    _consumer = Cancellation();
    _error = null;
    _shown = false;
    final id = ++_generation;
    _earlyRatio = null;
    _current = target;
    _reduced = !widget.thumb && target != _primary;
    _bytes = photos.peek(target, widget.ref);
    // Flutter 3.16's scroll physics reads View.of(context), which needs
    // initState to have returned before checking the scroll velocity.
    if (_bytes == null) scheduleMicrotask(() => _load(id));
  }

  Future<void> _load(int id) async {
    if (!mounted || id != _generation) return;
    // Don't crowd out visible requests with tiles that fly past in a fling.
    if (widget.thumb &&
        Scrollable.recommendDeferredLoadingForContext(context)) {
      WidgetsBinding.instance.scheduleFrameCallback((_) => _load(id));
      return;
    }
    try {
      if (widget.strip && widget.priorRatio == null && valid(widget.ref)) {
        photos.listenForExtent(_current, widget.ref, _consumer, (ratio) {
          if (mounted && id == _generation && _bytes == null && widget.strip) {
            setState(() => _earlyRatio = ratio);
          }
        });
      }
      final data = await photos.fetch(_current, widget.ref,
          priority: widget.thumb ? Priority.visible : Priority.opened,
          cancel: _consumer);
      if (mounted && id == _generation) setState(() => _bytes = data);
    } on Exception catch (e) {
      if (!mounted || id != _generation) return;
      if (Evidence.of(e).pause || Evidence.of(e).transient) {
        _alternatives.clear();
      }
      _failed(
          id,
          switch (e) {
            FormatException(:final message) => message,
            SiteCooldown(:final message) => message,
            HttpException(:final message) => '图片无法加载 · $message',
            TimeoutException() => '图片加载超时',
            _ => '图片加载失败',
          });
    }
  }

  void _failed(int id, String error) {
    if (!mounted || id != _generation) return;
    if (_alternatives.isNotEmpty) {
      final fallback = _alternatives.removeAt(0);
      setState(() {
        _upgrading = true;
        _begin(fallback);
      });
    } else {
      setState(() => _error = error);
    }
  }

  Future<void> _renew() async {
    final origin = widget.origin;
    if (origin == null) return;
    _consumer.cancel();
    _consumer = Cancellation();
    final id = ++_generation;
    setState(() {
      _bytes = null;
      _error = null;
    });
    try {
      final item = await origin.renew(_consumer);
      if (!mounted || id != _generation) return;
      setState(() {
        _renewed = item;
        _start();
      });
    } on Exception catch (e) {
      if (!mounted || id != _generation) return;
      setState(
          () => _error = e is FormatException ? e.message : '未能更新图片，请稍后重试');
    }
  }

  void _retryOriginal() {
    if (_current == _primary && _reduced) {
      photos.evict(_current, widget.ref, ifCurrent: _bytes);
    }
    setState(_start);
  }

  Widget retry(String message) => LayoutBuilder(
      builder: (context, box) => Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
                tooltip: '重试图片',
                constraints: BoxConstraints.tightFor(
                    width: box.maxWidth.clamp(0, 48).toDouble(),
                    height: box.maxHeight.clamp(0, 48).toDouble()),
                padding: EdgeInsets.zero,
                onPressed: () => setState(_start),
                icon: const Icon(Icons.refresh)),
            if (box.maxHeight >= 112 && box.maxWidth >= 100)
              Text(message,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12)),
            if (box.maxHeight > 184 && widget.origin?.renewable == true)
              TextButton(onPressed: _renew, child: const Text('从原作品更新图片地址')),
          ])));

  static const loading =
      Center(child: CircularProgressIndicator(strokeWidth: 2));

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) {
      return widget.strip
          ? SizedBox(height: 280, child: retry(error))
          : retry(error);
    }
    final bytes = _bytes;
    if (widget.strip) {
      if (bytes == null) {
        final art = _renewed ?? widget.artwork;
        final preview = art == null ? null : photos.previous(art, widget.ref);
        return AspectRatio(
            aspectRatio: _placeholderRatio(preview),
            child: preview == null
                ? loading
                : Image(
                    image: _PhotoImage(preview, const Size(480, 480)),
                    fit: BoxFit.contain,
                    semanticLabel: '预览图',
                    errorBuilder: (_, __, ___) => loading,
                  ));
      }
      final body = _image(_PhotoImage(bytes), bytes);
      if (!_reduced) return body;
      return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            body,
            TextButton.icon(
                onPressed: _retryOriginal,
                icon: const Icon(Icons.refresh),
                label: const Text('正在显示预览图 · 重试原图'))
          ]);
    }
    if (bytes == null) {
      final art = widget.artwork;
      final preview = art == null ? null : photos.previous(art, widget.ref);
      if (preview != null) {
        return Image(
            image: _PhotoImage(preview, const Size(512, 512)),
            fit: widget.thumb ? BoxFit.cover : BoxFit.contain,
            errorBuilder: (_, __, ___) => loading);
      }
      return widget.thumb
          ? const ColoredBox(color: Color(0xff1e292e))
          : loading;
    }

    if (!widget.thumb) {
      final detail = widget.zoomed &&
          !_reduced &&
          !_detailFailed &&
          bytes.isNotEmpty &&
          bytes.first != 0x47 &&
          DecodeBudget.worthZooming(photos.dimensions(bytes));
      final body = _image(_PhotoImage(bytes, null, detail), bytes);
      if (!_reduced) return body;
      return Stack(fit: StackFit.expand, children: [
        body,
        Positioned(
            left: 12,
            right: 12,
            bottom: 84,
            child: SafeArea(
                top: false,
                child: Center(
                    child: FilledButton.tonalIcon(
                        onPressed: _retryOriginal,
                        icon: const Icon(Icons.refresh, size: 17),
                        label: const Text('正在显示预览图 · 重试原图')))))
      ]);
    }
    final density = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(builder: (context, box) {
      // Bucket nearby tile sizes so small layout changes reuse the decode.
      double pixels(double n) =>
          n.isFinite ? (n * density / 32).ceil() * 32.0 : 0;
      final width = pixels(box.maxWidth), height = pixels(box.maxHeight);
      final size = Size(width + height == 0 ? 512 : width, height);
      return _image(_PhotoImage(bytes, size), bytes);
    });
  }

  Uri? _upgradeFor(Entry item, Uri current, Size decoded, int required) {
    final chosen =
        item.renditions.sharper(current, decoded.width.round(), required);
    if (chosen != null) return chosen;
    final original = item.original;
    if (decoded.width >= required * .55 ||
        original == null ||
        original == current ||
        item.cover != current ||
        item.kind == Kind.video ||
        directVideo(original) ||
        !pageAllowed(original)) return null;
    final declared = item.renditions.declaredWidth(original);
    return declared == 0 || declared > decoded.width * 1.4 ? original : null;
  }

  Future<void> _improve(int id, Uri better, {Size? tile}) async {
    if (!mounted || id != _generation) return;
    if (Scrollable.recommendDeferredLoadingForContext(context)) {
      WidgetsBinding.instance
          .scheduleFrameCallback((_) => _improve(id, better, tile: tile));
      return;
    }
    try {
      final data = await photos.fetch(better, widget.ref,
          priority: Priority.speculative, cancel: _consumer);
      if (!mounted || id != _generation) return;
      // Decode the candidate at exactly the final grid size. If the
      // publisher serves a placeholder, the visible artwork never changes.
      final before = _bytes;
      if (tile != null && before != null) {
        final size = photos.dimensions(before);
        if (size == null) return;
        final codec = _PhotoImage(data, tile);
        final cached = photos.dimensions(data);
        if (cached != null && !codec.budget.improves(size, cached)) return;
        var failed = false;
        final origin = widget.ref;
        await precacheImage(codec, context, onError: (_, __) {
          failed = true;
          photos.evict(better, origin, ifCurrent: data);
        });
        if (!mounted || id != _generation || failed) return;
        final delivered = photos.dimensions(data);
        if (delivered == null || !codec.budget.improves(size, delivered)) {
          return;
        }
      }
      setState(() {
        _visiblePreview = _bytes;
        _alternatives = [_current];
        _current = better;
        _bytes = data;
        _generation++;
      });
    } on Exception {
      // The visible rendition remains usable if an upgrade is unavailable.
    }
  }

  Widget _image(_PhotoImage image, Uint8List bytes) {
    final id = _generation;
    final url = _current;
    Widget ordinary() => Image(
        image: _PhotoImage(bytes),
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => loading);
    Widget invalid() {
      if (image.budget.zoom) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _generation == id && !_detailFailed) {
            setState(() => _detailFailed = true);
          }
        });
        return ordinary();
      }
      photos.evict(url, widget.ref, ifCurrent: bytes);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _failed(id, '图片格式不支持或文件损坏');
      });
      return loading;
    }

    return Image(
        // A failed Image keeps its last codec exception until a new frame.
        // The fallback must not inherit that exception while it decodes.
        key: ValueKey((id, image.budget.zoom)),
        width: widget.strip ? double.infinity : null,
        image: image,
        fit: widget.thumb ? BoxFit.cover : BoxFit.contain,
        frameBuilder: (ctx, child, frame, sync) {
          if (frame == null) {
            if (image.budget.zoom) return ordinary();
            final earlier = _visiblePreview;
            if (earlier != null && !identical(earlier, bytes)) {
              return Image(
                  width: widget.strip ? double.infinity : null,
                  image: _PhotoImage(earlier, image.tile),
                  fit: widget.thumb ? BoxFit.cover : BoxFit.contain,
                  errorBuilder: (_, __, ___) => loading);
            }
            if (!widget.strip) return loading;
            return AspectRatio(
                aspectRatio: _placeholderRatio(bytes), child: loading);
          }
          final size = photos.dimensions(bytes);
          if (size != null && size.shortestSide < 8) {
            return invalid();
          }
          if (!widget.thumb && !_shown && size != null) {
            final options = (_renewed ?? widget.artwork)?.renditions;
            final reduced =
                options?.reduced(_primary, url, size.width.round()) ?? _reduced;
            if (reduced != _reduced) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && id == _generation && _reduced != reduced) {
                  setState(() => _reduced = reduced);
                  if (reduced && !_upgrading && options != null) {
                    final sharper = options.sharper(url, size.width.round(),
                        options.declaredWidth(_primary));
                    if (sharper != null) {
                      _upgrading = true;
                      unawaited(_improve(id, sharper));
                    }
                  }
                }
              });
              return child;
            }
          }
          if (!_shown && size != null && !_reduced) {
            widget.onRatio?.call(size.aspectRatio);
          }
          _visiblePreview = null;
          if (widget.thumb &&
              !_upgrading &&
              size != null &&
              widget.requestedWidth > 0) {
            final required = Renditions.coverWidth(widget.requestedWidth,
                widget.requestedHeight, size.aspectRatio);
            final item = widget.artwork;
            final sharper =
                item == null ? null : _upgradeFor(item, url, size, required);
            if (sharper != null) {
              _upgrading = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                _improve(id, sharper, tile: image.tile);
              });
            }
          }
          if (!_shown && !_reduced && widget.onShown != null) {
            _shown = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && id == _generation) widget.onShown?.call();
            });
          }
          return Semantics(
              label: widget.thumb
                  ? '相册缩略图'
                  : _reduced
                      ? '预览图'
                      : '原图已加载',
              image: true,
              child: child);
        },
        errorBuilder: (_, e, stack) => invalid());
  }
}

class CoverArt extends StatelessWidget {
  final Entry item;
  final Uri source;
  const CoverArt(this.item, this.source, {super.key});
  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(builder: (context, box) {
      int pixels(double logical) =>
          logical.isFinite ? (logical * dpr).ceil() : 0;
      final w = pixels(box.maxWidth), h = pixels(box.maxHeight);
      final chosen = item.renditions.choose(item.cover, w, h);
      final fallback = chosen == item.cover ? item.original : item.cover;
      return Photo(chosen, source, true,
          artwork: item,
          requestedWidth: w,
          requestedHeight: h,
          fallback: fallback);
    });
  }
}
