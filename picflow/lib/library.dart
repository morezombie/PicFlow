import 'dart:async';
import 'dart:convert';
import 'dart:collection';
import 'dart:isolate';
import 'storage/domain_vault.dart';
import 'storage/reading_journal.dart';
export 'storage/reading_journal.dart' show ReadingPlace;
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'parser.dart';

enum Mark { saved, liked }

class Saved {
  final Entry item;
  final Uri page;
  final ReadPlan? plan;
  final bool original;
  const Saved(this.item, this.page, this.plan, {this.original = false});
  Saved withPlan(ReadPlan next) =>
      plan == next ? this : Saved(item, page, next, original: original);
  Map<String, Object> _encode(int? planId) => {
        'url': '${item.url}',
        'cover': '${item.cover}',
        'label': item.label,
        'type': item.kind.name,
        if (item.renditions.choices.isNotEmpty) 'art': item.renditions.toJson(),
        'page': '$page',
        if (planId != null) 'rule': planId,
        if (item.chapter) 'chapter': true,
        if (item.kind == Kind.video && item.streams.isNotEmpty)
          'streams': MovieSource.remember(item.url, item.streams),
        if (original) 'originalPage': true,
        if (item.original != null) 'original': '${item.original}'
      };
  static Saved decode(Map m, List<ReadPlan?> table) {
    final url = Uri.parse(m['url']);
    final type = Kind.values.byName(m['type']);
    final index = m['rule'];
    final plan = index is int && index >= 0 && index < table.length
        ? table[index]
        : ReadPlan.tryDecode(m['program']);
    return Saved(
        Entry(url, Uri.parse(m['cover']), m['label'], type,
            chapter: m['chapter'] == true,
            streams: type == Kind.video
                ? MovieSource.restore(url, m['streams'])
                : const [],
            renditions: Renditions.decode(m['art']),
            original: m['original'] != null ? Uri.parse(m['original']) : null),
        Uri.parse(m['page']),
        plan,
        original:
            m['originalPage'] == true || type == Kind.album && plan == null);
  }
}

/// Per-file dictionary avoids writing and decoding the same multi-branch
/// program for every liked image. The complete snapshot travels to the
/// writer once and all table references are local to that atomic write.
class _PinSnapshot {
  final bool random, remember;
  final Map<Mark, List<Saved>> pins;
  const _PinSnapshot(this.random, this.remember, this.pins);

  Map<String, Object> toJson() {
    final table = <ReadPlan, int>{};
    int? id(ReadPlan? plan) =>
        plan == null ? null : table.putIfAbsent(plan, () => table.length);
    final programs = <ReadPlan, int>{};
    final rows = <String, Object>{};
    for (final mark in Mark.values) {
      rows[mark.name] = [
        for (final saved in pins[mark]!) saved._encode(id(saved.plan))
      ];
    }
    return {
      'random': random,
      'remember': remember,
      'positions': [
        for (final plan in table.keys)
          {
            'index': programs.putIfAbsent(
                plan.at(0).prefer(0), () => programs.length),
            'branch': plan.branch,
            'depth': plan.cursor,
            if (plan.pinned) 'later': true,
          },
      ],
      'programs': [for (final root in programs.keys) root.toJson()],
      ...rows
    };
  }
}

final library = Library();

class Library extends ChangeNotifier {
  final _marks = {for (final type in Mark.values) type: <Uri, Saved>{}};
  ReadingJournal _journal = ReadingJournal();
  bool random = false;
  File? _file;
  final _pins = _Writer(), _visits = _Writer();
  File? _history;
  bool _locked = false;
  bool get locked => _locked;
  String? get error => _locked
      ? '收藏文件暂时无法读取，原文件已保留。'
      : _pins.failed
          ? '收藏变更未保存，请检查存储空间。'
          : _visits.failed
              ? '已看记录未保存。'
              : null;
  Timer? _delay;
  bool _dirty = false;
  bool remember = true;
  final _snapshots = <Mark, List<Saved>>{};
  List<Saved> _snapshot(Mark type) =>
      _snapshots[type] ??= _marks[type]!.values.toList(growable: false);
  final _latest = <Mark, _NewestPins>{};
  void _invalidate(Mark type) {
    _snapshots.remove(type);
    _latest.remove(type);
  }

