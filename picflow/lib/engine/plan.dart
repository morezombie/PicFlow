import 'dart:convert';

import 'model.dart';
import 'template.dart';
import 'title_rule.dart';
import 'addresses.dart';

part 'plan_changes.dart';

enum Stage {
  works(Kind.album, '作品'),
  chapters(Kind.album, '章节'),
  panels(Kind.album, '逐页图片'),
  pictures(Kind.image, '图片'),
  films(Kind.video, '视频');

  final Kind kind;
  final String label;
  const Stage(this.kind, this.label);
  bool get branches => kind == Kind.album;
}

enum TurnMode { infer, stop, chosen }

/// Only data, no CSS, JavaScript, executable regular expressions or target URLs.
class SelectionPattern {
  final Set<String> require, reject;
  SelectionPattern(Iterable<String> required,
      {Iterable<String> except = const []})
      : require = Set.unmodifiable(required.toList()..sort()),
        reject = Set.unmodifiable(except.toList()..sort()) {
    if (require.isEmpty ||
        require.length > 12 ||
        reject.length > 16 ||
        require.any(reject.contains) ||
        [...require, ...reject].any((s) => s.isEmpty || s.length > 192)) {
      throw const FormatException('无法使用这个选取范围');
    }
  }
  bool accepts(Set<String> terms) =>
      terms.containsAll(require) && !reject.any(terms.contains);
  Map<String, Object> toJson() =>
      {'all': require.toList(), if (reject.isNotEmpty) 'not': reject.toList()};
  factory SelectionPattern.decode(Map data) =>
      SelectionPattern(List<String>.from(data['all'] as List),
          except: List<String>.from(data['not'] as List? ?? const []));
}

class Turn {
  final TurnMode mode;
  final SelectionPattern? match;
  const Turn.auto()
      : mode = TurnMode.infer,
        match = null;
  const Turn.off()
      : mode = TurnMode.stop,
        match = null;
  const Turn.chosen(SelectionPattern pattern)
      : mode = TurnMode.chosen,
        match = pattern;
  Map<String, Object> toJson() =>
      {'mode': mode.name, if (match != null) 'match': match!.toJson()};
  factory Turn.decode(Map data) =>
      switch (TurnMode.values.byName(data['mode'] as String)) {
        TurnMode.infer => const Turn.auto(),
        TurnMode.stop => const Turn.off(),
        TurnMode.chosen =>
          Turn.chosen(SelectionPattern.decode(data['match'] as Map))
      };
}

class Level {
  final Stage stage;
  final TitleRule titles;
  final SelectionPattern match;
  final Template template;
  final SelectionPattern? backup;
  final List<SelectionPattern> also;
  final Turn turn;
  final bool repeated;
  final bool taught;
  final bool rendered;
  final bool autoEnter;

  /// One decision per observed payload form, always at the same depth.
  /// Select only after the transport has identified the real document.
  final Map<PageForm, Level> later;
  Level onPage(PageForm form) => later[form] ?? this;
  bool get visibleLater => later.containsKey(PageForm.visible) || rendered;
  bool get entrance =>
      stage == Stage.works &&
      titles.empty &&
      !repeated &&
      !rendered &&
      template.cues.contains('hint:reader');
  const Level(this.stage, this.match,
      {this.turn = const Turn.auto(),
      this.titles = const TitleRule.none(),
      this.template = const Template.empty(),
      this.backup,
      this.also = const [],
      this.repeated = false,
      this.taught = false,
      this.autoEnter = false,
      this.later = const {},
      this.rendered = false});

  /// All three directory roles have the same document selection contract.
  /// A change of reading order also applies to already learned continuations.
  Level asDirectory(Stage role) {
    if (!stage.branches || !role.branches || !titles.empty && role != stage) {
      throw const FormatException('请先清除本层的标题筛选，再改目录用途。');
    }
    if (role == stage) return this;
    return revise(stage: role, autoEnter: false).withLater({
      for (final leaf in later.entries) leaf.key: leaf.value.asDirectory(role)
    });
  }

