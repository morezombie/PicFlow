import 'package:html/dom.dart';

/// Decide who owns an unlinked cover before distributing presentation data.
/// Every URL can have several occurrences (for example an image and a title).
/// A tie means that only the actual enclosing links keep their images.
class CardLinks {
  final _cards = <Element, _Owners>{};
  final _auxiliary = <Element>{};

  static final _byline = RegExp(
      r'(?:^|[\s_-])(?:author|byline|creator|comment(?:s)?|credit|avatar|publisher|contributor|profile)(?:$|[\s_-])',
      caseSensitive: false);
  static final _headline = RegExp(
      r'(?:^|[\s_-])(?:headline|permalink|entry-title|post-title|card-title)(?:$|[\s_-])',
      caseSensitive: false);
  static final _heading = RegExp(r'^h[1-6]$');
  static final _space = RegExp(r'\s+');

  /// Roles are local to the link. Never propagate the author of an
  /// article from the article element to every link in its body.
  void observe(Element anchor, Element? card, Uri url,
      {required bool directory}) {
    final relations =
        (anchor.attributes['rel'] ?? '').toLowerCase().split(_space);
    var primary = relations.contains('bookmark');
    var auxiliary = relations.contains('author');
    Element? cursor = anchor;
    for (var i = 0; cursor != null && i < 4; i++, cursor = cursor.parent) {
      if (i > 0 &&
          (cursor == card ||
              const {'article', 'section', 'body', 'li', 'tr'}
                  .contains(cursor.localName))) break;
      final attrs = cursor.attributes;
      final role = '${attrs["itemprop"] ?? ""} ${attrs["class"] ?? ""}';
      auxiliary |= _byline.hasMatch(role);
      primary |=
          _heading.hasMatch(cursor.localName ?? '') || _headline.hasMatch(role);
    }
    if (auxiliary && !relations.contains('bookmark')) {
      _auxiliary.add(anchor);
      return;
    }
    if (directory || card == null) return;
    final owners = (_cards[card] ??= _Owners());
    owners.add(url, primary ? 2 : 0);
  }

  void associate(Element? anchor, Element? card, Uri? url) {
    if (anchor == null ||
        card == null ||
        url == null ||
        _auxiliary.contains(anchor)) return;
    final owners = _cards[card];
    if (owners != null && owners.candidates.containsKey(url)) {
      owners.add(url, 3);
    }
  }

  bool secondary(Element link) => _auxiliary.contains(link);
  bool hasWork(Element? card) => _cards.containsKey(card);
  Uri? owner(Element? card) => _cards[card]?.primary;
  bool owns(Element? card, Uri url) => _cards[card]?.primary == url;
  bool keyLink(Element? card, Uri url) => _cards[card]?.prominent(url) == true;
}

class _Owners {
  final candidates = <Uri, int>{};
  int _highest = -1;
  Uri? primary;
  void add(Uri url, int rank) {
    final prior = candidates[url];
    if (prior != null && prior >= rank) return;
    candidates[url] = rank;
    if (rank > _highest) {
      primary = url;
      _highest = rank;
    } else if (rank == _highest && primary != url) {
      primary = null;
    }
  }

  bool prominent(Uri url) => (candidates[url] ?? 0) > 0;
}