  List<Saved> entries(Mark type) =>
      _latest[type] ??= _NewestPins(_snapshot(type));
  int count(Mark type) => _marks[type]!.length;
  bool has(Mark type, Uri url) => _marks[type]!.containsKey(url);
  int _historyRevision = 0;
  int get historyRevision => _historyRevision;
  bool seen(Entry item) => _journal.seen(item);
  ReadingPlace? position(Uri list, String scope) =>
      _journal.resume(list, scope);

  void locate(Uri list, Entry item, int index, String scope, {Entry? image}) {
    if (!remember || !_journal.update(list, item, index, scope, image: image)) {
      return;
    }
    _changed();
  }

  void toggle(Mark type, Saved saved) {
    if (_locked) return;
    final items = _marks[type]!;
    _invalidate(type);
    if (items.remove(saved.item.url) == null) items[saved.item.url] = saved;
    _commit();
  }

  /// Edits from a saved work are scoped to that exact snapshot, even if
  /// other subscriptions or works happen to use an identical program.
  Future<void> reviseWork(Saved work, ReadPlan expected, ReadPlan next) async {
    if (_locked || _file == null) throw const FormatException('无法写入收藏文件。');
    final url = work.item.url;
    final prior = <Mark, Saved>{}, replacements = <Mark, Saved>{};
    for (final mark in Mark.values) {
      final item = _marks[mark]![url];
      if (item == null ||
          item.item.kind != Kind.album ||
          item.original ||
          item.page != work.page ||
          item.plan != expected) continue;
      prior[mark] = item;
      replacements[mark] = item.withPlan(next);
    }
    if (prior.isEmpty) {
      throw const FormatException('此作品已移除或读法已更新，请从收藏或点赞重新打开。');
    }
    for (final pair in replacements.entries) {
      _invalidate(pair.key);
      _marks[pair.key]![url] = pair.value;
    }
    _commit();
    await _pins.writes;
    if (!_pins.failed) return;
    for (final pair in prior.entries) {
      _invalidate(pair.key);
      final items = _marks[pair.key]!;
      if (identical(items[url], replacements[pair.key])) {
        items[url] = pair.value;
      }
    }
    notifyListeners();
    throw const FormatException('作品读法未保存，原来的收藏已保留。');
  }

  void record(Entry item) {
    if (!remember || !_journal.add(item)) return;
    _historyRevision++;
    _changed();
  }

  void _changed() {
    _dirty = true;
    _delay ??= Timer(const Duration(milliseconds: 850), flushVisits);
  }

  void resetSeen() {
    _historyRevision++;
    _journal.clear();
    _dirty = true;
    flushVisits();
    notifyListeners();
  }

  void setRemember(bool value) {
    remember = value;
    _commit();
  }

  void setRandom(bool value) {
    random = value;
    _commit();
  }

  List<Entry> order(List<Entry> input, {Random? rng}) {
    if (!random) return input;
    final unseen = <Entry>[], prior = <Entry>[];
    for (final item in input) {
      (seen(item) ? prior : unseen).add(item);
    }
    unseen.shuffle(rng);
    prior.shuffle(rng);
    return [...unseen, ...prior];
  }

  Future<void> load(File path) async {
    _file = path;
    final visits = File('${path.path}.seen');
    List<String> previous = const [];
    try {
      final state = await _readMarks(path.path);
      for (final mark in Mark.values) {
        _invalidate(mark);
        _marks[mark]!
          ..clear()
          ..addAll(state.marks[mark]!);
      }
      random = state.random;
      remember = state.remember;
      _locked = false;
      previous = state.previous;
    } catch (_) {
      _locked = true;
    }
    try {
      final history = await ReadingJournal.open(visits.path, previous);
      _journal = history.log;
      _historyRevision++;
      _history = visits;
      if (history.legacy) {
        _dirty = true;
        flushVisits();
      }
    } catch (_) {
      _history = null;
      _visits.failed = true;
    }
    notifyListeners();
  }

