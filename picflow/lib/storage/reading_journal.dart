import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'package:crypto/crypto.dart';

import '../engine/addresses.dart';
import '../engine/model.dart';

/// An exact marker within an already opened list. No navigation can start
/// from a marker. URL digests avoid retaining raw URLs in the visit file,
/// but are not encryption and do not hide known addresses from comparison.
class ReadingPlace {
  final String _item;
  final int hint;
  final String? _frame;
  const ReadingPlace._(this._item, this.hint, [this._frame]);
  bool get hasFrame => _frame != null;
  bool shows(Entry image) =>
      _frame != null &&
      _frame.startsWith(_slot(image)) &&
      _frame == _itemId(image);

  bool includes(Entry item) =>
      _item.startsWith(_slot(item)) && _item == _itemId(item);
  Map<String, Object> toJson() =>
      {'item': _item, 'hint': hint, if (_frame != null) 'frame': _frame};
}

// Bucket misses avoid computing a full digest for every unseen item in
// a long list. The bucket is never sufficient to establish a match.
final _buckets = Expando<String>('history bucket');
String _bucket(String address) {
  var value = 0;
  for (var i = 0; i < address.length; i++) {
    value = (value * 31 + address.codeUnitAt(i)) & 0xffff;
  }
  return value.toRadixString(16).padLeft(4, '0');
}

String _slot(Entry item) => _buckets[item.url] ??= _bucket(item.identity);
final _cache = Expando<String>('reading identity');
String _digestOf(String value) => sha256.convert(utf8.encode(value)).toString();
String _identity(Uri address) =>
    _cache[address] ??= _digestOf(sequenceIdentity(address));
// Separate reading positions for two selected lists on the same URL.
// The subscription title, chosen default and chapter count are irrelevant.
final _scopes = Expando<Map<String, String>>('reading scopes');
String _placeId(Uri address, String scope) {
  if (scope.isEmpty) return _identity(address);
  final table = _scopes[address] ??= {};
  if (table.length >= 16) table.clear();
  return table.putIfAbsent(
      scope, () => _digestOf('${_identity(address)}\n$scope'));
}

String _itemId(Entry item) =>
    _slot(item) + (_cache[item.url] ??= _digestOf(item.identity));

/// Only entries actually shown on screen are recorded. Eviction is bounded
/// independently for seen items and per-list reading positions.
class ReadingJournal {
  static const maxItems = 5000, maxPlaces = 256;
  final _seen = <String>{};
  final _sizes = <String, int>{};
  final _places = <String, ReadingPlace>{};
  bool get empty => _seen.isEmpty && _places.isEmpty;
  bool seen(Entry item) =>
      _sizes.containsKey(_slot(item)) && _seen.contains(_itemId(item));

  bool add(Entry item) => _insert(_itemId(item));

  bool _insert(String key) {
    if (!_seen.add(key)) return false;
    final bucket = key.substring(0, 4);
    _sizes[bucket] = (_sizes[bucket] ?? 0) + 1;
    if (_seen.length > maxItems) {
      final first = _seen.first;
      _seen.remove(first);
      final old = first.substring(0, 4);
      final left = _sizes[old]! - 1;
      if (left == 0) {
        _sizes.remove(old);
      } else {
        _sizes[old] = left;
      }
    }
    return true;
  }

  ReadingPlace? resume(Uri list, String scope) =>
      _places.isEmpty ? null : _places[_placeId(list, scope)];

  bool update(Uri list, Entry item, int index, String scope, {Entry? image}) {
    if (index < 0 || !pageAllowed(list) || !valid(item.url)) return false;
    final key = _placeId(list, scope);
    final prior = _places[key];
    final frame = image == null ? null : _itemId(image);
    if (prior != null &&
        prior.hint == index &&
        prior._frame == frame &&
        prior.includes(item)) return false;
    _places.remove(key);
    _places[key] = ReadingPlace._(_itemId(item), index, frame);
    if (_places.length > maxPlaces) _places.remove(_places.keys.first);
    return true;
  }

  void clear() {
    _seen.clear();
    _sizes.clear();
    _places.clear();
  }

  Map<String, Object> snapshot() => {
        'version': 2,
        'seen': _seen.toList(growable: false),
        'places': {..._places}
      };

  static final _tagged = RegExp(r'^[0-9a-f]{68}$');
  static final _digest = RegExp(r'^[0-9a-f]{64}$');
  static Future<({ReadingJournal log, bool legacy})> open(
          String path, List<String> previous) =>
      Isolate.run(() async {
        final file = File(path);
        final data = await file.exists()
            ? jsonDecode(await file.readAsString())
            : previous;
        final result = ReadingJournal();
        if (data is List) {
          for (final text in data
              .skip(max(0, data.length - maxItems))
              .whereType<String>()) {
            final url = Uri.tryParse(text);
            if (url != null && valid(url)) {
              final address = sequenceIdentity(url);
              result._insert(_bucket(address) + _digestOf(address));
            }
          }
          return (log: result, legacy: data.isNotEmpty);
        }
        if (data is! Map ||
            data['version'] != 2 ||
            data['seen'] is! List ||
            data['places'] is! Map) {
          throw const FormatException('无法读取本地阅读位置');
        }
        final seen = data['seen'] as List;
        for (final value
            in seen.skip(max(0, seen.length - maxItems)).whereType<String>()) {
          if (_tagged.hasMatch(value)) result._insert(value);
        }
        final places = data['places'] as Map;
        for (final row
            in places.entries.skip(max(0, places.length - maxPlaces))) {
          final id = row.key, value = row.value;
          if (id is! String || !_digest.hasMatch(id) || value is! Map) continue;
          final key = value['item'], hint = value['hint'];
          if (key is! String ||
              !_tagged.hasMatch(key) ||
              hint is! int ||
              hint < 0) continue;
          final frame = value['frame'];
          result._places[id] = ReadingPlace._(key, hint,
              frame is String && _tagged.hasMatch(frame) ? frame : null);
        }
        return (log: result, legacy: false);
      }, debugName: '读取已看与续读位置');
}
