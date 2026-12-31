import 'list_search.dart';
import 'model.dart';

/// A label is evidence only. Never synthesize a chapter URL, infer a
/// missing chapter or move a bonus episode around in the published list.
class ChapterNumber {
  final int? volume;
  final double number;
  final String unit;
  const ChapterNumber._(this.number, this.unit, this.volume);

  static const _figures = '零〇一二两兩三四五六七八九十百千';
  static const _number =
      r'([0-9]{1,6}(?:[.][0-9]{1,3})?|[零〇一二两兩三四五六七八九十百千]{1,10})';
  static final _asia = RegExp('(?:第\\s*)?$_number\\s*([章节節话話回集화편])');
  static final _west = RegExp(
      r'\b(ch(?:apter)?|ep(?:isode)?|cap(?:ítulo|itulo)?|chapitre|folge|глава)\.?\s*[-#:]?\s*'
      '$_number(?![0-9.])',
      caseSensitive: false);
  static final _volume = RegExp(
      r'(?:\bvol(?:ume)?\.?\s*|卷\s*)(\d{1,4})(?!\d)|(?:第\s*)?'
      '$_number\\s*[卷巻]',
      caseSensitive: false);
  static final _plain = RegExp(r'^(?:第\s*|#)?' '$_number' r'$');
  static final _extra = RegExp(
      r'番外|特典|特别|特別|预告|預告|上篇|下篇|前篇|后篇|後篇|[（(]\s*[上下中]\s*[）)]|\b(?:extra|bonus|special|part)\b',
      caseSensitive: false);
  static final _wide = RegExp('[０-９＃．]');
  static String normalize(String label) {
    final text = label.trim();
    if (!_wide.hasMatch(text)) return text;
    return text.replaceAllMapped(
        _wide, (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0));
  }

  static int? _chinese(String digits) {
    const values = {
      '零': 0,
      '〇': 0,
      '一': 1,
      '二': 2,
      '两': 2,
      '兩': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9
    };
    const units = {'千': 1000, '百': 100, '十': 10};
    var total = 0, last = 10000;
    int? current;
    for (final char in digits.split('')) {
      if (!_figures.contains(char)) return null;
      final unit = units[char];
      if (unit == null) {
        current = (current ?? 0) * 10 + values[char]!;
        if (current > 999999) return null;
      } else {
        if (unit >= last || (current ?? 0) > 9) return null;
        last = unit;
        total += (current ?? 1) * unit;
        current = null;
      }
    }
    return total + (current ?? 0);
  }

  static double? _read(String? value) => value == null
      ? null
      : double.tryParse(value) ?? _chinese(value)?.toDouble();

  /// Only a whole ordinal is a query. A title such as '夏天 第三话'
  /// must retain the additional words when looking up a story.
  static ChapterNumber? query(String input) {
    if (input.length > 48) return null;
    final key = normalize(input);
    bool full(RegExp re) => re.matchAsPrefix(key)?.end == key.length;
    if (!full(_plain) && !full(_asia) && !full(_west)) return null;
    return parse(key);
  }

  static ChapterNumber? parse(String title) {
    if (title.length > 256 || title.isEmpty || _extra.hasMatch(title)) {
      return null;
    }
    final label = normalize(title);
    final volumeMatch = _volume.firstMatch(label);
    final volume = _read(volumeMatch?[1] ?? volumeMatch?[2])?.toInt();
    final east = _asia.allMatches(label).take(2).toList();
    final west = _west.allMatches(label).take(2).toList();
    if (east.length + west.length > 1) return null;
    final double? n;
    final String unit;
    if (east.isNotEmpty) {
      n = _read(east.single[1]);
      unit = east.single[2]!.replaceAll('話', '话').replaceAll('節', '节');
    } else if (west.isNotEmpty) {
      n = _read(west.single[2]);
      final raw = west.single[1]!.toLowerCase();
      unit = raw.startsWith('ch')
          ? 'ch'
          : raw.startsWith('ep')
              ? 'ep'
              : raw;
    } else {
      n = _read(_plain.firstMatch(label)?[1]);
      unit = 'number';
    }
    return n == null ? null : ChapterNumber._(n, unit, volume);
  }
}

/// The directory itself always remains in source order. Only offer a
/// direct successor when the labels in this run are unambiguous.
class ChapterOrder {
  final List<Entry> _entries;
  final _numbers = <int, ChapterNumber?>{};
  ChapterOrder(this._entries);
  ChapterNumber? _at(int index) {
    if (index < 0 || index >= _entries.length) return null;
    return _numbers.putIfAbsent(index, () {
      final row = _entries[index];
      return row.chapter ? ChapterNumber.parse(row.label) : null;
    });
  }

  /// Never skip over a special or a differently labelled volume. Fractional
  /// chapters remain in the directory and have to be chosen explicitly.
  int? direction(int index) {
    final current = _at(index);
    if (current == null) return null;
    int? direction;
    var nearby = 0;
    for (final offset in [-1, 1]) {
      final neighbor = _at(index + offset);
      if (neighbor == null ||
          neighbor.unit != current.unit ||
          neighbor.volume != current.volume) continue;
      final step = neighbor.number - current.number;
      if (step == 0) return null;
      final sign = step > 0 ? offset : -offset;
      if (direction != null && direction != sign) return null;
      direction = sign;
      nearby++;
    }
    if (nearby == 1 && current.unit == 'number') {
      // At the first or last row use a third number on the same side.
      // A single pair could just be two unrelated numeric titles.
      final side = index == 0
          ? 1
          : index == _entries.length - 1
              ? -1
              : 0;
      if (side == 0 || direction == null) return null;
      for (var distance = 1; distance <= 2; distance++) {
        final witness = _at(index + distance * side);
        if (witness == null ||
            witness.unit != current.unit ||
            witness.volume != current.volume ||
            witness.number != current.number + distance * side * direction) {
          return null;
        }
      }
    }
    return direction;
  }

  int? next(int index, {bool previous = false}) {
    final order = direction(index);
    if (order == null) return null;
    final step = previous ? -order : order;
    final current = _at(index)!;
    final candidate = _at(index + step);
    if (candidate == null ||
        candidate.volume != current.volume ||
        candidate.unit != current.unit ||
        current.number.truncateToDouble() != current.number ||
        candidate.number != current.number + (previous ? -1 : 1) ||
        direction(index + step) != order) return null;
    return index + step;
  }
}

/// Numeric queries aren't monotone when the user types more digits.
/// Build a separate posting list lazily, keeping every volume in order.
class PublicationSearch<T> {
  final bool chapters;
  final _text = ListSearch<T>();
  final _byNumber = <double, List<int>>{};
  List<T>? _indexed;
  int _until = 0;
  PublicationSearch({required this.chapters});

  List<int>? indices(List<T> entries, String input, String Function(T) title) {
    final key = chapters ? ChapterNumber.query(input) : null;
    if (key == null) return _text.indices(entries, input, title);
    if (!identical(entries, _indexed) || _until > entries.length) {
      _indexed = entries;
      _until = 0;
      _byNumber.clear();
    }
    while (_until < entries.length) {
      final i = _until++;
      final ordinal = ChapterNumber.parse(title(entries[i]));
      if (ordinal != null) {
        (_byNumber[ordinal.number] ??= []).add(i);
      }
    }
    return _byNumber[key.number] ?? const <int>[];
  }
}
