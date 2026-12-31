import 'dart:math' as math;
import 'execution.dart';
import 'model.dart';
import 'plan.dart';

part 'scope_compiler.dart';

class Proposal {
  final Level level;
  final Projection result;
  final double score;
  final String reason;
  Proposal(this.level, this.result, this.score, this.reason);
  Stage get stage => level.stage;
  late final List<Entry> items = level.titles.empty
      ? result.entries
      : result.entries
          .where((entry) => level.titles.accepts(entry.label))
          .toList(growable: false);
  bool get branches => stage.branches;

  // Never discard a frame chosen by the reader. Only persist the exclusion
  // when replaying it yields exactly the same ordered body after the cover.
  Proposal withoutCover(Source source, {Uri? selected}) {
    if (stage != Stage.pictures ||
        items.length < 4 ||
        items.first.url == selected ||
        !result.hits.first.has('hint:front-cover') ||
        level.also.isNotEmpty ||
        level.match.reject.length >= 16 ||
        level.match.require.contains('hint:front-cover')) return this;
    final pattern = SelectionPattern(level.match.require,
        except: {...level.match.reject, 'hint:front-cover'});
    final clean = const Induction().propose(
        source,
        Level(level.stage, pattern,
            turn: level.turn,
            rendered: level.rendered,
            repeated: level.repeated,
            taught: selected != null));
    if (clean.items.length != items.length - 1) return this;
    for (var i = 0; i < clean.items.length; i++) {
      if (clean.items[i].url != items[i + 1].url) return this;
    }
    return clean;
  }

  /// Only set after an explicit user choice. Reject GIFs on subsequent
  /// pages as well, without limiting the gallery to the example's count.
  Proposal withoutGifs(Source source) {
    if (stage != Stage.pictures) return this;
    SelectionPattern omit(SelectionPattern p) =>
        SelectionPattern(p.require, except: {...p.reject, 'hint:gif'});
    Level filter(Level l) => Level(l.stage, omit(l.match),
        turn: l.turn,
        template: l.template,
        titles: l.titles,
        backup: l.backup == null ? null : omit(l.backup!),
        also: l.also.map(omit).toList(),
        repeated: l.repeated,
        taught: true,
        rendered: l.rendered,
        autoEnter: l.autoEnter,
        later: l.later.map((form, leaf) => MapEntry(form, filter(leaf))));
    final result = const Induction().propose(source, filter(level));
    final expected =
        items.where((e) => !e.url.path.toLowerCase().endsWith('.gif')).toList();
    if (expected.isEmpty ||
        result.items.length != expected.length ||
        !expected.indexed.every((e) => result.items[e.$1].url == e.$2.url)) {
      throw const FormatException('这个范围无法单独去掉 GIF，请重新选择。');
    }
    return result;
  }

  /// Role changes are local to the published links. Reuse the ordered hits,
  /// pagination and selection evidence without parsing the document again.
  Proposal directory(Source source, Stage role) {
    if (stage == role) return this;
    final next = level.asDirectory(role);
    final entries = const Interpreter().entries(source, role, result.hits);
    return Proposal(
        next,
        Projection(
            result.hits, entries, result.next, result.notes, result.counts),
        score,
        reason);
  }
}

int _weight(String token) {
  if (token.startsWith('heading:')) return 99;
  if (token.startsWith('topic:')) return 106;
  if (token.startsWith('schema:')) return 103;
  if (token.startsWith('section:')) return 102;
  if (token.startsWith('card:')) return 101;
  if (token.startsWith('band:')) return 94;
  if (token.startsWith('region:')) return 98;
  if (token.startsWith('group:')) return 91;
  if (token.startsWith('row:')) return 90;
  if (token.startsWith('inside:')) return 87;
  if (token.startsWith('self:')) return 82;
  if (token.startsWith('tree:')) return 76;
  if (token.startsWith('family:')) return 73;
  if (token.startsWith('path:')) return 69;
  if (token.startsWith('area:')) return 65;
  if (token.startsWith('origin:')) return 60;
  if (token == 'hint:slide') return 96;
  if (token == 'hint:reader') return 104;
  if (token == 'hint:chapter' || token == 'hint:standalone') return 85;
  if (token.startsWith('hint:')) return 51;
  return 30;
}

