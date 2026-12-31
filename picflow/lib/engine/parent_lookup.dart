import 'execution.dart';
import 'addresses.dart';
import 'induction.dart';
import 'model.dart';
import 'plan.dart';
import 'scheduling.dart';
import 'study.dart';
import 'template.dart';
import 'transport.dart';
import 'workers.dart';

/// Work backwards only through a public link the reader chose. A reference
/// found on the work is a suggestion. The directory must also link back.
class ParentMatch {
  final Proposal group;
  final Entry example;
  const ParentMatch(this.group, this.example);

  Journey attach(StudyPage parent, Journey child) {
    if (example.identity != sequenceIdentity(child.root) ||
        child.prefix.length + 2 > ReadPlan.maxLevels ||
        !pageAllowed(child.root, from: parent.source.url) ||
        !group.stage.branches ||
        group.stage == Stage.panels) {
      throw const FormatException('无法连接这两个层级，请换一个栏目。');
    }
    return Journey(child.page,
        prefix: [Hop(parent, group, sample: example), ...child.prefix],
        choice: child.choice);
  }
}

class ParentResult {
  final StudyPage page;
  final List<ParentMatch> matches;
  final Uri? next;
  final int number;
  final List<(Proposal, Level)> _paths;
  const ParentResult(this.page, this.matches, this.next, this.number,
      [this._paths = const []]);

  ParentResult timed(Duration ttl) => ParentResult(
      page.withLifetime(page.source.withExpiry(ttl)),
      matches,
      next,
      number,
      _paths);
}

class _ParentTask implements PageTask<ParentResult> {
  final String child;
  final Source source;
  const _ParentTask(this.child, this.source);

  @override
  ParentResult execute() {
    final study = StudyPage.infer(source);
    final possible = <ParentMatch>[];
    final turns = <Uri>{};
    for (final group in study.groups) {
      if (!group.branches ||
          group.stage == Stage.panels ||
          study.facts(group).incidental) continue;
      final next = group.result.next;
      if (next != null && group.items.length > 1) turns.add(next);
      for (final entry in group.items) {
        if (entry.identity != child) continue;
        possible.add(ParentMatch(group, entry));
        break;
      }
    }
    final next = turns.singleOrNull;
    final paths = <(Proposal, Level)>[];
    if (next != null) {
      for (final group in study.groups) {
        if (!group.branches ||
            group.stage == Stage.panels ||
            group.result.next != next ||
            study.facts(group).incidental) continue;
        final stable = group.level.revise(
            template: Template.learn(group.result.hits, source: source));
        paths.add((group, stable));
      }
    }
    return ParentResult(study, List.unmodifiable(possible), next, 1, paths);
  }
}

ParentResult Function(Source) _findParent(String identity) =>
    (source) => _ParentTask(identity, source).execute();

/// The user can follow an unambiguous pager. A later page may supply an
/// example only when the selection and every preceding next link can be
/// reproduced from the original directory. No guessed path or page number.
class ParentLookup {
  final Journey child;
  final ReadSource? reader;
  final _seen = <String>{};
  final _possible = <(Proposal, Level)>[];
  StudyPage? _root;
  Uri? _next;
  int _number = 0;
  late final _blocked = {
    for (final step in child.prefix) sequenceIdentity(step.url),
    sequenceIdentity(child.page.source.url),
  };
  ParentLookup(this.child, {this.reader});

  bool eligible(Uri url) =>
      pageAllowed(url, from: child.root) &&
      documentLink(url) &&
      !clientRoute(url) &&
      !_blocked.contains(sequenceIdentity(url));

  Future<ParentResult> _open(Uri request, Cancellation cancel) async {
    final target = sequenceIdentity(child.root);
    if (reader != null) {
      final source = await reader!(request);
      cancel.check();
      return runPageTask(request, Priority.opened, _ParentTask(target, source),
          label: '栏目中的样例', cancel: cancel);
    }
    final result = await documents.transform(request, _findParent(target),
        cancel: cancel, priority: Priority.opened);
    final ttl = result.cache.noStore ? Duration.zero : result.cache.freshness;
    return ttl == null ? result.value : result.value.timed(ttl);
  }

  Future<ParentResult> start(Uri url, Cancellation cancel) async {
    if (!eligible(url)) throw const FormatException('请使用同站的上级栏目网址。');
    final result = await _open(url, cancel);
    cancel.check();
    final page = result.page;
    if (!eligible(page.source.url)) {
      throw const FormatException('栏目跳回了当前路径，或已离开本站。');
    }
    _root = page;
    _seen
      ..clear()
      ..add(sequenceIdentity(url))
      ..add(sequenceIdentity(page.source.url));
    _number = 1;
    _possible.clear();
    final next = result.next;
    if (next != null &&
        eligible(next) &&
        !_seen.contains(sequenceIdentity(next))) {
      _possible.addAll(result._paths);
    }
    _next = _possible.isEmpty ? null : next;
    return ParentResult(page, result.matches, _next, _number);
  }

  Future<ParentResult> more(Cancellation cancel) async {
    final url = _next;
    final initial = _root;
    if (url == null || initial == null) throw const FormatException('没有明确下一页');
    final levels = [for (final item in _possible) item.$2];
    final target = sequenceIdentity(child.root);
    final _Trace result;
    if (reader == null) {
      final response = await documents.transform(
          url, _traceParent(target, levels),
          cancel: cancel, priority: Priority.opened);
      result = response.value;
    } else {
      final source = await reader!(url);
      cancel.check();
      result = await runPageTask(
          url, Priority.opened, _TracePage(source, target, levels),
          label: '沿栏目分页查找', cancel: cancel);
    }
    cancel.check();
    if (!eligible(result.url) || _seen.contains(sequenceIdentity(result.url))) {
      throw const FormatException('栏目分页回到了已经看过的页面。');
    }
    _seen.addAll([sequenceIdentity(url), sequenceIdentity(result.url)]);
    final matches = <ParentMatch>[
      for (final pair in result.matches)
        ParentMatch(_possible[pair.$1].$1, pair.$2)
    ];
    final next = result.next;
    final keep = [for (final index in result.kept) _possible[index]];
    _possible
      ..clear()
      ..addAll(keep);
    _next = next != null &&
            eligible(next) &&
            !_seen.contains(sequenceIdentity(next))
        ? next
        : null;
    return ParentResult(initial, List.unmodifiable(matches), _next, ++_number);
  }
}

_Trace Function(Source) _traceParent(String identity, List<Level> levels) =>
    (source) => _TracePage(source, identity, levels).execute();

typedef _Trace = ({
  Uri url,
  List<(int, Entry)> matches,
  List<int> kept,
  Uri? next
});

class _TracePage implements PageTask<_Trace> {
  final Source page;
  final String wanted;
  final List<Level> levels;
  const _TracePage(this.page, this.wanted, this.levels);

  @override
  _Trace execute() {
    final matches = <(int, Entry)>[];
    final candidates = <Uri, List<int>>{};
    for (final (index, level) in levels.indexed) {
      final part = const Interpreter().follow(page, level);
      if (part.entries.isEmpty ||
          part.notes.contains(Advisory.uncertain) ||
          part.notes.contains(Advisory.unrecognized)) continue;
      final match = part.entries.where((e) => e.identity == wanted).firstOrNull;
      if (match != null) matches.add((index, match));
      final next = part.next;
      if (next != null) (candidates[next] ??= []).add(index);
    }
    final link = candidates.keys.singleOrNull;
    return (
      url: page.url,
      matches: matches,
      kept: candidates[link] ?? <int>[],
      next: link
    );
  }
}
