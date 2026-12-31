part of 'gallery.dart';

/// Reuse a better image only if the selected work explicitly associates it
/// with this cover. Filenames are not a reliable identifier.
Uri? _cachedAlbumCover(Saved saved) {
  final item = saved.item;
  final size = photos.cachedSize(item.cover, saved.page);
  if (size == null || size.width >= 640 || saved.plan == null) return null;
  final detail = pages.inspect((url: item.url, plan: saved.plan!));
  if (detail == null) return null;
  for (final image in detail.entries) {
    if (image.kind != Kind.image) continue;
    if (image.linkedThumbnail != item.cover &&
        image.cover != item.cover &&
        !image.renditions.choices.any((v) => v.url == item.cover)) continue;
    final large = photos.cachedSize(image.url, detail.url);
    if (large != null &&
        large.width >= 480 &&
        large.width > size.width &&
        large.height > size.height) return image.url;
  }
  return null;
}

Widget _cover(Saved saved) {
  final item = saved.item;
  if (item.needsCover &&
      (saved.original || saved.plan == null || saved.plan!.needsVisiblePage)) {
    return const Icon(Icons.collections_outlined, color: mint);
  }
  if (!item.needsCover) {
    if (item.kind == Kind.album) {
      final cached = _cachedAlbumCover(saved);
      if (cached != null) return picture(cached, item.url, true, item.cover);
    }
    return CoverArt(item, saved.page);
  }
  final key = (url: item.url, plan: saved.plan!);
  return _ThreadCover(key: ValueKey(key), page: key);
}

class _ThreadCover extends StatefulWidget {
  const _ThreadCover({super.key, required this.page});
  final PageKey page;

  @override
  State<_ThreadCover> createState() => _ThreadCoverState();
}

/// Cache-extent cells may be mounted well before they are seen. Request a
/// missing cover only while the tile intersects the foreground scroll area.
/// Hold one selected illustration, never a Future containing a whole book.
class _ThreadCoverState extends State<_ThreadCover> {
  ScrollableState? _viewport;
  ScrollPosition? _position;
  bool _scheduled = false, _ready = false, _foreground = false;
  Timer? _dwell;
  Cancellation? _job;
  Entry? _art;
  Uri? _origin;
  IconData _icon = Icons.collections_outlined;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    final page = pages.inspect(widget.page);
    if (page != null) {
      _select(page);
      return;
    }
    _foreground =
        TickerMode.of(context) && (ModalRoute.of(context)?.isCurrent ?? true);
    final viewport = Scrollable.maybeOf(context);
    if (_position != viewport?.position) {
      _position?.removeListener(_queue);
      _position = viewport?.position;
      _position?.addListener(_queue);
    }
    _viewport = viewport;
    if (_foreground) {
      _queue();
    } else {
      _stop();
    }
  }

  bool get _visible {
    if (!mounted || !_foreground || _ready) return false;
    final viewport = _viewport;
    if (viewport == null) return true;
    if (!viewport.mounted) return false;
    final box = context.findRenderObject();
    final bounds = viewport.context.findRenderObject();
    if (box is! RenderBox ||
        bounds is! RenderBox ||
        !box.attached ||
        !bounds.attached ||
        !box.hasSize ||
        !bounds.hasSize) return false;
    final point = box.localToGlobal(Offset.zero, ancestor: bounds);
    return (point & box.size).overlaps(Offset.zero & bounds.size);
  }

  void _queue() {
    if (_scheduled || !mounted || _ready) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || _ready) return;
      if (!_visible) {
        _stop();
        return;
      }
      if (_job == null) {
        _dwell ??= Timer(const Duration(milliseconds: 150), _request);
      }
    });
  }

  Future<void> _request() async {
    _dwell = null;
    if (!_visible || _job != null) return;
    if (Scrollable.recommendDeferredLoadingForContext(context)) {
      _dwell = Timer(const Duration(milliseconds: 150), _request);
      return;
    }
    final signal = _job = Cancellation();
    try {
      final page = await pages.load(widget.page,
          priority: Priority.speculative, cancel: signal);
      if (!mounted || signal.cancelled) return;
      setState(() => _select(page));
    } on Abandoned {
      return;
    } on Exception {
      if (!mounted || signal.cancelled) return;
      setState(() {
        _icon = Icons.broken_image_outlined;
        _finish();
      });
    } finally {
      if (_job == signal) _job = null;
    }
  }

  void _select(AlbumPage page) {
    _origin = page.url;
    _art = page.poster ??
        page.entries
            .where((e) =>
                !e.needsCover && (e.kind != Kind.video || e.cover != e.url))
            .firstOrNull;
    if (page.entries.firstOrNull?.kind == Kind.video) {
      _icon = Icons.play_circle_outline;
    }
    _finish();
  }

  void _finish() {
    _ready = true;
    _stop();
    _position?.removeListener(_queue);
    _position = null;
    _viewport = null;
  }

  void _stop() {
    _dwell?.cancel();
    _dwell = null;
    _job?.cancel();
    _job = null;
  }

  @override
  void dispose() {
    _finish();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final art = _art;
    if (art != null) return CoverArt(art, _origin!);
    return Icon(_icon,
        color: _ready && _icon != Icons.broken_image_outlined ? mint : muted);
  }
}
