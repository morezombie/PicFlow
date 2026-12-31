import 'intent.dart';
import 'model.dart';
import 'study.dart';

/// Editor-local navigation. A return point owns the exact proposals, so a
/// saved scroll position, selection, or mark never gets applied to a new DOM.
class ReturnPoint {
  final Journey route;
  final ReadingGoal goal;
  const ReturnPoint(this.route, this.goal);
  Iterable<StudyPage> get _steps sync* {
    for (final hop in route.prefix) {
      yield hop.page;
    }
    yield route.page;
  }

  bool get available =>
      !route.prefix.any((hop) {
        final entry = hop.sample;
        return entry is FollowingSample && !entry.reusable;
      }) &&
      _steps.every((page) =>
          page.cacheable &&
          page.source.reusable &&
          page.source.surface != Surface.rendered);

  bool same(Journey other) {
    if (route.page != other.page ||
        route.choice != other.choice ||
        route.prefix.length != other.prefix.length) return false;
    for (var i = 0; i < route.prefix.length; i++) {
      final left = route.prefix[i], right = other.prefix[i];
      if (left.page != right.page ||
          left.group != right.group ||
          left.sample?.url != right.sample?.url) return false;
    }
    return true;
  }
}

class EditTrail {
  final _recent = <ReturnPoint>[];

  void record(Journey route, ReadingGoal goal) {
    final before = ReturnPoint(route, goal);
    if (!before.available) return;
    _recent.removeWhere((item) => !item.available || item.same(route));
    _recent.insert(0, before);
    final counted = <Source>{};
    var remaining = 18000;
    for (var i = 0; i < _recent.length; i++) {
      for (final page in _recent[i]._steps) {
        if (counted.add(page.source)) remaining -= page.source.nodes.length;
      }
      if (remaining < 0 || i >= 10) {
        _recent.removeRange(i, _recent.length);
        break;
      }
    }
  }

  List<ReturnPoint> choices(Journey? current, Uri? locked) {
    _recent.removeWhere((item) => !item.available);
    return [
      for (final point in _recent)
        if ((current == null || !point.same(current)) &&
            (locked == null || locked == point.route.root))
          point,
    ];
  }

  void clear() => _recent.clear();
}