  Level revise(
          {Stage? stage,
          TitleRule? titles,
          Turn? turn,
          bool? rendered,
          bool? autoEnter,
          Template? template}) =>
      Level(stage ?? this.stage, match,
          titles: (stage ?? this.stage) == Stage.works
              ? titles ?? this.titles
              : const TitleRule.none(),
          backup: backup,
          template: template ?? this.template,
          also: also,
          turn: turn ?? this.turn,
          repeated: repeated,
          taught: taught,
          autoEnter: autoEnter ?? this.autoEnter,
          later: stage == null || stage == this.stage ? later : const {},
          rendered: rendered ?? this.rendered);
  Map<String, Object> toJson() => {
        'stage': stage.name,
        if (!titles.empty) 'titles': titles.toJson(),
        if (later.isNotEmpty)
          'later': {
            for (final form in PageForm.values)
              if (later[form] case final leaf?) form.name: leaf.toJson(),
          },
        'match': match.toJson(),
        if (!template.empty) 'template': template.toJson(),
        'turn': turn.toJson(),
        if (also.isNotEmpty) 'also': also.map((p) => p.toJson()).toList(),
        if (backup != null) 'backup': backup!.toJson(),
        if (repeated) 'repeated': true,
        if (taught) 'taught': true,
        if (autoEnter) 'autoEnter': true,
        if (rendered) 'rendered': true
      };
  Level forForm(PageForm form, Level? selection) {
    final next = Map<PageForm, Level>.of(later);
    if (selection == null) {
      next.remove(form);
    } else {
      next[form] = selection;
    }
    return withLater(next);
  }

  Level withLater(Map<PageForm, Level> formats) {
    for (final item in formats.entries) {
      final leaf = item.value;
      if (leaf.stage != stage ||
          leaf.later.isNotEmpty ||
          leaf.rendered != (item.key == PageForm.visible)) {
        throw const FormatException('后续页必须延续当前层的内容类型。');
      }
    }
    return Level(stage, match,
        titles: titles,
        template: template,
        backup: backup,
        also: also,
        turn: turn,
        repeated: repeated,
        taught: taught,
        autoEnter: autoEnter,
        rendered: rendered,
        later: Map.unmodifiable(formats));
  }

  factory Level.decode(Map data) {
    final next = data['later'] ?? const {};
    if (next is! Map ||
        next.length > PageForm.values.length ||
        next.values.any((leaf) => leaf is! Map || leaf.containsKey('later'))) {
      throw const FormatException('后续页规则格式不正确。');
    }
    final level = Level(Stage.values.byName(data['stage'] as String),
        SelectionPattern.decode(data['match'] as Map),
        turn: Turn.decode(data['turn'] as Map),
        titles: TitleRule.decode(data['titles']),
        template: Template.decode(data['template']),
        also: List.unmodifiable((data['also'] as List? ?? const [])
            .map((p) => SelectionPattern.decode(p as Map))),
        backup: data['backup'] == null
            ? null
            : SelectionPattern.decode(data['backup'] as Map),
        repeated: data['repeated'] == true,
        taught: data['taught'] == true,
        autoEnter: data['autoEnter'] == true,
        rendered: data['rendered'] == true);
    if (!level.titles.empty && level.stage != Stage.works) {
      throw const FormatException('只有作品列表支持标题筛选。');
    }
    if (next.isEmpty) return level;
    return level.withLater({
      for (final entry in next.entries)
        PageForm.values.byName(entry.key as String):
            Level.decode(entry.value as Map)
    });
  }
}

