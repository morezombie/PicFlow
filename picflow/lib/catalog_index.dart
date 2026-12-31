import 'parser.dart';
import 'subscriptions.dart';

enum FeedFilter {
  all(null),
  available('可用'),
  live('直读'),
  repair('需处理');

  final String? label;
  const FeedFilter(this.label);

  bool includes(ReadReport result) => switch (this) {
        all => true,
        available => result.usable,
        live => result.evidence == Evidence.original,
        repair => result.evidence.needsAttention,
      };
}

/// Stable for the entire subscription snapshot. Rebuilding a header or
/// expanding a group should not repeatedly parse or percent-decode URLs.
class CatalogEntry {
  final Feed feed;
  final ReadReport status;
  String? qualifier;
  CatalogEntry(this.feed, this.status);
  String get host => feed.url.host;
  String get key => feed.key;
}

class CatalogGroup {
  final String host;
  final List<CatalogEntry> entries = [];
  int usable = 0;
  CatalogGroup(this.host);
  void add(CatalogEntry entry) {
    entries.add(entry);
    if (entry.status.usable) usable++;
  }
}

class CatalogIndex {
  final List<CatalogEntry> entries = [];
  int live = 0, usable = 0, repair = 0;
  final bool Function(String)? pinned;
  CatalogIndex(Iterable<Feed> feeds, ReadReport Function(String) report,
      {this.pinned}) {
    final repeated = <(String, String), CatalogEntry>{};
    for (final feed in feeds) {
      final status = feed.original
          ? const ReadReport(Evidence.original)
          : report(feed.key);
      if (feed.original) live++;
      if (status.usable) usable++;
      if (status.evidence.needsAttention) repair++;
      final entry = CatalogEntry(feed, status);
      final key = (entry.host, feed.title.toLowerCase());
      final prior = repeated[key];
      if (prior != null) {
        prior.qualifier ??= locationLabel(prior.feed.url, short: true);
        entry.qualifier = locationLabel(feed.url, short: true);
      } else {
        repeated[key] = entry;
      }
      entries.add(entry);
    }
  }
  (FeedFilter, String)? _lastQuery;
  List<CatalogGroup> _groups = const [];
  CatalogRows view(FeedFilter filter, String query, Set<String> expanded) {
    final signature = (filter, query);
    if (_lastQuery != signature) {
      final groups = <String, CatalogGroup>{};
      for (final item in entries) {
        if (!filter.includes(item.status)) continue;
        if (query.isNotEmpty && !item.feed.search.contains(query)) continue;
        (groups[item.host] ??= CatalogGroup(item.host)).add(item);
      }
      _groups = pinned == null
          ? groups.values.toList(growable: false)
          : [
              for (final g in groups.values)
                if (pinned!(g.host)) g,
              for (final g in groups.values)
                if (!pinned!(g.host)) g,
            ];
      _lastQuery = signature;
    }
    return CatalogRows(_groups, expanded, expandAll: query.isNotEmpty);
  }
}

typedef CatalogRow = ({
  CatalogGroup group,
  CatalogEntry? entry,
  bool expanded,
  bool last
});

/// Keep one offset per site. Even a search exposing thousands of rows only
/// materializes the entries requested by the visible Flutter sliver.
class CatalogRows {
  final List<CatalogGroup> groups;
  final _offsets = <int>[];
  int count = 0, length = 0;
  CatalogRows(this.groups, Set<String> expanded, {required bool expandAll}) {
    for (final group in groups) {
      _offsets.add(length);
      count += group.entries.length;
      length += 1 +
          (expandAll || expanded.contains(group.host)
              ? group.entries.length
              : 0);
    }
    _offsets.add(length);
  }
  Set<String> get visible => {
        for (final group in groups)
          for (final item in group.entries) item.key
      };
  CatalogRow operator [](int row) {
    RangeError.checkValidIndex(row, this, 'row', length);
    var lo = 0, hi = groups.length;
    while (hi - lo > 1) {
      final middle = (lo + hi) ~/ 2;
      if (_offsets[middle] <= row) {
        lo = middle;
      } else {
        hi = middle;
      }
    }
    final group = groups[lo];
    final offset = row - _offsets[lo];
    return (
      group: group,
      entry: offset == 0 ? null : group.entries[offset - 1],
      expanded: _offsets[lo + 1] - _offsets[lo] > 1,
      last: row + 1 == _offsets[lo + 1]
    );
  }
}
