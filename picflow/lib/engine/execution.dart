import 'dart:typed_data';
import 'addresses.dart';
import 'model.dart';
import 'template.dart';
import 'plan.dart';

part 'replay.dart';
part 'turn_table.dart';
part 'turn_options.dart';

enum Advisory {
  equivalent('后续页格式有变化，已按同类链接继续读取'),
  changed('版式有变化，使用备用范围'),
  omitted('已略过与所选类型不同的内容'),
  unrecognized('页面还有内容，但与选取时的类型不同。请重选本层。'),
  uncertain('部分内容与原来的版式不同，可调整范围'),
  linked('这张图片还链接到其他内容，可调整范围查看入口'),
  sparse('此页只匹配到一项，可调整选取范围'),
  limited('页面过大，仅处理了部分内容'),
  dynamic('页面可能还会动态加载内容'),
  navigation('存在多个翻页方向，请指定下一页'),
  endUnknown('没有可靠的后续链接'),
  missing('页面结构已变化，请重新选取内容');

  final String label;
  const Advisory(this.label);
}

/// Counters for one projection, never an inferred site-wide total.
class SelectionCounts {
  final int shown, repeated, disallowed;
  final Map<ContentRole, int> excluded;
  const SelectionCounts(
      this.shown, this.repeated, this.disallowed, this.excluded);
  int get matched =>
      shown +
      repeated +
      disallowed +
      excluded.values.fold<int>(0, (a, b) => a + b);
}

class Projection {
  final List<Occurrence> hits;
  final List<Entry> entries;
  final Uri? next;
  final Set<Advisory> notes;
  final SelectionCounts? counts;
  const Projection(this.hits, this.entries, this.next, this.notes,
      [this.counts]);
}

typedef RouteProjection = ({ReadPlan plan, Projection content});
typedef _Ranked = ({ReadPlan plan, Projection content, int score});

/// Resolve candidates without touching the network. The same interpreter is
/// used by study, preview, a saved subscription and a saved work.
class Interpreter {
  const Interpreter();

