part of 'gallery.dart';

/// Each displayed branch owns its layout and a lightweight PageStorage key.
/// Never switch a screen from grid to rows midway through a page append.
class _GalleryLayout {
  final position = Object();
  bool compact = false;
  bool? list;
  bool listFor(FeedSequence feed) {
    if (feed.length == 0) return list ?? false;
    return list ??= feed.worksOnly && feed.noCovers && feed.length >= 12;
  }

  int columns(double width) =>
      (width / (compact ? 122 : 184)).floor().clamp(compact ? 3 : 2, 9).toInt();

  double step(double width, double rowHeight) {
    if (list == true) return rowHeight;
    final cols = columns(width);
    final cell =
        (width - (compact ? 12 : 24) - (cols - 1) * (compact ? 5 : 10)) / cols;
    return cell / (compact ? .8 : .71) + (compact ? 5 : 12);
  }

  int across(double width) => list == true ? 1 : columns(width);
}

extension _LayoutActions on _GalleryState {
  double get _rowHeight => (MediaQuery.textScalerOf(context).scale(16) * 3 + 28)
      .clamp(76.0, 220.0)
      .toDouble();

  void _switchFormat(AlbumPage option) {
    if (_busy || _editing) return;
    _session.choose(option);
    final selected = _feed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(selected, _feed) ||
          _scroll.positions.length != 1) return;
      _showTop.value = _scroll.offset > _scroll.position.viewportDimension * 2;
      _prime();
    });
  }

  void _changeLayout({bool? list, bool? compact}) {
    if (_scroll.positions.length != 1 || _feed.length == 0) return;
    final layout = _layout;
    final width = MediaQuery.sizeOf(context).width;
    final height = _rowHeight;
    final offset = _scroll.offset.clamp(0.0, _scroll.position.maxScrollExtent);
    final row = offset / layout.step(width, height);
    final index = row.floor() * layout.across(width);
    final fraction = row - row.floor();
    _changeView(() {
      if (list != null) layout.list = list;
      if (compact != null) layout.compact = compact;
    });
    final target = ((index ~/ layout.across(width)) + fraction) *
        layout.step(width, height);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(layout, _layout) ||
          _scroll.positions.length != 1) return;
      _scroll.jumpTo(
          target.clamp(0.0, _scroll.position.maxScrollExtent).toDouble());
    });
  }
}
