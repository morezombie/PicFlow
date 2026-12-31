import 'dart:math' as math;
import 'dart:ui' as ui;

/// Cap the allocation before the engine creates a decoded frame. A grid
/// cell must fill both dimensions. Detail is reserved for a deliberate zoom.
class DecodeBudget {
  final ui.Size? tile;
  final bool zoom;
  const DecodeBudget([this.tile, this.zoom = false]);

  double _scale(int width, int height) {
    final box = tile;
    final fill = box != null
        ? math.max(box.width / width, box.height / height)
        : (zoom ? 3200 : 1600) / width;
    final side = box != null ? 2048 : 8192;
    final pixels = box != null
        ? 1200000
        : zoom
            ? 9000000
            : 6000000;
    final cap = math.min(
        side / math.max(width, height), math.sqrt(pixels / (width * height)));
    return math.min(1.0, math.min(fill, cap));
  }

  ui.TargetImageSize size(int width, int height) {
    final scale = _scale(width, height);
    return ui.TargetImageSize(
        width: math.max(1, (width * scale).ceil()),
        height: math.max(1, (height * scale).ceil()));
  }

  /// Compare the delivered pixels after each variant's crop and decode
  /// limits. A very wide banner can have more pixels but fill less of a
  /// portrait tile. Only replace a visible cover for a meaningful gain.
  bool improves(ui.Size original, ui.Size candidate) {
    final box = tile;
    if (box == null || candidate.shortestSide < 8) return false;
    double coverage(ui.Size input) {
      final w = input.width.round(), h = input.height.round();
      if (w <= 0 || h <= 0) return 0.0;
      final scale = _scale(w, h);
      return math.min(w * scale / math.max(1.0, box.width),
          h * scale / math.max(1.0, box.height));
    }

    return coverage(candidate) > coverage(original) * 1.1;
  }

  static bool worthZooming(ui.Size? intrinsic) {
    if (intrinsic == null) return false;
    final w = intrinsic.width.toInt(), h = intrinsic.height.toInt();
    if (w <= 0 || h <= 0) return false;
    const normal = DecodeBudget(), expanded = DecodeBudget(null, true);
    return expanded._scale(w, h) > normal._scale(w, h) * 1.1;
  }

  @override
  bool operator ==(Object other) =>
      other is DecodeBudget && tile == other.tile && zoom == other.zoom;
  @override
  int get hashCode => Object.hash(tile, zoom);
}
