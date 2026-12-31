import 'package:html/dom.dart';
import 'addresses.dart';
import 'model.dart';
import 'navigation_scopes.dart';
import 'continuity.dart';
import 'link_attributes.dart';
import 'chapter_order.dart';

// WordPress themes often put a screen-reader label around each number.
// Match the entire label so that "Chapter 2" cannot become a page control.
final _numericLabel = RegExp(
    r'^(?:(?:go to\s+)?page\s*|第\s*|[页頁]\s*)?(\d{1,6})\s*[页頁]?'
    r'(?:\s*(?:/|／|of|共)\s*(\d{1,6})\s*[页頁]?)?$',
    caseSensitive: false);

String? _turnNumber(String text) {
  if (text.isEmpty || text.length > 36) return null;
  final match = _numericLabel.firstMatch(ChapterNumber.normalize(text));
  if (match == null) return null;
  final total = int.tryParse(match[2] ?? '');
  if (total != null && int.parse(match[1]!) > total) return null;
  return match[1];
}

int? _number(Element node, String text) {
  for (final value in [
    text,
    node.attributes['aria-label'],
    node.attributes['title']
  ]) {
    if (value == null) continue;
    final number = _turnNumber(value.trim());
    if (number != null) return int.tryParse(number);
  }
  return null;
}

int? _activeNumber(Element scope) {
  final values = <int>{};
  for (final active in scope.querySelectorAll(
      '[aria-current="page"],.active,.current,[aria-selected="true"],b,strong')) {
    if ((active.localName == 'strong' || active.localName == 'b') &&
        active.parent?.localName == 'a') continue;
    final value = _number(active, active.text.trim());
    if (value != null) values.add(value);
    if (values.length > 1) return null;
  }
  return values.singleOrNull;
}

final _nextLabel = RegExp(
    r'^(?:next(?: page)?|more|older(?: posts)?|load more|下[一壹]?[页頁張张]|下[一壹]张图|下一張圖|后[一壹]?[页頁]|更多|加载更多|次へ|次のページ|다음|[›»→>]+)[ ›»→>]*$',
    caseSensitive: false);
final _nextClass =
    RegExp(r'(?:^|[-_\s])next(?:postslink)?(?:$|[-_\s])', caseSensitive: false);
final _notPage = RegExp(
    r'(?:^|[-_\s])(?:disabled|ads?|advert(?:isement)?|sponsored|promo|comments?|related|'
    r'recommendations?|carousel|slider|(?:post|chapter|entry|work)[-_]navigation|'
    r'next[-_](?:chapter|post|work|episode))(?:$|[-_\s])',
    caseSensitive: false);
final _nextWork = RegExp(
    r'(?:下|上)一?[個个]?\s*(?:[章节節集篇部本回话話]|作品|[图圖]集|相[册冊])|'
    r'(?:次|前)の(?:章|話|作品)|(?:다음|이전)\s*(?:화|작품)|'
    r'\b(?:next|previous|prev)\s+(?:chapter|episode|work|album|post|book|volume|gallery|article|comic|issue)\b',
    caseSensitive: false);

final _backLink =
    RegExp(r'(?:^|\s)(?:sponsored|prev)(?:$|\s)', caseSensitive: false);

bool _excludedTurn(Element a, String label) {
  if (((a.classes.contains('last') || a.attributes['rel'] == 'last') &&
          _turnNumber(label) == null) ||
      _backLink.hasMatch(a.attributes['rel'] ?? '') ||
      _backLink.hasMatch(a.className)) {
    return true;
  }
  for (Element? el = a; el != null && el.localName != 'body'; el = el.parent) {
    if (el.localName == 'aside' ||
        el.attributes['aria-disabled'] == 'true' ||
        _notPage.hasMatch(el.id) ||
        _notPage.hasMatch(el.className)) return true;
  }
  return false;
}

bool _forwardHint(Element a, String text) =>
    a.attributes['rel']?.split(' ').contains('next') == true ||
    _nextClass.hasMatch(a.className) ||
    _nextLabel.hasMatch(text) ||
    _nextLabel.hasMatch(a.attributes['aria-label'] ?? '') ||
    _nextLabel.hasMatch(a.attributes['title'] ?? '') ||
    text.isEmpty &&
        (_nextClass.hasMatch(a.parent?.className ?? '') ||
            a.parent?.classes.contains('page-links') == true &&
                a.previousElementSibling?.classes.contains('current') == true);

final _pagerName =
    RegExp(r'pag(?:e|ination|ing)|页码|頁碼|翻页|翻頁', caseSensitive: false);
Element? _pagerAncestor(Element a) {
  if (LinkPicker.role(a) == PickerRole.pages) return LinkPicker.owner(a);
  const groups = {
    'pager',
    'page-links',
    'pagination',
    'wp-pagenavi',
    'post-nav-links',
    'pagenav',
    'pages',
    'paging'
  };
  for (var el = a.parent; el != null; el = el.parent) {
    if (_pagerName.hasMatch(el.attributes['aria-label'] ?? '') ||
        groups.contains(el.id) ||
        el.classes.any(groups.contains)) return el;
  }
  if (a.classes.contains('post-page-numbers') ||
      a.classes.contains('page-numbers')) {
    return a.parent;
  }
  return null;
}