  bool _sameContent(_Ranked a, _Ranked b) {
    // A named selection has a user-visible identity and its own cursor.
    if (a.plan.root &&
        (a.plan.label.isNotEmpty || b.plan.label.isNotEmpty) &&
        a.plan.branch != b.plan.branch) return false;
    if (a.plan.current.stage != b.plan.current.stage ||
        a.content.next != b.content.next) return false;
    final left = a.content.entries, right = b.content.entries;
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (left[i].url != right[i].url) return false;
    }
    // Equal chapter links may still have different child rules. The program
    // retains all eligible descendants under their observed prefix.
    return !a.plan.current.stage.branches ||
        a.plan.paths[a.plan.branch].same(b.plan.paths[b.plan.branch]);
  }

  ({
    ReadPlan plan,
    Projection content,
    List<RouteProjection> others,
    List<ReadPlan> unavailable
  }) resolve(Source source, ReadPlan requested, {bool onlySelected = false}) {
    final ranked = <_Ranked>[];
    final unavailable = <ReadPlan>[];
    Projection? failed;
    final eligible = onlySelected
        ? [requested]
        : requested.alternatives(source.url).toList(growable: false);
    final replay = _Replay(source, eligible);
    for (final path in eligible) {
      final projection = path.pinned
          ? _follow(source, path.current, replay)
          : _run(source, path.current, replay);
      if (projection.entries.isEmpty) {
        // A mixed directory naturally leads to several different kinds of
        // child pages. Only root choices represent independently saved lists.
        if (requested.root && !requested.pinned) unavailable.add(path);
        if (path == requested || failed == null) failed = projection;
        continue;
      }
      final stage = path.current.stage;
      final votes = path.affinity(source.url) +
          (path.branch == requested.branch ? (requested.root ? 22 : 3) : 0) +
          (projection.notes.contains(Advisory.changed) ? -16 : 0) +
          (projection.notes.contains(Advisory.sparse) ? -24 : 0) +
          (projection.notes.contains(Advisory.linked) ? -26 : 0) +
          (projection.notes.contains(Advisory.uncertain) ? -24 : 0) +
          (stage == Stage.films &&
                  projection.hits.any((n) => n.has('origin:video'))
              ? 14
              : 0) +
          (stage == Stage.pictures && projection.entries.length > 1 ? 10 : 0) +
          (stage == Stage.chapters &&
                  projection.hits.any((n) => n.has('hint:chapter'))
              ? 16
              : 0) +
          (projection.hits.every((n) => n.has('hint:linked-card')) ? -20 : 0);
      final candidate = (plan: path, content: projection, score: votes);
      final same = ranked.indexWhere((v) => _sameContent(v, candidate));
      if (same >= 0) {
        if (ranked[same].score >= votes) continue;
        ranked.removeAt(same);
      }
      final before = ranked.indexWhere((v) => votes > v.score);
      ranked.insert(before < 0 ? ranked.length : before, candidate);
    }
    if (ranked.isEmpty) {
      return (
        plan: requested,
        content: failed ?? run(source, requested.layoutFor(source)),
        unavailable: const <ReadPlan>[],
        others: const <RouteProjection>[]
      );
    }
    // An explicit default wins on a healthy root. Child pages still rank
    // every eligible representation using the actual content of this work.
    if (requested.root) {
      final chosen = ranked.indexWhere((candidate) =>
          candidate.plan.branch == requested.branch &&
          !candidate.content.notes.any(const {
            Advisory.sparse,
            Advisory.linked,
            Advisory.changed,
            Advisory.uncertain
          }.contains));
      if (chosen > 0) ranked.insert(0, ranked.removeAt(chosen));
    }
    final best = ranked.first;
    return (
      plan: best.plan,
      unavailable: List.unmodifiable(unavailable),
      content: best.content,
      others: [
        for (final item in ranked.skip(1))
          (plan: item.plan, content: item.content)
      ]
    );
  }

  List<int> _candidates(Source page, Kind kind, SelectionPattern pattern) {
    final index = page.postings[kind];
    if (index == null) return const [];
    List<int>? smallest;
    for (final key in pattern.require) {
      final matches = index[key];
      if (matches == null) return const [];
      if (smallest == null || matches.length < smallest.length) {
        smallest = matches;
      }
    }
    return smallest ?? const [];
  }

  List<Occurrence> select(Source page, Kind kind, SelectionPattern pattern) => [
        for (final id in _candidates(page, kind, pattern))
          if (pattern.accepts(page.nodes[id].features)) page.nodes[id]
      ];

  /// Candidates already have dense document IDs. Union clauses before
  /// materializing hits, so overlapping examples don't multiply allocations.
  List<Occurrence> _primary(Source page, Level level) {
    final kind = level.stage.kind;
    if (level.also.isEmpty) return select(page, kind, level.match);
    final rows = page.nodes;
    final mask = Uint8List((rows.length + 7) >> 3);
    var first = mask.length, last = -1;
    for (final pattern in [level.match, ...level.also]) {
      for (final id in _candidates(page, kind, pattern)) {
        final address = id >> 3;
        final flag = 1 << (id & 7);
        if ((mask[address] & flag) != 0 ||
            !pattern.accepts(rows[id].features)) {
          continue;
        }
        mask[address] |= flag;
        if (address < first) first = address;
        if (address > last) last = address;
      }
    }
    final hits = <Occurrence>[];
    for (var byte = first; byte <= last; byte++) {
      var value = mask[byte];
      while (value != 0) {
        final bit = value & -value;
        hits.add(rows[(byte << 3) + bit.bitLength - 1]);
        value ^= bit;
      }
    }
    return hits;
  }

  Projection run(Source page, Level level) => _run(page, level, null);
  Projection follow(Source page, Level root) => _follow(page, root, null);

  Projection _follow(Source page, Level root, _Replay? replay) {
    final result = _run(page, root.onPage(page.form), replay);
    if (result.entries.isNotEmpty ||
        result.notes.contains(Advisory.unrecognized) ||
        root.later.containsKey(page.form) ||
        root.stage != Stage.works && root.stage != Stage.chapters ||
        root.taught ||
        root.turn.mode != TurnMode.infer ||
        root.also.isNotEmpty ||
        root.match.reject.isNotEmpty ||
        !root.template.transferable) return result;
    final rows = root.template.equivalentList(page);
    if (rows == null) return result;
    final scope = root.template.project(rows, replay?.targets ?? page.targets);
    if (scope.fit != TemplateFit.consistent ||
        scope.hits.isEmpty ||
        scope.omitted) {
      return result;
    }
    return _project(
        page, root, scope.hits, scope.fit, {Advisory.equivalent}, scope);
  }

  Projection _run(Source page, Level level, _Replay? replay) {
    final notes = <Advisory>{};
    final targets = replay?.targets ?? page.targets;
    final primary = replay?.select(level) ?? _primary(page, level);
    var scope = level.template.project(primary, targets);
    final hits = scope.hits;
    final backup = level.backup;
    if (backup != null &&
        level.also.isEmpty &&
        (hits.isEmpty || level.repeated && hits.length == 1)) {
      final candidates = replay?.alternate(level.stage.kind, backup) ??
          select(page, level.stage.kind, backup);
      final fallback = level.template.project(candidates, targets);
      final other = fallback.hits;
      if (fallback.fit == TemplateFit.consistent &&
          other.isNotEmpty &&
          (hits.isEmpty ||
              other.length > 1 &&
                  other.any((n) =>
                      targets.target(n) == targets.target(hits.single)))) {
        notes.add(Advisory.changed);
        scope = fallback;
      }
    }
    if (scope.omitted) notes.add(Advisory.omitted);
    return _project(page, level, scope.hits, scope.fit, notes, scope);
  }

  /// Called during induction only. The posting-list intersection already
  /// supplied these hits in document order. Reuse them as the visible
  /// projection without evaluating a new selector over the same page.
  Projection fromSelection(
          Source page, Level level, List<Occurrence> selected) =>
      _project(page, level, selected, TemplateFit.consistent, {});

  Projection _project(Source page, Level level, List<Occurrence> hits,
      TemplateFit fit, Set<Advisory> notes,
      [ScopeMatch? scope]) {
    SelectionCounts? counts(int shown) => scope == null
        ? null
        : SelectionCounts(
            shown, scope.repeated, hits.length - shown, scope.excluded);
    if (fit == TemplateFit.conflicting) {
      notes.add(Advisory.unrecognized);
      return Projection(const [], const [], null, notes, counts(0));
    }
    if (fit == TemplateFit.uncertain) notes.add(Advisory.uncertain);
    if (hits.isEmpty) notes.add(Advisory.missing);
    if (level.stage == Stage.pictures &&
        hits.length == 1 &&
        hits.single.destination != null &&
        !hits.single.has('hint:original')) {
      notes.add(Advisory.linked);
    }
    if (level.repeated && hits.length == 1) notes.add(Advisory.sparse);
    if (page.truncated) notes.add(Advisory.limited);
    if (page.interactive) notes.add(Advisory.dynamic);
    final items = entries(page, level.stage, hits);
    final next = continuation(page, level.turn, notes,
        directory: level.stage.branches, hits: hits);
    return Projection(hits, items, next, notes, counts(items.length));
  }

  List<Entry> entries(Source page, Stage stage, List<Occurrence> hits) {
    final items = <Entry>[];
    for (final hit in hits) {
      final e = hit.entry;
      if (e.kind == Kind.album &&
          (!pageAllowed(e.url, from: page.url) || e.url == page.url)) continue;
      if (!valid(e.url) || subscriptionAction(e.url)) continue;
      items.add(switch (stage) {
        Stage.works => e.asWork(),
        Stage.chapters => e.asChapter(),
        Stage.panels => PanelLink(e),
        _ => e
      });
    }
    return items;
  }

  static final _indices = Expando<_TurnTable>();
  static final _directories = Expando<_Advance>();
  static final _documents = Expando<_Advance>();

  List<PageLink> turns(Source page, Iterable<Occurrence> hits) {
    if (page.navigation.isEmpty) return const [];
    final table = _indices[page] ??= _TurnTable(page);
    return table.forSelection(hits);
  }

  Uri? continuation(Source page, Turn turn, Set<Advisory> notes,
      {required bool directory, Iterable<Occurrence> hits = const []}) {
    if (turn.mode == TurnMode.stop) return null;
    final options = turns(page, hits);
    if (options.isEmpty) return null;
    final cache = directory ? _directories : _documents;
    final _Advance picked;
    if (turn.match == null && hits.isNotEmpty) {
      picked = cache[options] ??=
          _Advance.find(options, null, directory: directory, scoped: true);
    } else {
      picked = _Advance.find(options, turn.match,
          directory: directory, scoped: false);
    }
    if (picked.note case final hint?) notes.add(hint);
    return picked.url;
  }

  Turn chooseTurn(Source page, PageLink link,
      {Iterable<Occurrence> hits = const []}) {
    final links = turns(page, hits);
    if (!links.contains(link) || !pageAllowed(link.url, from: page.url)) {
      throw const FormatException('请选择本站的后续页面');
    }
    return TurnOptions._compile(links, link);
  }
}
