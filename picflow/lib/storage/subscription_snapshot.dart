part of '../subscriptions.dart';

/// Decode a recognized container one record at a time. A structurally
/// unreadable container stays closed. Rows we cannot interpret remain opaque
/// across saves and can never become active through a later restart.
class _Shelf {
  final Map<String, Feed> active, removed;
  final List<Object?> isolated;
  final Map<String, List<String>> labels;
  final Set<String> pinned, imports;
  _Shelf(this.active, this.removed, this.isolated, this.labels, this.pinned,
      this.imports);
  _Shelf.empty() : this({}, {}, const [], {}, {}, {});
  _Shelf copy() => _Shelf({...active}, {...removed}, isolated, {...labels},
      {...pinned}, {...imports});

  factory _Shelf.decode(String raw) {
    final data = jsonDecode(raw);
    if (data is! Map ||
        data['format'] != 2 ||
        data['active'] is! List ||
        data['removed'] is! List ||
        (data.containsKey('isolated') && data['isolated'] is! List)) {
      throw const FormatException('无法识别订阅库版本');
    }
    final rejected = <Object?>[...?data['isolated'] as List?];
    final addresses = <String>{};
    final revisions = <String>{};
    Map<String, Feed> read(String key) {
      final result = <String, Feed>{};
      for (final row in data[key] as List) {
        try {
          final feed = Feed.fromJson(row as Map);
          final id = pageIdentity(feed.url);
          if (addresses.contains(id) ||
              revisions.contains(feed.revision) ||
              feed.revision.isEmpty ||
              feed.revision.length > 128 ||
              (feed.plan == null &&
                  (!feed.original || row['program'] != null))) {
            throw const FormatException('订阅记录冲突或读取方式不完整');
          }
          result[feed.key] = feed;
          addresses.add(id);
          revisions.add(feed.revision);
        } on Object {
          rejected.add({'section': key, 'value': row});
        }
      }
      return result;
    }

    final active = read('active');
    final removed = read('removed');
    final labels = <String, List<String>>{};
    if (data['labels'] case final Map values) {
      for (final key in [...active.keys, ...removed.keys]) {
        if (!values.containsKey(key)) continue;
        try {
          labels[key] = _collectionLabels(values[key]);
        } on FormatException {
          // Keep the subscription accessible when only its labels are damaged.
          labels[key] = const [];
        }
      }
    }
    Set<String> names(String key) => data[key] is List
        ? (data[key] as List).whereType<String>().toSet()
        : {};
    return _Shelf(active, removed, List.unmodifiable(rejected), labels,
        names('pinned'), names('imports'));
  }

  /// Include only domains extracted from formerly active rows. Never show a
  /// URL path from a damaged record and never make a request on its behalf.
  late final recovered = DomainList.addresses([
    for (final entry in isolated)
      if (entry case {'section': 'active', 'value': {'url': String url}}) url
  ]);

  String encode() => jsonEncode({
        'format': 2,
        if (labels.isNotEmpty) 'labels': labels,
        if (pinned.isNotEmpty) 'pinned': pinned.toList(),
        if (imports.isNotEmpty) 'imports': imports.toList(),
        'active': active.values.toList(),
        'removed': removed.values.toList(),
        if (isolated.isNotEmpty) 'isolated': isolated,
      });
  late final collections = FeedCollections._(this);
  late final domains = DomainList.addresses(active.keys);
  late final sites = Map<String, String>.unmodifiable(
      active.map((k, v) => MapEntry(k, v.title)));
  late final archived = Map<String, String>.unmodifiable(
      removed.map((k, v) => MapEntry(k, v.title)));
  late final plans = Map<String, ReadPlan>.unmodifiable({
    for (final row in active.values)
      if (row.plan != null) row.key: row.plan!
  });
}

Future<_Shelf> _readSubscriptions(String path) =>
    Isolate.run(() async => _Shelf.decode(await File(path).readAsString()),
        debugName: '读取订阅列表');

Future<void> _storeSubscriptions(String path, _Shelf data) =>
    Isolate.run(() => replacePrivateText(File(path), data.encode()),
        debugName: '保存订阅列表');