bool _structural(String token) =>
    token.startsWith('card:') ||
    token.startsWith('band:') ||
    token.startsWith('row:') ||
    token.startsWith('tree:') ||
    token.startsWith('group:') ||
    token.startsWith('family:') ||
    token.startsWith('path:') ||
    token == 'hint:slide' ||
    token == 'hint:reader' ||
    token == 'hint:chapter' ||
    token == 'hint:standalone';

bool _semantic(String token) =>
    token.startsWith('topic:') ||
    token.startsWith('schema:') ||
    token.startsWith('section:') ||
    token.startsWith('region:') ||
    token.startsWith('inside:') ||
    token.startsWith('self:');

int _rank(String a, String b) {
  final diff = _weight(b) - _weight(a);
  return diff != 0 ? diff : a.compareTo(b);
}

Set<String> _intersection(List<Occurrence> nodes) {
  if (nodes.isEmpty) return {};
  final shared = {...nodes.first.features};
  for (final hit in nodes.skip(1)) {
    shared.removeWhere((key) => !hit.has(key));
    if (shared.isEmpty) break;
  }
  return shared;
}

Stage _classify(List<Occurrence> hits) {
  final kind = hits.first.entry.kind;
  if (kind == Kind.image) return Stage.pictures;
  if (kind == Kind.video) return Stage.films;
  if (hits.where((e) => e.has('hint:chapter')).length * 2 > hits.length) {
    return Stage.chapters;
  }
  return Stage.works;
}

/// Keep full equality on ordered IDs. A hash collision must never discard
/// a different region, even in an exceptionally large index.
class _Series<T> {
  final List<T> values;
  _Series(this.values);
  @override
  late final int hashCode = Object.hashAll(values);
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _Series<T> || other.values.length != values.length) {
      return false;
    }
    for (var i = 0; i < values.length; i++) {
      if (other.values[i] != values[i]) return false;
    }
    return true;
  }
}

/// A broad fallback may be considered by hundreds of narrower regions.
/// Resolve it once per area, origin and structural cue. Store URL order only.
class _Alternatives {
  final Source page;
  final Kind kind;
  final _cache = <(String, String, String), _Series<Uri>>{};
  _Alternatives(this.page, this.kind);

  SelectionPattern? equivalent(_Series<Uri> group, Set<String> scope,
      List<String> structure, SelectionPattern primary) {
    if (group.values.length < 2 ||
        !primary.require.any(_semantic) ||
        primary.require
            .any((k) => k.startsWith('topic:') || k.startsWith('heading:'))) {
      return null;
    }
    final area = scope.where((s) => s.startsWith('area:')).firstOrNull ?? '';
    final origin =
        scope.where((s) => s.startsWith('origin:')).firstOrNull ?? '';
    for (final token in structure) {
      if (token == 'hint:standalone') continue;
      final ids = page.postings[kind]?[token];
      if (ids == null || ids.length < group.values.length) continue;
      final series = _cache.putIfAbsent((area, origin, token), () {
        final ordered = <Uri>{};
        for (final id in ids) {
          final hit = page.nodes[id];
          if (hit.features.containsAll(scope)) {
            ordered.add(page.targets.target(hit));
          }
        }
        return _Series(ordered.toList(growable: false));
      });
      if (series == group) return SelectionPattern({...scope, token});
    }
    return null;
  }
}

/// Candidates are derived from repeated regions, navigation roles and URL
/// shapes. No site name, predefined selector or sample URL is consulted.
class Induction {
  static const interpreter = Interpreter();
  const Induction();

