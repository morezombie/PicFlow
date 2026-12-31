import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'execution.dart';
import 'induction.dart';
import 'model.dart';
import 'plan.dart';
import 'scheduling.dart';

typedef Clarification = ({int id, bool included, int similar});
typedef Guidance = ({Proposal proposal, List<Clarification> questions});

/// Pick one still-undecided example from the difference between plausible
/// ranges. Prefer a split close to half and a visible thumbnail. All sizes
/// are counts on the current page, never a quota in the resulting plan.
class _Disagreement {
  final Source page;
  final Lesson lesson;
  final _masks = <Uri, int>{};
  final _questions = <Uri, Occurrence>{};
  final _sets = <Set<Uri>>[];
  late final _forbidden = {
    for (final id in lesson.excluded) page.targets.target(page.nodes[id])
  };
  late final _known = {
    for (final id in {...lesson.wanted, ...lesson.excluded})
      page.targets.target(page.nodes[id])
  };
  _Disagreement(this.page, this.lesson);

  void add(Iterable<Occurrence> hits) {
    final set = <Uri>{};
    for (final hit in hits) {
      final target = page.targets.target(hit);
      if (_known.contains(target)) continue;
      set.add(target);
      _questions.putIfAbsent(target, () => hit);
    }
    if (_sets
        .any((other) => other.length == set.length && other.containsAll(set))) {
      return;
    }
    final bit = 1 << _sets.length;
    _sets.add(set);
    for (final url in set) {
      _masks[url] = (_masks[url] ?? 0) | bit;
    }
  }

  List<Clarification> choose(Proposal proposal) {
    final clauses = [proposal.level.match, ...proposal.level.also];
    for (final pattern in clauses) {
      final removable = pattern.require.where((token) =>
          !token.startsWith('origin:') && !token.startsWith('area:'));
      for (final key in removable) {
        final shorter = pattern.require.where((s) => s != key).toSet();
        if (shorter.isEmpty) continue;
        final others = const Interpreter().select(page, proposal.stage.kind,
            SelectionPattern(shorter, except: pattern.reject));
        // Consider only distinctions that could actually separate two
        // examples, without widening a user's explicit exclusions.
        if (others.any((e) => _forbidden.contains(page.targets.target(e)))) {
          continue;
        }
        add(proposal.result.hits.followedBy(others));
        if (_sets.length >= 6) break;
      }
      if (_sets.length >= 6) break;
    }
    // Group by the exact set of plausible readings which include this
    // destination. Skipping one question moves to another distinction.
    if (_sets.length < 2) return const [];
    final all = (1 << _sets.length) - 1;
    final groups = <int, ({int id, int quality, int count})>{};
    for (final entry in _masks.entries) {
      if (entry.value == all) continue;
      final node = _questions[entry.key]!;
      final quality = (node.entry.needsCover ? 0 : 16) +
          node.quality.clamp(-12, 12).toInt();
      final other = groups[entry.value];
      final better = other == null || quality > other.quality;
      groups[entry.value] = (
        id: better ? node.id : other.id,
        quality: better ? quality : other.quality,
        count: (other?.count ?? 0) + 1,
      );
    }
    int balance(int mask) {
      var votes = 0;
      for (var bits = mask; bits != 0; bits &= bits - 1) {
        votes++;
      }
      return (_sets.length - (2 * votes - _sets.length).abs()) * 100 +
          groups[mask]!.quality;
    }

    final ranked = groups.keys.toList()
      ..sort((a, b) {
        final order = balance(b).compareTo(balance(a));
        return order != 0 ? order : groups[a]!.id.compareTo(groups[b]!.id);
      });
    return [
      for (final mask in ranked.take(4))
        (
          id: groups[mask]!.id,
          included: mask.isOdd,
          similar: groups[mask]!.count
        )
    ];
  }
}

Guidance _guide(Lesson lesson, bool narrow) {
  final proposed = const Teaching().learn(lesson, narrow: narrow);
  // Bit zero always describes the actual preview.
  final alternatives = _Disagreement(lesson.page, lesson)
    ..add(proposed.result.hits);
  if (!narrow) {
    try {
      final tighter = const Teaching().learn(lesson, narrow: true);
      alternatives.add(tighter.result.hits);
    } on FormatException {
      // A stricter rule is optional. Keep the valid primary selection.
    }
  }
  return (proposal: proposed, questions: alternatives.choose(proposed));
}

typedef _Command = ({int id, Set<int> wanted, Set<int> excluded, bool narrow});

/// No DOM, media bytes, controllers or plugin handles cross the worker
/// boundary. Reuse the source in the worker and send only IDs on each tap.
class _Answer {
  final int id;
  final Level level;
  final Uint32List hits;
  final Set<Advisory> notes;
  final Uri? next;
  final double score;
  final String reason;
  final List<Clarification> questions;

