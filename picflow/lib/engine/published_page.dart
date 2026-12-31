import 'addresses.dart';
import 'link_attributes.dart';
import 'model.dart';

/// A published continuation belongs to the collection that declared it.
/// A token, page number, or boolean alone is never a navigable address.
class PublishedPage {
  final PageLink? link;
  final bool unresolved;
  const PublishedPage._(this.link, {this.unresolved = false});

  factory PublishedPage.of(Map container, Uri here,
      {String? origin, Map? outer, Uri? Function(String)? resolve}) {
    Map? fields(Object? value) => value is Map ? value : null;
    var more = false;
    for (final data in [container, if (outer != null) outer]) {
      final info = fields(data['pagination'] ?? data['pageInfo']);
      final links = fields(data['links'] ?? data['_links']);
      final hasMore = info?['hasNextPage'] ??
          info?['has_more'] ??
          data['has_more'] ??
          data['hasMore'];
      if (hasMore == false) return const PublishedPage._(null);
      more |= hasMore == true;
      Object? raw = data['next_url'] ??
          data['next_page_url'] ??
          data['nextPageUrl'] ??
          links?['next'] ??
          info?['next'] ??
          info?['nextUrl'] ??
          info?['next_page_url'] ??
          data['next'];
      if (raw is Map) raw = raw['href'] ?? raw['url'];
      if (raw is! String || !LinkAttributes.explicitReference(raw)) continue;
      final target =
          resolve == null ? resolveNavigation(here, raw) : resolve(raw);
      if (target == null ||
          !pageAllowed(target, from: here) ||
          clientRoute(target) ||
          !documentLink(target) ||
          sequenceIdentity(target) == sequenceIdentity(here)) continue;
      return PublishedPage._(PageLink(
          target,
          '列表下一页',
          Landmark.next,
          108,
          {
            'nav:cursor',
            'nav:forward',
            'nav:rel',
            if (origin != null) 'axis:$origin'
          },
          owner: origin == null ? null : 'origin:$origin'));
    }
    return PublishedPage._(null, unresolved: more);
  }
}