  void flushVisits() {
    _delay?.cancel();
    _delay = null;
    final file = _history;
    if (!_dirty || file == null) return;
    _dirty = false;
    _visits.queue(file, _journal.snapshot, notifyListeners);
  }

  Future<void> get flushed async {
    flushVisits();
    await Future.wait([_pins.writes, _visits.writes]);
  }

  void retry() {
    if (_locked) {
      final file = _file;
      if (file != null) unawaited(load(file));
      return;
    }
    if (_pins.failed) _commit();
    if (_visits.failed && _history != null) {
      _dirty = true;
      flushVisits();
    }
  }

  void _commit() {
    notifyListeners();
    final file = _file;
    if (file == null || _locked) return;
    _pins.queue(
        file,
        () => _PinSnapshot(
            random, remember, {for (final m in Mark.values) m: _snapshot(m)}),
        notifyListeners);
  }
}

class _NewestPins extends ListBase<Saved> {
  final List<Saved> snapshot;
  _NewestPins(this.snapshot);
  @override
  int get length => snapshot.length;
  @override
  Saved operator [](int index) => snapshot[length - index - 1];
  @override
  set length(int value) => throw UnsupportedError('列表为只读');
  @override
  void operator []=(int index, Saved value) => throw UnsupportedError('列表为只读');
}

/// Positions on different chapters, pages and media menus share the same
/// immutable program. Only four small coordinates vary between bookmarks.
List<ReadPlan?> _readPrograms(Map data) {
  final positions = data['positions'];
  final raw = data['programs'] ?? data['rules'];
  if (raw is! List) return const [];
  final programs =
      raw.map<ReadPlan?>(ReadPlan.tryDecode).toList(growable: false);
  if (positions is! List) return programs;
  ReadPlan? position(Object? record) {
    if (record is! Map) return null;
    final id = record['index'],
        branch = record['branch'],
        depth = record['depth'];
    if (id is! int ||
        id < 0 ||
        id >= programs.length ||
        branch is! int ||
        depth is! int) return null;
    final base = programs[id];
    if (base == null) return null;
    try {
      final cursor = base.prefer(branch).at(depth);
      return record['later'] == true ? cursor.turnPage : cursor;
    } on FormatException {
      return null;
    }
  }

  return positions.map<ReadPlan?>(position).toList(growable: false);
}

typedef _Marks = ({
  Map<Mark, Map<Uri, Saved>> marks,
  bool random,
  bool remember,
  List<String> previous
});

Future<_Marks> _readMarks(String path) => Isolate.run(() async {
      final file = File(path);
      final data = await file.exists()
          ? jsonDecode(await file.readAsString()) as Map
          : const {};
      final table = _readPrograms(data);
      final saved = {for (final m in Mark.values) m: <Uri, Saved>{}};
      for (final mark in Mark.values) {
        for (final row in data[mark.name] ?? const []) {
          final item = Saved.decode(row as Map, table);
          saved[mark]![item.item.url] = item;
        }
      }
      final previous =
          (data['seen'] as List? ?? const []).whereType<String>().toList();
      return (
        marks: saved,
        random: data['random'] == true,
        remember: data['remember'] != false,
        previous: previous
      );
    }, debugName: '读取收藏');

Future<void> _persist(String path, Object rows) =>
    Isolate.run(() => replacePrivateText(File(path), jsonEncode(rows)),
        debugName: '保存本地阅读数据');

/// A history write must never serialize every saved reading plan. Coalesce
/// changes within a write, then take the next snapshot only when needed.
class _Writer {
  bool failed = false;
  bool _queued = false;
  Future<void> writes = Future.value();
  void queue(File path, Object Function() snapshot, VoidCallback changed) {
    if (_queued) return;
    _queued = true;
    writes = writes.then((_) async {
      _queued = false;
      final prior = failed;
      try {
        await _persist(path.path, snapshot());
        failed = false;
      } catch (_) {
        failed = true;
      }
      if (prior != failed) changed();
    });
  }
}
