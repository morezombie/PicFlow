part of 'reading_track.dart';

/// Each thumbnail owns a run of frames. Its unresolved continuation, if
/// present, is always at the tail of that run. Keep a flat array until a
/// thumbnail actually produces more than one slot.
class _FrameIndex {
  final _base = <ReadingSlot>[];
  final _expanded = <int, List<ReadingSlot>>{};
  final _extra = <int>[];
  int _growth = 0;
  int get length => _base.length + _growth;

  /// A one-off rebuild after a gap is filled can enumerate whole runs in
  /// order, without a logarithmic lookup for every expanded frame.
  Iterable<List<ReadingSlot>> get runs sync* {
    for (var i = 0; i < _base.length; i++) {
      yield _expanded[i] ?? [_base[i]];
    }
  }

  // Fenwick tree of extra slots (run length - 1). One-based indices make
  // the low bit the size of each covered interval.
  int _prefix(int count) {
    var sum = 0;
    for (var i = count; i > 0; i -= i & -i) {
      sum += _extra[i];
    }
    return sum;
  }

  void add(ReadingSlot frame) {
    _base.add(frame);
    if (_extra.isEmpty) return;
    final i = _base.length;
    final from = i - (i & -i);
    _extra.add(from == i - 1 ? 0 : _growth - _prefix(from));
  }

  int _cached = -1, _start = 0, _end = 0;

  /// Find the last prefix that fits before this zero-based frame number.
  /// Cache the enclosing interval for repeated layout and review callbacks.
  int _locate(int index) {
    RangeError.checkValidIndex(index, this, 'index', length);
    if (_cached >= 0 && index >= _start && index < _end) return _cached;
    var count = 0, offset = 0;
    for (var span = 1 << (_base.length.bitLength - 1); span != 0; span >>= 1) {
      final next = count + span;
      if (next > _base.length) continue;
      final after = offset + span + _extra[next];
      if (after <= index) {
        count = next;
        offset = after;
      }
    }
    _start = offset;
    _end = offset + (_expanded[count]?.length ?? 1);
    return _cached = count;
  }

  ReadingSlot operator [](int index) {
    if (_growth == 0) return _base[index];
    final bucket = _locate(index);
    return _expanded[bucket]?[index - _start] ?? _base[bucket];
  }

  /// Replace only the final placeholder in its own run. Subsequent runs
  /// are untouched regardless of the number of unvisited pages.
  void expand(int index, List<ReadingSlot> frames) {
    final bucket = _growth == 0 ? index : _locate(index);
    final run = _expanded[bucket];
    if (run == null) {
      _base[bucket] = frames.first;
      if (frames.length > 1) _expanded[bucket] = frames;
    } else {
      run.removeLast();
      run.addAll(frames);
    }
    final change = frames.length - 1;
    if (change == 0) return;
    _cached = -1;
    if (_extra.isEmpty) _extra.addAll(List.filled(_base.length + 1, 0));
    _growth += change;
    for (var i = bucket + 1; i <= _base.length; i += i & -i) {
      _extra[i] += change;
    }
  }
}