/// Retain the evidence behind each forward link. A detail page must prove
/// continuity of the same work, even when the publisher supplies rel=next.
class NavigationIndex {
  final Uri here;
  final NavigationScopes regions;
  NavigationIndex(this.here, Iterable<Element> tree)
      : regions = NavigationScopes(tree);
  final _scopes = <Element, int?>{};
  final _links = <(String, Element?), PageLink>{};

  /// Only a published URL equal to the current document identifies the
  /// selected coordinate. A user's selected form values are never read.
  void currentOption(Element el, String label) {
    if (LinkPicker.role(el) != PickerRole.pages) return;
    final menu = LinkPicker.owner(el);
    final number = _number(el, label);
    if (menu == null || number == null) return;
    _scopes.update(menu, (old) => old == number ? number : null,
        ifAbsent: () => number);
  }

  Iterable<PageLink> get links sync* {
    final ranges = regions.finish();
    for (final pair in _links.entries) {
      final range = ranges[pair.key.$2];
      if (range == null && pair.key.$2 != null) continue;
      yield pair.value.within(range);
    }
  }

  static final _firstLast = RegExp(
      r'^(?:first|last|首页|末页|尾页|上一?[页頁]|previous|prev|[‹«←<]+)$',
      caseSensitive: false);

  /// A collection can publish its continuation on the list itself.
  /// Do not let a sibling gallery consume this relation.
  void collection(Element owner, Uri target) {
    if (_excludedTurn(owner, '') ||
        !pageAllowed(target, from: here) ||
        !documentLink(target)) return;
    add(owner, target, '加载更多', collection: true);
  }

  /// True consumes a page control, preventing it from becoming a work card.
  bool add(Element anchor, Uri target, String label,
      {bool chapter = false, bool collection = false, bool loadMore = false}) {
    final rel = (anchor.attributes['rel'] ?? '').toLowerCase().split(' ');
    if (rel.contains('prev') ||
        _firstLast.hasMatch(label) ||
        _nextWork.hasMatch(label) ||
        _nextWork.hasMatch(anchor.attributes['title'] ?? '') ||
        _nextWork.hasMatch(anchor.attributes['aria-label'] ?? '')) return true;
    if (chapter) return false;
    final numeric = collection || loadMore ? null : _number(anchor, label);
    final forward = loadMore || _forwardHint(anchor, label);
    if (!forward && numeric == null) return false;
    final scope = _pagerAncestor(anchor);
    final pager = collection || scope != null;
    if (_excludedTurn(anchor, label)) return pager;
    final active = scope == null
        ? null
        : _scopes.putIfAbsent(scope, () => _activeNumber(scope));
    final continuity = Continuity.compare(here, target,
        pager: pager, forward: forward, label: numeric, active: active);
    if (clientRoute(target) && continuity == null) return pager || forward;
    final adjacent = continuity != null;
    final detail = continuity?.detail ?? false;
    final cursor = continuity?.cursor ?? false;
    if (!adjacent && numeric != null) return pager || forward;
    if (!forward && !adjacent) return pager;
    final scopeOwner = collection
        ? (root: regions.bind(anchor), declared: true)
        : regions.owner(anchor);
    if (scopeOwner == null) return true;
    final published = scopeOwner.declared && (collection || loadMore);
    final shape = RouteShape(target);
    final terms = {
      if (continuity != null) 'axis:${continuity.axis}',
      if (published) 'nav:collection',
      if (loadMore) 'nav:more',
      if (rel.contains('next')) 'nav:rel',
      if (pager) 'nav:container',
      if (cursor) 'nav:cursor',
      if (detail) 'nav:continuous',
      if (adjacent) 'nav:adjacent',
      if (numeric != null) 'nav:number',
      if (forward) 'nav:forward',
      if (shape.family.isNotEmpty) 'family:${shape.family}',
      'path:${shape.pattern}',
    };
    final score = (adjacent ? 50 : 0) +
        (detail ? 15 : 0) +
        (cursor ? 60 : 0) +
        (published && !adjacent ? 38 : 0) +
        (forward ? 15 : 0) +
        (pager ? 14 : 0) +
        (rel.contains('next') ? 10 : 0);
    final link = PageLink(
        target,
        label.isEmpty ? '下一页' : label,
        cursor || loadMore || collection
            ? Landmark.more
            : numeric != null
                ? Landmark.numbered
                : Landmark.next,
        score,
        terms);
    final key = (sequenceIdentity(target), scopeOwner.root);
    if ((_links[key]?.confidence ?? -1) < score) _links[key] = link;
    return true;
  }
}
