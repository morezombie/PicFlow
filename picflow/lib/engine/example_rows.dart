import 'induction.dart';
import 'model.dart';
import 'list_search.dart';

/// One visible row per destination. A demonstration still needs the exact
/// occurrence that supplied its structural features. Never pool DOM tokens
/// from different positions or merge works because they share a poster.
class ExampleRow {
  final Occurrence primary;
  final List<Occurrence>? _references;
  ExampleRow._(this.primary, this._references);
  int get count => _references?.length ?? 1;
  Occurrence at(int index) => _references?[index] ?? primary;

  bool marked(Lesson lesson) {
    for (var i = 0; i < count; i++) {
      final id = at(i).id;
      if (lesson.wanted.contains(id) || lesson.excluded.contains(id)) {
        return true;
      }
    }
    return false;
  }

  bool matched(Set<int> hits) {
    for (var i = 0; i < count; i++) {
      if (hits.contains(at(i).id)) return true;
    }
    return false;
  }

  Occurrence display(
      Lesson lesson, Set<int> hits, String query, StudyLabels labels) {
    if (count == 1) return primary;
    Occurrence? matching, searched;
    for (var i = 0; i < count; i++) {
      final row = at(i);
      if (lesson.wanted.contains(row.id) || lesson.excluded.contains(row.id)) {
        return row;
      }
      if (hits.contains(row.id)) matching ??= row;
      if (query.isNotEmpty &&
          searched == null &&
          labels.occurrence(row).contains(query)) searched = row;
    }
    return searched ?? matching ?? primary;
  }

  String text(StudyLabels labels) {
    final others = _references;
    if (others == null) return labels.occurrence(primary);
    return others.map(labels.occurrence).join('\n');
  }
}

class ExampleRows {
  final _groups = <Kind, List<ExampleRow>>{};
  List<ExampleRow> operator [](Kind kind) => _groups[kind] ?? const [];

  ExampleRows(Source page, Iterable<Kind> kinds) {
    final targets = page.targets;
    for (final kind in kinds) {
      final source = page.nodes.where((row) => row.entry.kind == kind);
      final best = targets.distinct(source);
      if (best.isEmpty) continue;
      final first = <Uri, Occurrence>{};
      final repeated = <Uri, List<Occurrence>>{};
      for (final row in source) {
        final key = targets.target(row);
        final previous = first[key];
        if (previous == null) {
          first[key] = row;
        } else {
          (repeated[key] ??= [previous]).add(row);
        }
      }
      _groups[kind] = [
        for (final row in best) ExampleRow._(row, repeated[targets.target(row)])
      ];
    }
  }
}