/// The optional guard describes a destination's URL structure. An opaque URL
/// or a path redesign can never create a match without a successful projection.
class RouteGuard {
  final String family, shape;
  const RouteGuard(this.family, this.shape);
  factory RouteGuard.observe(Uri page) {
    final shape = RouteShape(page);
    return RouteGuard(shape.family, shape.pattern);
  }
  int affinity(Uri url) {
    final current = RouteShape(url);
    return (family.isEmpty
            ? 0
            : family == current.family
                ? 20
                : -12) +
        (shape == current.pattern ? 7 : 0);
  }

  Map<String, String> toJson() => {'family': family, 'shape': shape};
  factory RouteGuard.decode(Map data) =>
      RouteGuard(data['family'] as String, data['shape'] as String);
}

class RouteBranch {
  // User-defined display metadata. Classifier equality below deliberately
  // excludes it, so naming a reading never creates an extra path.
  final String label;
  String get summary => levels.map((step) => step.stage.label).join(' → ');
  String display(int index) => label.isEmpty ? '读法 ${index + 1}' : label;
  RouteBranch named(String value) =>
      RouteBranch(levels, guards: guards, label: value);
  final List<Level> levels;
  final Map<int, RouteGuard> guards;
  RouteBranch(Iterable<Level> levels,
      {Map<int, RouteGuard> guards = const {}, String label = ''})
      : label = label.trim(),
        levels = List.unmodifiable(levels),
        guards = Map.unmodifiable(guards) {
    if (this.label.runes.length > 40 ||
        this.label.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw const FormatException('读法名称请用 40 个字以内的单行文本。');
    }
    if (this.levels.isEmpty ||
        this.levels.length > ReadPlan.maxLevels ||
        this.levels.last.stage.branches ||
        this
            .levels
            .take(this.levels.length - 1)
            .any((l) => !l.stage.branches)) {
      throw const FormatException('请继续选择，直到看到要订阅的图片或视频。');
    }
    for (var i = 0; i < this.levels.length - 1; i++) {
      if (this.levels[i].stage == Stage.panels &&
          this.levels[i + 1].stage != Stage.pictures) {
        throw const FormatException('逐页模式需要每页都有正文图片');
      }
    }
  }
  late final _keys =
      levels.map((l) => jsonEncode(l.toJson())).toList(growable: false);
  bool agrees(RouteBranch other, int before) {
    if (levels.length < before || other.levels.length < before) return false;
    for (var i = 0; i < before; i++) {
      if (_keys[i] != other._keys[i]) return false;
    }
    return true;
  }

  bool same(RouteBranch other) =>
      levels.length == other.levels.length && agrees(other, levels.length);
  Map<String, Object> toJson() => {
        if (label.isNotEmpty) 'label': label,
        'levels': levels.map((l) => l.toJson()).toList(),
        if (guards.isNotEmpty)
          'guards': {
            for (final g in guards.entries) '${g.key}': g.value.toJson()
          }
      };
  factory RouteBranch.decode(Map data) {
    final levels = data['levels'] as List;
    if (levels.length > ReadPlan.maxLevels) {
      throw const FormatException('订阅路径太长');
    }
    final guards = data['guards'] as Map? ?? const {};
    return RouteBranch(levels.map((v) => Level.decode(v as Map)),
        label: data["label"] as String? ?? "",
        guards: {
          for (final g in guards.entries)
            int.parse(g.key as String): RouteGuard.decode(g.value as Map)
        });
  }
}

/// Branches sharing the same prefix can use the same decision point.
/// A cursor is a small value over this immutable table. Paging does not
/// serialize or rebuild the program for each new URL.
class _Program {
  final List<RouteBranch> paths;
  _Program(Iterable<RouteBranch> branches)
      : paths = List.unmodifiable(branches) {
    if (paths.isEmpty || paths.length > ReadPlan.maxBranches) {
      throw const FormatException('订阅路径数量不正确');
    }
  }
  late final bool browser =
      paths.any((p) => p.levels.any((l) => l.visibleLater));
  late final String signature =
      jsonEncode(paths.map((p) => p.toJson()).toList());

