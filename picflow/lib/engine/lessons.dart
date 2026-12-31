import 'examples.dart';
import 'plan.dart';
import 'study.dart';

/// An editor owns one entrance and a bounded set of explicitly accepted
/// examples. Retain only plans and feature sketches after leaving a sample.
/// The active preview stays editable until it is explicitly retained.
class Lessons {
  Uri? _root;
  Uri? get root => _root;
  List<RouteBranch> _paths = const [];
  List<RouteBranch> get paths => _paths;
  final _examples = <(Uri, Stage), ReadingExample>{};

  RouteBranch _branch(Journey example, Uri expected) {
    if (example.root != expected || _root != null && _root != expected) {
      throw const FormatException('入口已改变，请先清除之前保留的样例。');
    }
    return example.branch;
  }

  ReadPlan compile(Journey active) =>
      ReadPlan.combine([_branch(active, active.root), ..._paths]);

  ReadPlan? shared(Journey active, ReadPlan base) {
    if (_examples.isEmpty) return null;
    final current = ReadingExample(active);
    final pool = {..._examples, _key(current): current};
    return ExampleRange.generalize(base, pool.values.toList(growable: false));
  }

  static (Uri, Stage) _key(ReadingExample sample) =>
      (sample.location, sample.path.levels.last.stage);

  /// Prepare the entire change before mutating editor state. Reserve space
  /// for the active preview, even if it has not yet been added to the set.
  void retain(Journey active, Iterable<Journey> additions,
      {bool leaveRoom = false}) {
    final incoming = additions.toList(growable: false);
    if (incoming.isEmpty) return;
    final next = ReadPlan.combine([
      ..._paths,
      for (final path in incoming) _branch(path, active.root),
    ]);
    if (leaveRoom && next.paths.length >= ReadPlan.maxBranches) {
      throw const FormatException('读取方式已满，请先移除不需要的样例。');
    }
    if (active.finished) {
      ReadPlan.combine([_branch(active, active.root), ...next.paths]);
    }
    final sketches = incoming.map(ReadingExample.new).toList(growable: false);
    _paths = next.paths;
    _root = active.root;
    for (final sample in sketches) {
      final key = _key(sample);
      _examples.remove(key);
      _examples[key] = sample;
      if (_examples.length > ReadPlan.maxBranches) {
        _examples.remove(_examples.keys.first);
      }
    }
  }

  void forget(RouteBranch path) {
    _paths = List.unmodifiable(_paths.where((item) => item != path));
    _examples.removeWhere((_, e) => e.path.same(path));
    if (_paths.isEmpty) _root = null;
  }
}