  List<Proposal> options(Source page) {
    final candidates = <(Kind, _Series<Uri>), Proposal>{};
    for (final bucket in page.postings.entries) {
      final kind = bucket.key;
      final index = bucket.value;
      final seen = <_Series<int>>{};
      // Different filters may describe exactly the same nodes. Preserve
      // categorical evidence when a mixed list is split by URL family first.
      final topics = <Area, Set<WorkTopic>>{};
      if (kind == Kind.album) {
        for (final topic in WorkTopic.values) {
          for (final id in index[topic.token] ?? const <int>[]) {
            (topics[page.nodes[id].area] ??= {}).add(topic);
          }
        }
      }
      final backups = _Alternatives(page, kind);
      final compiler = _ScopeCompiler(page, index);
      void consider(List<int> ids, Set<String> terms) {
        if (ids.isEmpty || !seen.add(_Series(ids))) return;
        final raw = ids.map((i) => page.nodes[i]).toList(growable: false);
        final distinct = page.targets.distinct(raw);
        if (distinct.isEmpty) return;
        final series =
            _Series(distinct.map(page.targets.target).toList(growable: false));
        final group = (kind, series);
        final stage = _classify(distinct);
        final shared = _intersection(raw);
        final scope = shared
            .where((s) => s.startsWith('area:') || s.startsWith('origin:'))
            .toSet();
        final structure = shared.where(_structural).toList()..sort(_rank);
        final primary = compiler.choose(raw, shared, scope, terms, structure,
            mixed: (topics[raw.first.area]?.length ?? 0) > 1);
        final pattern = SelectionPattern(primary);
        final backup = backups.equivalent(series, scope, structure, pattern);
        final level = Level(stage, pattern,
            backup: backup,
            repeated: distinct.length > 1,
            rendered: page.surface == Surface.rendered);
        final proposed =
            _score(level, interpreter.fromSelection(page, level, distinct));
        if (proposed.items.isEmpty) return;
        final current = candidates[group];
        if (current == null ||
            current.score < proposed.score ||
            current.score == proposed.score &&
                current.level.match.require.length > primary.length) {
          candidates[group] = proposed;
        }
      }

      // Partition locally, keeping a one-entry page eligible. The work is
      // proportional to indexed features rather than every pair of links.
      for (final group in index.entries) {
        final key = group.key;
        if (!(key.startsWith('origin:') ||
            key.startsWith('heading:') ||
            _semantic(key) ||
            _structural(key) ||
            key == 'hint:cover' ||
            key == 'hint:card-owner' ||
            key == 'hint:panel' ||
            key == 'hint:structured')) continue;
        final single = key.startsWith('origin:') ||
            key == 'hint:reader' ||
            key == 'section:body' ||
            key.startsWith('topic:') ||
            key == 'hint:chapter';
        if (group.value.length == 1 && !single) continue;
        final partitions = <(Area, String), List<int>>{};
        for (final id in group.value) {
          final node = page.nodes[id];
          final origin =
              node.features.firstWhere((t) => t.startsWith('origin:'));
          (partitions[(node.area, origin)] ??= []).add(id);
        }
        for (final part in partitions.values) {
          if (part.length < 2 && !single) continue;
          consider(part, {key});
          if (part.length >= 3 &&
              (_semantic(key) ||
                  key.startsWith('origin:') ||
                  key.startsWith('row:'))) {
            final facets = <String, List<int>>{};
            for (final id in part) {
              for (final token in page.nodes[id].features) {
                if (token.startsWith('family:') ||
                    token.startsWith('path:') ||
                    const {'hint:cover', 'hint:chapter', 'hint:standalone'}
                        .contains(token)) {
                  (facets[token] ??= []).add(id);
                }
              }
            }
            for (final subset in facets.entries) {
              if (subset.value.length >= 2 &&
                  subset.value.length < part.length) {
                consider(subset.value, {key, subset.key});
              }
            }
          }
        }
      }
    }
    final ranked = candidates.values.toList()
      ..sort((a, b) {
        final order = b.score.compareTo(a.score);
        return order == 0 ? b.items.length.compareTo(a.items.length) : order;
      });
    return ranked;
  }

  Proposal propose(Source page, Level level) =>
      _score(level, interpreter.run(page, level));