  /// For each prefix group, factor out identical classifiers so that a page
  /// is projected once for each distinct way of interpreting this level.
  late final _table = _compile();
  List<List<Map<String, List<int>>>> _compile() {
    final result = [
      for (final path in paths)
        List<Map<String, List<int>>>.generate(path.levels.length, (_) => {})
    ];
    var open = <List<int>>[List.generate(paths.length, (i) => i)];
    for (var depth = 0; open.isNotEmpty; depth++) {
      final pending = <List<int>>[];
      for (final indices in open) {
        final groups = <String, List<int>>{};
        for (final id in indices) {
          final path = paths[id];
          if (depth >= path.levels.length) continue;
          (groups[path._keys[depth]] ??= []).add(id);
          result[id][depth] = groups;
        }
        pending.addAll(groups.values.where((group) => group.length > 1));
      }
      open = pending;
    }
    return result;
  }

  Iterable<int> candidates(int branch, int depth, Uri address) sync* {
    final choices = _table[branch][depth];
    for (final group in choices.values) {
      int? pick, rating;
      for (final index in group) {
        final affinity = (paths[index].guards[depth]?.affinity(address) ?? 0) +
            (index == branch ? 3 : 0);
        if (rating == null || affinity > rating) {
          pick = index;
          rating = affinity;
        }
      }
      if (pick != null) yield pick;
    }
  }
}

/// One subscription can contain independent reading paths for photos, videos
/// or chapters that share a list. At a fork, only paths sharing every parent
/// rule remain eligible. Paging stays on the same path and cursor.
class ReadPlan {
  static const version = 5;
  static const maxLevels = 14;
  static const maxBranches = 8;
  final _Program _program;
  List<RouteBranch> get paths => _program.paths;
  final int cursor, branch;
  final bool pinned;
  List<Level> get levels => paths[branch].levels;
  Level get current => levels[cursor];
  Level layoutFor(Source source) =>
      pinned ? current.onPage(source.form) : current;
  bool get needsVisiblePage => pinned ? current.visibleLater : current.rendered;
  bool get terminal => !current.stage.branches;
  bool get root => cursor == 0;
  bool get needsBrowser => _program.browser;

  ReadPlan(Iterable<Level> route, {int cursor = 0})
      : this._([RouteBranch(route)], cursor, 0);
  ReadPlan._(Iterable<RouteBranch> paths, int cursor, int branch,
      {bool pinned = false})
      : this._view(_Program(paths), cursor, branch, pinned: pinned);
  ReadPlan._view(this._program, this.cursor, this.branch,
      {this.pinned = false}) {
    if (branch < 0 ||
        branch >= paths.length ||
        cursor < 0 ||
        cursor >= levels.length) {
      throw const FormatException('读取位置无效');
    }
  }

  factory ReadPlan.combine(Iterable<RouteBranch> options) {
    final paths = <RouteBranch>[];
    for (final path in options) {
      if (!paths.any((p) => p.same(path))) paths.add(path);
    }
    if (paths.length > maxBranches) {
      throw const FormatException('同一个入口最多保存 8 种读取方式。');
    }
    return ReadPlan._(paths, 0, 0);
  }

  Iterable<ReadPlan> alternatives(Uri url) sync* {
    if (pinned || paths.length == 1) {
      yield this;
      return;
    }
    final candidates = _program.candidates(branch, cursor, url);
    var any = false;
    for (final id in candidates) {
      any = true;
      yield id == branch ? this : ReadPlan._view(_program, cursor, id);
    }
    if (!any) yield this;
  }

  int affinity(Uri url) => paths[branch].guards[cursor]?.affinity(url) ?? 0;
  ReadPlan at(int depth) =>
      depth == cursor ? this : ReadPlan._view(_program, depth, branch);
  ReadPlan get turnPage =>
      pinned ? this : ReadPlan._view(_program, cursor, branch, pinned: true);

