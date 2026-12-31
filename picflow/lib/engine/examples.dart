import 'plan.dart';
import 'study.dart';
import 'model.dart';

/// A compact description of an explicitly chosen terminal region. Captures
/// the conditions separating the selection from the rest of the page.
/// No media, raw addresses, DOM nodes, titles or occurrence IDs survive.
class ExampleRange {
  final Set<String> common, occupied;
  final List<Set<String>> excluded;
  final int size;
  const ExampleRange._(this.common, this.occupied, this.excluded, this.size);

  static bool _scope(String key) =>
      key.startsWith('origin:') || key.startsWith('area:');
  static bool _shape(String key) =>
      key.startsWith('row:') ||
      key.startsWith('group:') ||
      key.startsWith('band:') ||
      key.startsWith('card:') ||
      key.startsWith('tree:');
  static bool _role(String key) =>
      key.startsWith('schema:') ||
      key.startsWith('section:') ||
      const {
        'hint:original',
        'hint:standalone',
        'hint:figure',
        'hint:structured',
        'hint:in-work'
      }.contains(key);

  static ExampleRange? capture(Journey path) {
    final group = path.choice;
    final source = path.page.source;
    if (group == null ||
        group.branches ||
        source.truncated ||
        !path.page.cacheable ||
        !source.reusable ||
        source.surface == Surface.direct ||
        group.level.also.isNotEmpty ||
        group.items.isEmpty ||
        path.evidence?.incidental == true) return null;
    final pattern = group.level.match;
    final selected = <Occurrence>[], rest = <Occurrence>[];
    for (final node in source.nodes) {
      if (node.entry.kind != group.stage.kind) continue;
      (pattern.accepts(node.features) ? selected : rest).add(node);
    }
    if (selected.isEmpty) return null;
    final shared = {...selected.first.features};
    final present = <String>{};
    for (final node in selected) {
      shared.removeWhere((key) => !node.has(key));
      present.addAll(node.features);
    }
    shared.removeWhere((key) => !_scope(key) && !_role(key) && !_shape(key));
    final scope = shared.where(_scope).toSet();
    if (scope.length < 2 || !shared.any((key) => !_scope(key))) return null;
    // Keep only distinct competing signatures in this area. When the
    // sketch would be too large, preserve the original separate programs.
    final signatures = <String, Set<String>>{};
    for (final node in rest) {
      if (!node.features.containsAll(scope)) continue;
      final tokens = node.features.toList()..sort();
      signatures.putIfAbsent(tokens.join('\u0000'), () => node.features);
      if (signatures.length > 512) return null;
    }
    return ExampleRange._(
        shared, present, signatures.values.toList(), group.items.length);
  }

  static SelectionPattern? _combine(
      List<ExampleRange> examples, Iterable<Level> levels) {
    if (examples.length < 2 || examples.every((e) => e.size < 2)) return null;
    final candidates = {...examples.first.common};
    for (final example in examples.skip(1)) {
      candidates.retainAll(example.common);
    }
    final required = candidates.where(_scope).toSet();
    final forbidden = {for (final level in levels) ...level.match.reject};
    if (required.length != 2 ||
        forbidden.length > 16 ||
        examples.any((e) => forbidden.any(e.occupied.contains))) return null;
    candidates.removeAll(required);
    if (!candidates.any(_shape) &&
        !candidates.any(
            (key) => key.startsWith('schema:') || key.startsWith('section:'))) {
      return null;
    }

    final competitors = [
      for (final example in examples)
        for (final row in example.excluded)
          if (!forbidden.any(row.contains)) row
    ];
    // A condition is useful if it eliminates alternatives while retaining
    // every selected occurrence. Prefer semantics and repeated rows to a
    // long chain of element names. Never weaken a negative instruction.
    int weight(String term) {
      if (term.startsWith('schema:') || term.startsWith('section:')) return 8;
      if (term.startsWith('card:') || term.startsWith('band:')) return 7;
      if (term.startsWith('row:') || term.startsWith('group:')) return 6;
      if (_role(term)) return 5;
      return 1;
    }

    final order = candidates.toList()
      ..sort((a, b) {
        final diff = weight(b) - weight(a);
        return diff == 0 ? a.compareTo(b) : diff;
      });
    while (competitors.isNotEmpty) {
      if (required.length >= 10) return null;
      String? best;
      var count = 0;
      for (final term in order) {
        var n = 0;
        for (final competitor in competitors) {
          if (!competitor.contains(term)) n++;
        }
        if (n > count) {
          best = term;
          count = n;
        }
      }
      if (best == null) return null;
      required.add(best);
      order.remove(best);
      competitors.removeWhere((row) => !row.contains(best));
    }
    // Even a page with no competing images needs an identifiable scope.
    if (!required.any(_shape) && order.any(_shape)) {
      required.add(order.firstWhere(_shape));
    }
    if (!required.any(_role) && order.any(_role)) {
      required.add(order.firstWhere(_role));
    }
    if (required.length <= 2 || required.length > 12) return null;
    return SelectionPattern(required, except: forbidden);
  }

  static ReadPlan? generalize(ReadPlan original, List<ReadingExample> samples) {
    if (samples.length < 2) return null;
    final next = <RouteBranch>[];
    var changed = false;
    for (final path in original.paths) {
      final depth = path.levels.length - 1;
      final last = path.levels.last;
      final choices = samples
          .where((e) =>
              e.path.levels.length == path.levels.length &&
              e.path.agrees(path, depth) &&
              e.path.levels.last.stage == last.stage &&
              e.path.levels.last.rendered == last.rendered &&
              e.range != null)
          .toList();
      if (depth == 0 ||
          choices.length < 2 ||
          !choices.any((e) => e.path.same(path))) {
        next.add(path);
        continue;
      }
      final common = _combine([for (final e in choices) e.range!],
          choices.map((e) => e.path.levels.last));
      bool same(SelectionPattern? other) =>
          other != null &&
          common != null &&
          common.require.length == other.require.length &&
          common.require.containsAll(other.require) &&
          common.reject.length == other.reject.length &&
          common.reject.containsAll(other.reject);
      if (common == null || same(last.match) || same(last.backup)) {
        next.add(path);
        continue;
      }
      final refined = Level(last.stage, last.match,
          taught: last.taught,
          turn: last.turn,
          backup: common,
          later: last.later,
          titles: last.titles,
          template: last.template,
          rendered: last.rendered,
          repeated: last.repeated);
      next.add(RouteBranch([...path.levels.take(depth), refined],
          guards: path.guards, label: path.label));
      changed = true;
    }
    return changed ? ReadPlan.combine(next) : null;
  }
}

/// Kept only while the editor is open. Distinct works can teach the same
/// selector, and thus still count as separate observations.
class ReadingExample {
  final RouteBranch path;
  final Uri location;
  final ExampleRange? range;
  ReadingExample(Journey route)
      : path = route.branch,
        location = route.page.source.url,
        range = ExampleRange.capture(route);
}