  Proposal _score(Level level, Projection result) {
    final hits = result.hits;
    if (hits.isEmpty || result.entries.isEmpty) {
      return Proposal(level, result, double.negativeInfinity, '没有匹配内容');
    }
    final n = hits.length;
    final terms = <String, int>{};
    var sum = 0;
    for (final hit in hits) {
      sum += hit.quality +
          switch (hit.area) {
            Area.main => 20,
            Area.article => 23,
            Area.unknown => 0,
            Area.menu =>
              hit.has('hint:chapter') || hit.has('hint:reader') ? 0 : -55,
            Area.related => -48,
            Area.sidebar => -43,
            Area.footer => -78,
          };
      for (final key in hit.features) {
        terms[key] = (terms[key] ?? 0) + 1;
      }
    }
    double ratio(String term) => (terms[term] ?? 0) / n;
    final repeated = ratio('hint:repeat');
    sum += (n *
            (ratio('schema:articlebody') * 18 +
                ratio('schema:thumbnailurl') * (-15) +
                ratio('section:body') * 12 +
                ratio('hint:card') * (level.stage.branches ? 13 : -5)))
        .round();
    final covers = ratio('hint:cover');
    final chapters = ratio('hint:chapter');
    final visual = ratio('hint:linked-card');
    final poster = ratio('hint:artwork-only');
    final sameCard = ratio('hint:in-work');
    final isolated = ratio('hint:standalone');
    final navigation = ratio('hint:section');
    final heading = hits.first.heading;
    final reason = <String>[
      if (heading != null && hits.every((e) => e.heading == heading))
        '「$heading」',
      for (final topic in WorkTopic.values)
        if (level.match.require.contains(topic.token)) topic.label,
      if (ratio('hint:auxiliary') > .7)
        '作者或附属链接'
      else if (ratio('hint:teaser') > .7)
        '视频预览'
      else if (ratio('hint:frame') > .7 && level.stage.branches)
        '本站播放页'
      else if (ratio('hint:reader') > .7)
        '阅读入口'
      else if (poster > .6)
        '封面或海报'
      else if (sameCard > .6 && level.stage == Stage.pictures)
        '卡片配图'
      else if (chapters > .5)
        '章节标题'
      else if (covers > .6)
        '带封面'
      else if (visual > .6)
        '作品缩略图'
      else if (ratio('section:body') > .8)
        '文章正文区'
      else if (ratio('hint:slide') > .8)
        '轮播图片'
      else if (ratio('hint:original') > .5)
        '链接原图'
      else if (ratio('hint:primary-entity') > .5)
        '网页标注的正文'
      else if (ratio('hint:structured') > .5)
        '网页声明'
      else if (repeated > .5)
        '重复排版',
      if (hits.first.area == Area.article) '文章正文',
      if (result.next != null) '可翻页',
    ];
    final cohesion = terms.entries.any((e) =>
        e.value == n &&
        (e.key.startsWith('row:') || e.key.startsWith('region:')));
    // A standalone thumbnail above a row of full-size frames often
    // shares their outer container. Prefer the inner, repeated region.
    final leadingThumb = level.stage == Stage.pictures &&
        n >= 4 &&
        hits.first.has('inside:thumb') &&
        terms['inside:thumb'] == 1 &&
        hits.first.entry.url.host != hits[1].entry.url.host &&
        hits
            .skip(1)
            .every((hit) => hit.entry.url.host == hits[1].entry.url.host);
    final score = sum / n -
        (leadingThumb ? 12 : 0) +
        math.min(32, math.log(n) * 9) +
        repeated * 8 +
        ratio('hint:primary-entity') * 14 +
        (level.stage == Stage.pictures && n > 1 ? ratio('hint:slide') * 8 : 0) +
        (cohesion ? 7 : 0) +
        (level.backup != null ? 2 : 0) +
        chapters * 25 +
        ratio('hint:reader') * 16 -
        visual * 37 -
        poster * 39 -
        sameCard * isolated * 27 -
        navigation * 30 +
        (level.stage == Stage.films ? 14 : 0) +
        (level.stage.branches && n == 1 ? -14 : 0) +
        (level.stage.branches && n >= 2 && covers > .65 ? 17 : 0) +
        (result.next != null ? 5 : 0);
    return Proposal(level, result, score.toDouble(),
        reason.isEmpty ? '页面内容' : reason.join(' · '));
  }
}

class Lesson {
  final Source page;
  final Set<int> wanted, excluded;
  Lesson(this.page,
      {Iterable<int> wanted = const [], Iterable<int> excluded = const []})
      : wanted = Set.unmodifiable(wanted),
        excluded = Set.unmodifiable(excluded) {
    if (this.wanted.any(this.excluded.contains) ||
        [...this.wanted, ...this.excluded]
            .any((n) => n < 0 || n >= page.nodes.length)) {
      throw const FormatException('页面已刷新，请重新选择');
    }
  }
  factory Lesson.fromMarks(Source page, {Kind? kind}) {
    final chosen = page.nodes.where(
        (n) => n.marker == 'include' && (kind == null || n.entry.kind == kind));
    final rejected = page.nodes.where(
        (n) => n.marker == 'exclude' && (kind == null || n.entry.kind == kind));
    return Lesson(page,
        wanted: chosen.map((e) => e.id), excluded: rejected.map((e) => e.id));
  }