  /// Rewrite one shared decision point. Sibling branches that enter the
  /// same list must still be eligible at the next child, regardless of the
  /// page on which the child was found.
  ReadPlan following(PageForm form, Level? layout) =>
      _rewrite(current.forForm(form, layout));

  /// Repair one shared selection without replacing its descendants or
  /// changing the page-turn policy the reader chose for later pages.
  ReadPlan reselect(Level replacement) {
    if (pinned ||
        replacement.stage != current.stage ||
        replacement.later.isNotEmpty) {
      throw const FormatException('这个选取范围不能替换当前层。');
    }
    final edited = replacement.revise(
        titles: current.titles,
        turn: current.turn,
        autoEnter: current.autoEnter && replacement.entrance);
    return _rewrite(edited.withLater(current.later));
  }

  /// A turn chosen from a later page is local to its known payload form.
  /// Never let a fragment's controls replace the landing page's pager.
  ReadPlan? rememberTurn(Turn turn, {PageForm? after}) {
    if (pinned || turn.mode != TurnMode.chosen) return null;
    final level = after == null ? current : current.later[after];
    if (level == null) return null;
    final changed = level.revise(turn: turn);
    final next =
        _rewrite(after == null ? changed : current.forForm(after, changed));
    final path = next.paths[branch];
    if (paths[branch].same(path) ||
        next.paths.indexed
            .any((item) => item.$1 != branch && item.$2.same(path))) {
      return null;
    }
    return next;
  }

  ReadPlan filterTitles(TitleRule rule) {
    if (pinned || current.stage != Stage.works) {
      throw const FormatException('只支持在作品列表筛选。');
    }
    final updated = _rewrite(current.revise(titles: rule));
    if (updated.paths.indexed.any(
        (pair) => pair.$1 != branch && pair.$2.same(updated.paths[branch]))) {
      throw const FormatException('已有相同条件的读法，请切换到已保存的列表。');
    }
    return updated;
  }

  int get sharedHere =>
      paths.where((path) => path.agrees(paths[branch], cursor + 1)).length;

  ReadPlan panelBody(Level layout) {
    if (levels[cursor].stage != Stage.pictures ||
        cursor == 0 ||
        levels[cursor - 1].stage != Stage.panels ||
        layout.stage != Stage.pictures) {
      throw const FormatException('只能重选逐页模式的正文图片。');
    }
    return _rewrite(layout.withLater(current.later));
  }

  ReadPlan _rewrite(Level changed) {
    final prefix = paths[branch];
    final revised = [
      for (final path in paths)
        if (path.agrees(prefix, cursor + 1))
          RouteBranch([...path.levels]..[cursor] = changed,
              guards: path.guards, label: path.label)
        else
          path
    ];
    return ReadPlan._(revised, cursor, branch);
  }

  ReadPlan get child => terminal ? this : at(cursor + 1);

  bool get hasEntrances => paths.any((p) => p.levels.any((l) => l.entrance));
  ReadPlan enterDirectly(bool enabled) {
    final adjusted = [
      for (final path in paths)
        RouteBranch(
            path.levels.map((level) =>
                level.entrance ? level.revise(autoEnter: enabled) : level),
            guards: path.guards,
            label: path.label)
    ];
    return ReadPlan._(adjusted, cursor, branch, pinned: pinned);
  }

  ReadPlan prefer(int index) => ReadPlan._view(_program, cursor, index);

  String get label => paths[branch].label;

  ReadPlan rename(int index, String value) {
    if (!root || index < 0 || index >= paths.length) {
      throw const FormatException('读取位置无效。');
    }
    final label = value.trim();
    if (label.isNotEmpty &&
        paths.indexed.any((e) =>
            e.$1 != index && e.$2.label.toLowerCase() == label.toLowerCase())) {
      throw const FormatException('已有同名读法，请换一个名称。');
    }
    final updated = paths.toList()..[index] = paths[index].named(label);
    return ReadPlan._(updated, cursor, branch);
  }

