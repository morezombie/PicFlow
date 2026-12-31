part of 'induction.dart';

/// Several descriptors can select precisely the same rows. Never let the
/// first CSS token encountered decide what a subscription will remember.
/// The partitions mirror Induction.options (kind, area, origin). Inside
/// one partition a shared token is exact iff its support equals row count.
class _ScopeCompiler {
  final Source page;
  final Map<String, List<int>> index;
  final _counts = <String, Map<(Area, String), int>>{};
  _ScopeCompiler(this.page, this.index);

  int _support(String token, Area area, String origin) {
    final ids = index[token];
    if (ids == null) return 0;
    final counts = _counts.putIfAbsent(token, () {
      final map = <(Area, String), int>{};
      for (final id in ids) {
        final hit = page.nodes[id];
        final channel = hit.features.firstWhere((s) => s.startsWith('origin:'));
        final key = (hit.area, channel);
        map[key] = (map[key] ?? 0) + 1;
      }
      return map;
    });
    return counts[(area, origin)] ?? 0;
  }

  Set<String> choose(List<Occurrence> rows, Set<String> common,
      Set<String> scope, Set<String> seed, List<String> structure,
      {required bool mixed}) {
    final origin = scope.where((s) => s.startsWith('origin:')).firstOrNull;
    if (origin == null) return {...scope, ...seed};
    final area = rows.first.area;
    bool exact(String token) =>
        index[token]?.length == rows.length ||
        _support(token, area, origin) == rows.length;

    final semantic = common.where(_semantic).toList()..sort(_rank);
    final topic = semantic.where((s) => s.startsWith('topic:')).firstOrNull;
    final landmarks = semantic.where((s) => !s.startsWith('topic:'));
    final role = mixed ? topic : null;
    final head = common.where((s) => s.startsWith('heading:')).firstOrNull;

    // Keep a named rail when its title actually separates siblings. A
    // heading above the entire content is often a changing work title.
    final candidates = <String>[
      if (role != null) role,
      if (head != null && _support(origin, area, origin) > rows.length) head,
      ...landmarks,
      ...structure,
    ];
    final anchor = candidates.where(exact).firstOrNull;
    final primary = <String>{
      ...scope,
      if (anchor == null) ...seed else anchor,
      if (role != null) role,
    };
    // Do not reduce a precise compound region to a single global attribute.
    if (!primary.any(_semantic) && !primary.contains(head)) {
      if (landmarks.isNotEmpty) {
        primary.add(landmarks.first);
      } else if (primary.length == scope.length && structure.isNotEmpty) {
        primary.add(structure.first);
      }
    }
    return primary;
  }
}
