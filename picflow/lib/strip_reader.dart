import 'package:flutter/material.dart';

/// A sliver on either side of the selected image allows starting in the
/// middle of a long work without loading, decoding or measuring earlier pages.
class StripReader extends StatefulWidget {
  final int start, count;
  final IndexedWidgetBuilder buildItem;
  final Widget? footer;
  final ValueChanged<int> onCurrent;
  const StripReader(
      {super.key,
      this.footer,
      required this.start,
      required this.count,
      required this.buildItem,
      required this.onCurrent});
  @override
  State<StripReader> createState() => _StripReaderState();
}

class _StripReaderState extends State<StripReader> {
  final _center = GlobalKey();
  final _viewport = GlobalKey();
  final _scroll = ScrollController(keepScrollOffset: false);
  final _visible = <int, BuildContext>{};
  bool _scheduled = false;
  late int _selected = widget.start;
  @override
  void initState() {
    super.initState();
    _scroll.addListener(_schedule);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _visible.clear();
    super.dispose();
  }

  // Observe only mounted cells. Offscreen cache cells and partial neighbours
  // do not acquire focus by decoding first.
  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !_scroll.hasClients) return;
      final box = _viewport.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize || !box.attached) return;
      final pos = _scroll.position;
      final atBottom = pos.extentAfter < 1 && pos.extentBefore > 1;
      final focus = atBottom ? box.size.height - 1 : box.size.height * .38;
      int? selected;
      var nearest = double.infinity;
      for (final row in _visible.entries) {
        if (!row.value.mounted) continue;
        final child = row.value.findRenderObject();
        if (child is! RenderBox || !child.hasSize || !child.attached) continue;
        final top = child.localToGlobal(Offset.zero, ancestor: box).dy;
        final bottom = top + child.size.height;
        if (bottom <= 0 || top >= box.size.height) continue;
        final distance = focus < top
            ? top - focus
            : focus > bottom
                ? focus - bottom
                : 0.0;
        if (distance < nearest) {
          nearest = distance;
          selected = row.key;
        }
      }
      if (selected != null &&
          selected != _selected &&
          selected < widget.count) {
        _selected = selected;
        widget.onCurrent(selected);
      }
    });
  }

  Widget _row(BuildContext context, int n) => _TrackedRow(
      key: ValueKey(n),
      number: n,
      registry: _visible,
      child: widget.buildItem(context, n));

  @override
  Widget build(BuildContext context) {
    _schedule();
    return SizedBox.expand(
        key: _viewport,
        child: NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              _schedule();
              return false;
            },
            child: CustomScrollView(
                controller: _scroll,
                center: _center,
                cacheExtent: 160,
                slivers: [
                  if (widget.start > 0)
                    SliverList.builder(
                        itemCount: widget.start,
                        itemBuilder: (ctx, n) =>
                            _row(ctx, widget.start - n - 1)),
                  SliverList.builder(
                      key: _center,
                      itemCount: widget.count - widget.start,
                      itemBuilder: (ctx, n) => _row(ctx, widget.start + n)),
                  if (widget.footer case final footer?)
                    SliverToBoxAdapter(child: footer),
                ])));
  }
}

class _TrackedRow extends StatefulWidget {
  final Map<int, BuildContext> registry;
  final int number;
  final Widget child;
  const _TrackedRow(
      {super.key,
      required this.number,
      required this.registry,
      required this.child});
  @override
  State<_TrackedRow> createState() => _TrackedRowState();
}

class _TrackedRowState extends State<_TrackedRow> {
  @override
  void initState() {
    super.initState();
    widget.registry[widget.number] = context;
  }

  @override
  void dispose() {
    if (identical(widget.registry[widget.number], context)) {
      widget.registry.remove(widget.number);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SizeChangedLayoutNotifier(child: widget.child);
}