  _Answer(this.id, Guidance result)
      : level = result.proposal.level,
        hits = Uint32List.fromList(
            result.proposal.result.hits.map((e) => e.id).toList()),
        notes = result.proposal.result.notes,
        next = result.proposal.result.next,
        score = result.proposal.score,
        reason = result.proposal.reason,
        questions = result.questions;

  Guidance apply(Source page) {
    final nodes = [for (final id in hits) page.nodes[id]];
    final values = const Interpreter().entries(page, level.stage, nodes);
    return (
      proposal: Proposal(
          level, Projection(nodes, values, next, notes), score, reason),
      questions: questions
    );
  }
}

void _loop((Source, SendPort) request) {
  final (page, out) = request;
  final input = ReceivePort();
  out.send(input.sendPort);
  input.listen((value) {
    if (value is! _Command) return;
    try {
      final lesson =
          Lesson(page, wanted: value.wanted, excluded: value.excluded);
      out.send(_Answer(value.id, _guide(lesson, value.narrow)));
    } on FormatException catch (e) {
      out.send((value.id, e.message));
    } catch (_) {
      out.send((value.id, '暂时无法合并这些标记，请减少选取范围。'));
    }
  });
}

class Coach {
  final Source page;
  Coach(this.page);
  Isolate? _worker;
  ReceivePort? _output;
  SendPort? _input;
  bool _ended = false;
  int _serial = 0;
  int? _working;
  Timer? _deadline;
  _Command? _pending;
  Completer<Guidance>? _result;

  Future<Guidance> ask(Lesson lesson, {required bool narrow}) {
    if (_ended) return Future.error(const Abandoned());
    if (!identical(page, lesson.page)) {
      return Future.error(const FormatException('页面已改变，请重选'));
    }
    if (page.nodes.length < 160) {
      return Future.sync(() => _guide(lesson, narrow));
    }
    cancel();
    final reply = Completer<Guidance>();
    _result = reply;
    _pending = (
      id: ++_serial,
      wanted: lesson.wanted,
      excluded: lesson.excluded,
      narrow: narrow
    );
    if (_output == null) unawaited(_spawn());
    _dispatch();
    return reply.future;
  }

  Future<void> _spawn() async {
    final output = ReceivePort();
    _output = output;
    output.listen((item) {
      if (_output == output) _receive(item);
    });
    try {
      final worker = await Isolate.spawn(_loop, (page, output.sendPort),
          onExit: output.sendPort, onError: output.sendPort, debugName: '标记选取');
      if (_ended || _output != output) {
        worker.kill(priority: Isolate.immediate);
      } else {
        _worker = worker;
      }
    } catch (_) {
      if (output == _output) _lost();
    }
  }

  void _receive(dynamic value) {
    if (_ended) return;
    _deadline?.cancel();
    if (value is SendPort) {
      _input = value;
    } else if (value is _Answer) {
      _working = null;
      if (value.id == _serial) {
        final result = _result;
        _result = null;
        if (result != null) {
          try {
            result.complete(value.apply(page));
          } catch (e, s) {
            result.completeError(e, s);
          }
        }
      }
    } else if (value is (int, String)) {
      _working = null;
      if (value.$1 == _serial) {
        _result?.completeError(FormatException(value.$2));
        _result = null;
      }
    } else {
      _lost();
      return;
    }
    _dispatch();
  }

  void _dispatch() {
    final latest = _pending;
    if (_working != null || latest == null || _input == null) return;
    _pending = null;
    _working = latest.id;
    _deadline = Timer(const Duration(seconds: 8), () {
      if (_ended || _working != latest.id) return;
      final pending = _pending;
      if (pending == null) {
        _lost();
        return;
      }
      // The active lesson was superseded while computing. Rebuild only
      // for the latest marks, keeping the user's awaiting future intact.
      _resetWorker();
      unawaited(_spawn());
    });
    _input!.send(latest);
  }

  void _resetWorker() {
    _deadline?.cancel();
    _output?.close();
    _output = null;
    _input = null;
    _worker?.kill(priority: Isolate.immediate);
    _worker = null;
    _working = null;
  }

  void _lost() {
    _resetWorker();
    _pending = null;
    _result?.completeError(const FormatException('页面较复杂，可以返回重新选取。'));
    _result = null;
  }

  void cancel() {
    _pending = null;
    _serial++;
    _result?.completeError(const Abandoned());
    _result = null;
  }

  void releaseIdle() {
    if (!_ended && _pending == null && _working == null && _result == null) {
      _resetWorker();
    }
  }

  void close() {
    _ended = true;
    cancel();
    _lost();
  }
}