  /// Replacing the occurrence changes the *location* of this example. It
  /// cannot create a second vote for the same destination. Browser marks
  /// with conflicting signs still require an explicit user correction.
  Lesson change(int id, {bool? include}) {
    final chosen = page.nodes[id];
    final target = page.targets.target(chosen);
    bool other(int value) {
      final entry = page.nodes[value];
      return entry.entry.kind != chosen.entry.kind ||
          page.targets.target(entry) != target;
    }

    return Lesson(page,
        wanted: {...wanted.where(other), if (include == true) id},
        excluded: {...excluded.where(other), if (include == false) id});
  }
}

class _RequiresSplit implements Exception {
  const _RequiresSplit();
}

/// Learn a conjunction of structural facts from inclusions and exclusions.
/// Unlike choosing a candidate by rank, this can isolate a range that was
/// absent from the initial proposals. IDs and example URLs never enter a plan.
class Teaching {
  const Teaching();
  static const engine = Induction();
  static const interpreter = Interpreter();

  Proposal learn(Lesson lesson,
      {Stage? as, Turn turn = const Turn.auto(), bool narrow = false}) {
    final page = lesson.page;
    final positives = lesson.wanted.map((i) => page.nodes[i]).toList();
    if (positives.isEmpty) throw const FormatException('请先选一项想看的内容');
    final kind = positives.first.entry.kind;
    if (positives.any((e) => e.entry.kind != kind) ||
        as != null && as.kind != kind) {
      throw const FormatException('每层只选一种内容，请先选择作品链接，进入作品后再选图片。');
    }
    final negatives = lesson.excluded
        .map((i) => page.nodes[i])
        .where((e) => e.entry.kind == kind)
        .toList();
    final forbidden = negatives.map(page.targets.target).toSet();
    if (positives.any((hit) => forbidden.contains(page.targets.target(hit)))) {
      throw const FormatException('同一项同时标为想要和排除，请取消其中一个标记。');
    }
    final segments = <(Area, String), List<Occurrence>>{};
    for (final node in positives) {
      final origin =
          node.features.firstWhere((key) => key.startsWith('origin:'));
      (segments[(node.area, origin)] ??= []).add(node);
    }
    if (segments.length > 8) throw const FormatException('已选择过多不同区域，请分开订阅。');
    final clauses = <SelectionPattern>[];
    // Exclude every occurrence of a rejected destination on this page.
    final avoid = page.nodes
        .where((n) =>
            n.entry.kind == kind && forbidden.contains(page.targets.target(n)))
        .toList();
    final outstanding = segments.values.toList();
    while (outstanding.isNotEmpty) {
      final group = outstanding.removeLast();
      try {
        clauses.add(_clause(page, group, avoid, narrow: narrow));
      } on _RequiresSplit {
        if (clauses.length + outstanding.length >= 7) {
          throw const FormatException('想要的内容跨越太多不同区域，请分成两个订阅。');
        }
        final key = _partition(group, avoid);
        if (key == null) {
          throw const FormatException('这些内容的排版完全相同，无法分开。可以改选外层作品或取消排除项。');
        }
        outstanding.add(group.where((e) => !e.has(key)).toList());
        outstanding.add(group.where((e) => e.has(key)).toList());
      }
    }
    clauses.sort((a, b) => a.require.join('|').compareTo(b.require.join('|')));
    final stage = as ?? _classify(positives);
    final level = Level(stage, clauses.first,
        also: List.unmodifiable(clauses.skip(1)),
        turn: turn,
        taught: true,
        rendered: page.surface == Surface.rendered);
    final raw = engine.propose(page, level);
    final found = raw.items.map(page.targets.of).toSet();
    if (!positives.every((hit) => found.contains(page.targets.target(hit))) ||
        forbidden.any(found.contains)) {
      throw const FormatException('暂时无法区分这些内容，请补选同组的另一项。');
    }
    final learned = Level(stage, level.match,
        also: level.also,
        turn: turn,
        taught: true,
        repeated: raw.items.length > 1,
        rendered: level.rendered);
    return Proposal(learned, raw.result, raw.score, raw.reason);
  }

