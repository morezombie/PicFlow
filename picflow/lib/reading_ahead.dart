part of 'reader.dart';

/// A reader may warm one adjacent resource after the current image is
/// visible. Never mutate the reading track or history in this path.
class _ReadingAhead {
  Timer? _settle;
  Cancellation? _task;
  ReadingSlot? _pending;
  int _generation = 0;
  void cancel() {
    _generation++;
    _settle?.cancel();
    _task?.cancel();
    _settle = null;
    _task = null;
    _pending = null;
  }

  void schedule({
    required ReadingSlot neighbor,
    required ReadPlan? panel,
    required EditorPreview? preview,
    required bool strip,
    required BuildContext? Function() visible,
  }) {
    if (identical(_pending, neighbor)) return;
    cancel();
    // A strip already builds image widgets in its viewport cache. Only
    // unresolved chapter pages need a separate look-ahead request there.
    if (neighbor.pending
        ? panel == null
        : strip || neighbor.media.kind != Kind.image) return;
    _pending = neighbor;
    final generation = _generation;
    _settle = Timer(Duration(milliseconds: strip ? 190 : 300), () async {
      _settle = null;
      if (generation != _generation || visible() == null) {
        if (generation == _generation) _pending = null;
        return;
      }
      final signal = Cancellation();
      _task = signal;
      try {
        final Uri address, ref;
        if (neighbor.pending) {
          final key = neighbor.key(panel!);
          if (key.plan.needsVisiblePage || clientRoute(key.url)) return;
          final page = preview?.lookup(key) ??
              await pages.load(key,
                  priority: Priority.speculative, cancel: signal);
          signal.check();
          if (page.stale ||
              page.notes.contains(Advisory.uncertain) ||
              visible() == null ||
              !identical(pages.peek(key), page)) return;
          final target =
              page.entries.where((e) => e.kind == Kind.image).firstOrNull;
          if (target == null) return;
          address = target.url;
          ref = page.url;
        } else {
          address = neighbor.media.url;
          ref = neighbor.origin;
        }
        final bytes = await photos.fetch(address, ref,
            priority: Priority.speculative, cancel: signal);
        signal.check();
        final context = visible();
        if (context != null &&
            context.mounted &&
            identical(photos.peek(address, ref), bytes)) {
          await precacheFullPhoto(context, address, ref, bytes);
        }
      } on Exception {
        // A failure is reported only by the visible request.
      } finally {
        if (generation == _generation) _task = null;
      }
    });
  }
}