  ReadPlan additional(ReadPlan extra) {
    if (!root || !extra.root || pinned || extra.pinned) {
      throw const FormatException('只能在订阅入口追加读法。');
    }
    final joined = ReadPlan.combine([...paths, ...extra.paths]);
    if (joined.paths.length == paths.length) {
      throw const FormatException('已保存相同的读取范围，请选择其他内容。');
    }
    return joined.prefer(branch);
  }

  ReadPlan remove(int index) {
    if (!root || paths.length < 2 || index < 0 || index >= paths.length) {
      throw const FormatException('至少保留一种读取方式。');
    }
    final next = paths.toList()..removeAt(index);
    final selected = index == branch
        ? 0
        : index < branch
            ? branch - 1
            : branch;
    return ReadPlan._(next, 0, selected);
  }

  /// Apply a new suffix while keeping unrelated branches intact. A new
  /// example should describe the page being edited, not the old sample.
  ReadPlan splice(ReadPlan replacement, {Uri? sample, bool preserve = false}) {
    if (root) {
      final candidates = paths.toList();
      final incoming = replacement.paths.toList();
      if (!preserve) {
        candidates.removeAt(branch);
        if (label.isNotEmpty && incoming.first.label.isEmpty) {
          incoming[0] = incoming.first.named(label);
        }
      } else {
        for (var i = 0; i < incoming.length; i++) {
          final match =
              paths.where((path) => path.same(incoming[i])).firstOrNull;
          if (match != null) incoming[i] = match;
        }
      }
      return ReadPlan.combine([...incoming, ...candidates]);
    }
    final before = paths[branch];
    final revised = <RouteBranch>[];
    for (final suffix in replacement.paths) {
      revised.add(RouteBranch([...before.levels.take(cursor), ...suffix.levels],
          label: !preserve && revised.isEmpty && suffix.label.isEmpty
              ? label
              : suffix.label,
          guards: {
            for (final g in before.guards.entries)
              if (g.key < cursor || g.key == cursor && sample == null)
                g.key: g.value,
            if (sample != null) cursor: RouteGuard.observe(sample),
            for (final g in suffix.guards.entries) g.key + cursor: g.value
          }));
    }
    final merged = paths.toList();
    if (!preserve) merged.removeAt(branch);
    var insert = preserve ? merged.length : branch;
    for (final candidate in revised) {
      if (merged.any((other) => other.same(candidate))) continue;
      merged.insert(insert++, candidate);
    }
    if (merged.length > maxBranches) {
      throw const FormatException('当前入口已有多种读取方式。请替换失效的路径，或单独订阅当前作品。');
    }
    final selected = merged.indexWhere((path) => path.same(revised.first));
    return ReadPlan._(merged, cursor, selected);
  }

  Map<String, Object> toJson() => {
        'v': version,
        'cursor': cursor,
        'branch': branch,
        if (pinned) 'pinned': true,
        'paths': paths.map((p) => p.toJson()).toList()
      };

  factory ReadPlan.decode(Map data) {
    if (data['v'] != version) throw const FormatException('请重新选择此订阅的内容');
    final paths = data['paths'] as List;
    if (paths.length > maxBranches) throw const FormatException('订阅包含过多分支');
    return ReadPlan._(paths.map((v) => RouteBranch.decode(v as Map)),
        data['cursor'] as int, data['branch'] as int,
        pinned: data['pinned'] == true);
  }
  static ReadPlan? tryDecode(Object? data) {
    if (data is! Map) return null;
    try {
      return ReadPlan.decode(data);
    } on Object {
      return null;
    }
  }

  @override
  int get hashCode => Object.hash(_program.signature, cursor, branch, pinned);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReadPlan &&
          branch == other.branch &&
          cursor == other.cursor &&
          pinned == other.pinned &&
          (identical(_program, other._program) ||
              _program.signature == other._program.signature);
}
