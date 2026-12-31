part of 'execution.dart';

/// A document may have one site pager, a pager on each tab and multiple
/// declared collection cursors. Resolve their identities once per Source.
/// A choice in one list must not silently advance a sibling list.
class _TurnTable {
  final Map<String, PageLink> _global = {};
  final List<(String, PageLink)> _ranged = [];
  final Map<String, List<(String, PageLink)>> _owned = {};
  late final List<PageLink> _shared = List.unmodifiable(_global.values);

  _TurnTable(Source page) {
    final here = sequenceIdentity(page.url);
    for (final link in page.navigation) {
      if (!pageAllowed(link.url, from: page.url)) continue;
      final identity = sequenceIdentity(link.url);
      if (identity == here) continue;
      final owner = link.owner;
      if (owner != null) {
        (_owned[owner] ??= []).add((identity, link));
      } else if (link.range != null) {
        _ranged.add((identity, link));
      } else {
        _put(_global, identity, link);
      }
    }
  }

  static int _width(PageLink link) {
    if (link.owner != null) return -1;
    final range = link.range;
    return range == null ? 0x7fffffff : range.end - range.first;
  }

  static void _put(Map<String, PageLink> result, String key, PageLink link) {
    final old = result[key];
    if (old == null ||
        _width(link) < _width(old) ||
        _width(link) == _width(old) && link.confidence > old.confidence) {
      result[key] = link;
    }
  }

  List<PageLink> forSelection(Iterable<Occurrence> hits) {
    if (_ranged.isEmpty && _owned.isEmpty) return _shared;
    final owners = <String>{};
    int? low, high;
    for (final hit in hits) {
      if (_ranged.isNotEmpty) {
        if (low == null || low > hit.id) low = hit.id;
        if (high == null || high < hit.id) high = hit.id;
      }
      if (_owned.isNotEmpty) {
        for (final feature in hit.features) {
          if (_owned.containsKey(feature)) owners.add(feature);
        }
      }
    }
    Map<String, PageLink>? selected;
    void include((String, PageLink) record) {
      final (key, link) = record;
      final span = link.range;
      if (span != null &&
          low != null &&
          (!span.contains(low) || !span.contains(high!))) return;
      _put(selected ??= {..._global}, key, link);
    }

    for (final pair in _ranged) {
      include(pair);
    }
    for (final group in owners) {
      for (final pair in _owned[group]!) {
        include(pair);
      }
    }
    final all = selected;
    return all == null ? _shared : List.unmodifiable(all.values);
  }
}

/// Automatic choice prefers the narrowest applicable container. An explicit
/// pattern may also select a page-wide link, but it must be unambiguous.
class _Advance {
  final Uri? url;
  final Advisory? note;
  const _Advance(this.url, [this.note]);

  factory _Advance.find(List<PageLink> links, SelectionPattern? match,
      {required bool directory, required bool scoped}) {
    PageLink? first;
    var runnerUp = -1, span = 0x7fffffff;
    for (final link in links) {
      if (match != null) {
        if (!match.accepts(link.features)) continue;
        if (first != null) return const _Advance(null, Advisory.navigation);
      } else {
        final terms = link.features;
        final relation = directory ? 'nav:adjacent' : 'nav:continuous';
        // A list can publish a continuation served by a different document
        // shape. Require a scoped, declared binding, not a 'more' caption.
        // Media surfaces still need proof of continuity of this work.
        final namedList = directory &&
            scoped &&
            link.range != null &&
            terms.contains('nav:collection');
        if (!namedList &&
            !terms.contains(relation) &&
            !terms.contains('nav:cursor')) continue;
        if (!directory &&
            !terms.contains('nav:container') &&
            !terms.contains('nav:forward') &&
            !terms.contains('nav:number')) {
          continue;
        }
        if (scoped) {
          final width = _TurnTable._width(link);
          if (width > span) continue;
          if (width < span) {
            first = null;
            runnerUp = -1;
            span = width;
          }
        }
      }
      if (first == null || link.confidence > first.confidence) {
        runnerUp = first?.confidence ?? -1;
        first = link;
      } else if (link.confidence > runnerUp) {
        runnerUp = link.confidence;
      }
    }
    if (first == null) {
      return _Advance(null, links.isEmpty ? null : Advisory.endUnknown);
    }
    if (runnerUp >= 0 && first.confidence - runnerUp < 12) {
      return const _Advance(null, Advisory.navigation);
    }
    return _Advance(first.url);
  }
}