  /// A single conjunction can be impossible when the wanted examples span
  /// two card layouts and the exclusion sits between them. Split on a shared
  /// structural distinction, then solve both groups with the same exclusions.
  String? _partition(List<Occurrence> wanted, List<Occurrence> avoid) {
    final counts = <String, int>{}, bad = <String, int>{};
    for (final hit in wanted) {
      for (final term in hit.features) {
        counts[term] = (counts[term] ?? 0) + 1;
      }
    }
    for (final hit in avoid) {
      for (final term in hit.features) {
        if (counts.containsKey(term)) bad[term] = (bad[term] ?? 0) + 1;
      }
    }
    String? best;
    var score = -double.infinity;
    for (final e in counts.entries) {
      final key = e.key;
      if (e.value == wanted.length ||
          key.startsWith('area:') ||
          key.startsWith('origin:')) continue;
      final pos = e.value / wanted.length;
      final neg = (bad[key] ?? 0) / math.max(1, avoid.length);
      final value =
          (pos - neg).abs() * 50 + math.min(pos, 1 - pos) * 40 + _weight(key);
      if (value > score ||
          value == score && best != null && key.compareTo(best) < 0) {
        best = key;
        score = value;
      }
    }
    return best;
  }

  SelectionPattern _clause(
      Source page, List<Occurrence> positives, List<Occurrence> negatives,
      {required bool narrow}) {
    final common = _intersection(positives);
    final kind = positives.first.entry.kind;
    final always = common
        .where((k) => k.startsWith('area:') || k.startsWith('origin:'))
        .toSet();
    final require = {...always};
    final reject = <String>{};
    final paths = common
        .where(
            (k) => _structural(k) || _semantic(k) || k.startsWith('heading:'))
        .toList()
      ..sort(_rank);
    final present = {for (final hit in positives) ...hit.features};
    final bad = [
      for (final hit in negatives)
        if (hit.features.containsAll(require)) hit
    ];

    while (bad.isNotEmpty) {
      final penalties = <String, int>{};
      for (final hit in bad) {
        for (final key in common) {
          if (!hit.has(key)) penalties['+$key'] = (penalties['+$key'] ?? 0) + 1;
        }
        for (final key in hit.features) {
          if (!present.contains(key)) {
            penalties['-$key'] = (penalties['-$key'] ?? 0) + 1;
          }
        }
      }
      if (penalties.isEmpty || require.length >= 10 || reject.length >= 15) {
        throw const _RequiresSplit();
      }
      final keys = penalties.keys.toList();
      int rank(String v) =>
          penalties[v]! * 200 +
          _weight(v.substring(1)) +
          (v.startsWith('+') ? 8 : 0);
      keys.sort((a, b) {
        final order = rank(b).compareTo(rank(a));
        return order == 0 ? a.compareTo(b) : order;
      });
      final token = keys.first.substring(1);
      final include = keys.first.startsWith('+');
      (include ? require : reject).add(token);
      bad.removeWhere((item) => item.has(token) != include);
    }
    final primary = SelectionPattern(require, except: reject);
    final baseline = interpreter.select(page, kind, primary);
    // Prefer the broadest coherent group. Narrow mode adds a distinguishing
    // structural feature but retains every positive example.
    final variants = <({String key, int size})>[];
    final possible = paths.where((key) => !require.contains(key)).toSet();
    final counts = <String, int>{};
    for (final hit in baseline) {
      for (final key in hit.features) {
        if (possible.contains(key)) counts[key] = (counts[key] ?? 0) + 1;
      }
    }
    for (final key in possible) {
      final size = counts[key] ?? 0;
      if (key.startsWith('heading:') && size == baseline.length) continue;
      if (size == 1 &&
          baseline.length > 1 &&
          positives.length == 1 &&
          !narrow) {
        continue;
      }
      variants.add((key: key, size: size));
    }
    variants.sort((a, b) {
      final diff = narrow ? a.size.compareTo(b.size) : b.size.compareTo(a.size);
      return diff == 0 ? _rank(a.key, b.key) : diff;
    });
    if (variants.isNotEmpty) {
      final candidates = variants.where((v) => v.size < baseline.length);
      final cohesive = candidates.where((v) =>
          v.key.startsWith('heading:') ||
          v.key.startsWith('topic:') ||
          v.key.startsWith('region:') ||
          v.key.startsWith('row:') ||
          v.key.startsWith('group:') ||
          v.key == 'hint:chapter' ||
          v.key == 'hint:standalone');
      final choice = narrow
          ? variants.first
          : cohesive.firstOrNull ?? candidates.firstOrNull ?? variants.first;
      require.add(choice.key);
    }
    return SelectionPattern(require, except: reject);
  }
}
