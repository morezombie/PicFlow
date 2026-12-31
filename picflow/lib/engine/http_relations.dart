import 'addresses.dart';
import 'continuity.dart';
import 'model.dart';
import 'syndication.dart';

import 'http_links.dart';

class HttpRelations {
  static Source apply(Source page, List<DocumentRelation> relations) {
    if (relations.isEmpty) return page;
    final navigation = [...page.navigation];
    final parents = {for (final item in page.parents) item.url: item};
    final sections = {...page.sections};
    for (final link in relations) {
      final url = link.url;
      if (link.rel == 'alternate') {
        if (Syndication.formats.contains(link.mime) ||
            link.mime == 'application/json') {
          sections.putIfAbsent('$url', () => '站点订阅源');
        }
      } else if (link.rel == 'next') {
        final change = Continuity.compare(page.url, url,
            pager: true, forward: true, label: null, active: null);
        final shape = RouteShape(url);
        navigation
            .add(PageLink(url, '下一页', Landmark.next, change == null ? 25 : 90, {
          'nav:forward',
          'nav:rel',
          if (change != null) 'axis:${change.axis}',
          if (change != null) 'nav:adjacent',
          if (change?.detail == true) 'nav:continuous',
          if (change?.cursor == true) 'nav:cursor',
          if (shape.family.isNotEmpty) 'family:${shape.family}',
          'path:${shape.pattern}'
        }));
      } else {
        final role = link.rel == 'up' || link.rel == 'collection'
            ? ParentRelation.up
            : ParentRelation.contents;
        parents.putIfAbsent(url, () => ParentLink(url, '', role));
      }
    }
    return page.withRelations(navigation, parents.values, sections);
  }
}
