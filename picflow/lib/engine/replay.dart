part of 'execution.dart';

/// A stored program names a small set of selections up front. Newly
/// downloaded pages can be scanned once without allocating a posting list
/// for every CSS class, card, landmark and path on the page.
class _Replay {
  final Source source;
  final _lanes = <Kind, _Lane>{};
  final _matches = <Level, List<Occurrence>>{};
  late final TargetIndex targets;
  _Replay(this.source, Iterable<ReadPlan> routes) {
    for (final path in routes) {
      final level = path.layoutFor(source);
      if (_matches.containsKey(level)) continue;
      final sink = _matches[level] = <Occurrence>[];
      final lane = _lanes.putIfAbsent(level.stage.kind, _Lane.new);
      for (final pattern in [level.match, ...level.also]) {
        lane.add(pattern, sink);
      }
    }
    targets = TargetIndex(source.nodes,
        kinds: _lanes.keys.toSet(),
        onOccurrence: (node) => _lanes[node.entry.kind]!.accept(node));
  }

  List<Occurrence> select(Level level) => _matches[level]!;

  // A fallback is rare. Do not allocate its result for every successful
  // read. It still uses the same exact pattern predicate and target index.
  Iterable<Occurrence> alternate(Kind kind, SelectionPattern pattern) =>
      source.nodes.where(
          (node) => node.entry.kind == kind && pattern.accepts(node.features));
}

class _Lane {
  final _dispatch =
      <String, List<({SelectionPattern pattern, List<Occurrence> sink})>>{};

  static int _priority(String token) {
    if (token.startsWith('heading:') || token.startsWith('topic:')) return 6;
    if (token.startsWith('region:') || token.startsWith('schema:')) return 5;
    if (token.startsWith('card:') || token.startsWith('band:')) return 4;
    if (token.startsWith('area:') || token.startsWith('origin:')) return 1;
    return 3;
  }

  void add(SelectionPattern pattern, List<Occurrence> sink) {
    final gate =
        pattern.require.reduce((a, b) => _priority(a) >= _priority(b) ? a : b);
    (_dispatch[gate] ??= []).add((pattern: pattern, sink: sink));
  }

  void accept(Occurrence node) {
    // Never let the order of clauses in an OR alter page order.
    if (_dispatch.length > node.features.length) {
      for (final term in node.features) {
        final choices = _dispatch[term];
        if (choices != null) _accept(node, choices);
      }
    } else {
      for (final route in _dispatch.entries) {
        if (node.has(route.key)) _accept(node, route.value);
      }
    }
  }

  void _accept(Occurrence node,
      List<({SelectionPattern pattern, List<Occurrence> sink})> choices) {
    for (final option in choices) {
      if (option.sink.lastOrNull == node) continue;
      if (option.pattern.accepts(node.features)) option.sink.add(node);
    }
  }
}
