part of '../subscriptions.dart';

/// Labels belong to a subscription, not its parsing rule. Editing a rule or
/// archiving and restoring it does not move the subscription to another group.
class FeedCollections {
  static const all = '全部分组', personal = '自己添加', imported = '批量导入';
  static const sources = [all, personal, imported];
  final Map<String, List<String>> _labels;
  final Set<String> _pinned;
  final Map<String, int> _counts = {};
  late final Map<String, int> counts = Map.unmodifiable(_counts);
  late final List<String> groups = List.unmodifiable(
      (_counts.keys.where((name) => !sources.contains(name)).toList()..sort()));
  bool pinned(String host) => _pinned.contains(host);
  List<String> labels(String key) =>
      List.unmodifiable(_labels[key] ?? const []);
  FeedCollections._(_Shelf data)
      : _labels = data.labels,
        _pinned = data.pinned {
    for (final key in data.active.keys) {
      final tags = _labels[key];
      for (final name in [
        all,
        if (tags == null) personal else ...[imported, ...tags]
      ]) {
        _counts[name] = (_counts[name] ?? 0) + 1;
      }
    }
  }
  bool includes(String key, String group) {
    if (group == all) return true;
    final tags = _labels[key];
    if (tags == null) return group == personal;
    return group == imported || tags.contains(group);
  }
}

/// A local install can stage one collection in the app-specific directory.
/// Only the exact payload selected at build time can trigger this operation.
extension CollectionImport on Subscriptions {
  FeedCollections get collections => _data.collections;
  bool imported(String digest) => _data.imports.contains(digest);
  Future<void> pinSite(String host, bool value) => _commit((next) {
        if (value) {
          next.pinned.add(host);
        } else {
          next.pinned.remove(host);
        }
      });

  Future<int> importCollection(File file, String digest) async {
    if (imported(digest)) return 0;
    final path = file.path;
    final items = await Isolate.run(() => _readCollection(path, digest));
    return _commit((next) {
      if (!next.imports.add(digest)) return 0;
      final active = {
        for (final e in next.active.values) pageIdentity(e.url): e.key
      };
      final archived = {
        for (final e in next.removed.values) pageIdentity(e.url): e.key
      };
      var count = 0;
      for (final row in items) {
        final id = pageIdentity(row.feed.url);
        final key = active[id];
        if (key != null) {
          // Preserve the user's name, rule and previous version on overlap.
          next.labels[key] = row.tags;
          continue;
        }
        final old = next.removed.remove(archived[id]);
        if (old != null) next.labels.remove(old.key);
        final feed = old == null ? row.feed : row.feed._after(old);
        next.active[feed.key] = feed;
        next.labels[feed.key] = row.tags;
        count++;
      }
      return count;
    });
  }
}

typedef _Imported = ({Feed feed, List<String> tags});

// Only the built-in source filters have special meaning. All other group
// names are local metadata and never participate in rule selection.
final _unsupportedLabel =
    RegExp(r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]');
List<String> _collectionLabels(Object? input) {
  if (input is! List || input.length > 8) {
    throw const FormatException('每个订阅最多添加 8 个标签');
  }
  final names = <String>{};
  for (final item in input) {
    if (item is! String ||
        item.trim().isEmpty ||
        item.runes.length > 24 ||
        _unsupportedLabel.hasMatch(item) ||
        FeedCollections.sources.contains(item.trim())) {
      throw const FormatException('标签名称无效或与内置分组重复');
    }
    names.add(item.trim());
  }
  return List.unmodifiable(names);
}

Future<List<_Imported>> _readCollection(String path, String digest) async {
  const maxBytes = 4 * 1024 * 1024;
  final file = File(path);
  if (await file.length() > maxBytes) {
    throw const FormatException('文件过大');
  }
  final bytes = await file.readAsBytes();
  if (bytes.length > maxBytes || sha256.convert(bytes).toString() != digest) {
    throw const FormatException('导入文件与安装版本不符');
  }
  final rows = jsonDecode(utf8.decode(bytes));
  if (rows is! List || rows.isEmpty) {
    throw const FormatException('没有可订阅的栏目');
  }
  final seen = <String>{};
  final result = <_Imported>[];
  for (final row in rows) {
    if (row is! Map ||
        row['url'] is! String ||
        row['title'] is! String ||
        row['program'] is! Map) {
      throw const FormatException('订阅缺少网址、名称或阅读规则');
    }
    final feed = Feed(Uri.parse(row['url']), row['title'],
        plan: ReadPlan.decode(row['program']));
    if (!seen.add(pageIdentity(feed.url))) {
      throw const FormatException('文件中包含重复订阅');
    }
    final tags = _collectionLabels(row['tags'] ?? const []);
    result.add((feed: feed, tags: tags));
  }
  return result;
}
