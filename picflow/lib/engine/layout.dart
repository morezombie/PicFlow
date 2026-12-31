import 'addresses.dart';
import 'players.dart';
import 'fallback_media.dart';
import 'page_metadata.dart';
import 'slides.dart';
import 'link_attributes.dart';
import 'package:html/dom.dart';
import 'model.dart';
import 'topology.dart';
import 'reading_links.dart';

part 'article_scope.dart';

final spaces = RegExp(r'\s+');
String compact(String? value, {int limit = 100}) {
  if (value == null || value.isEmpty) return '';
  final bounded =
      value.length > limit * 5 ? value.substring(0, limit * 5) : value;
  final text = bounded.replaceAll(spaces, ' ').trim();
  return text.length <= limit ? text : '${text.substring(0, limit - 1)}…';
}

String elementLabel(Element element) {
  final attrs = element.attributes;
  final title = compact(attrs['aria-label'] ?? attrs['title'] ?? attrs['alt']);
  if (title.isNotEmpty) return title;
  // Bounded text walk: never join the text of the whole document for a card.
  final stack = <Node>[element];
  final text = StringBuffer();
  var budget = 56;
  while (stack.isNotEmpty && budget-- > 0 && text.length < 128) {
    final item = stack.removeLast();
    if (item is Text) {
      text.write(' ${compact(item.data)}');
      continue;
    }
    if (item is! Element ||
        const {'script', 'style', 'noscript', 'svg'}.contains(item.localName)) {
      continue;
    }
    stack.addAll(item.nodes.take(18).toList().reversed);
  }
  return compact(text.toString());
}

final _unsafe = RegExp(
    r'(?:^|[\s_-])(?:ad|ads|advert|advertising|advertisement|adsbygoogle|sponsor|sponsored|promo-banner|tracker|popup|cookie-notice)(?:$|[\s_-])',
    caseSensitive: false);
final _sliderPopup =
    RegExp(r'(?:^|[-_])(?:slider|carousel|gallery)[-_]popup(?=\s|$)');
final _postType =
    RegExp(r'/+(?:Article|BlogPosting|NewsArticle)$', caseSensitive: false);

// A CSS keyword on a link can be misleading. Require both the declared
// headline and a separate cover in the same article to point at that link.
bool _pairedArticleLink(Element link) {
  final href = link.attributes['href'];
  if (href == null ||
      href.isEmpty ||
      link.attributes['rel']?.split(spaces).contains('sponsored') == true) {
    return false;
  }
  final headline = link.parent?.attributes['itemprop'] == 'headline';
  final post = headline ? link.parent?.parent?.parent : link.parent;
  if (post == null ||
      post.localName != 'article' ||
      !_postType.hasMatch(post.attributes['itemtype'] ?? '')) return false;
  if (headline) {
    return post.children.take(12).any((e) =>
        e.localName == 'a' &&
        e.attributes['href'] == href &&
        e.querySelector('img, picture') != null);
  }
  if (link.querySelector('img, picture') == null) return false;
  return post
          .querySelector('header [itemprop="headline"] > a')
          ?.attributes['href'] ==
      href;
}

// Some dated sidebar lists reuse a layout class containing "-ads" on
// both post links. Only accept a same-origin destination corroborated by
// the title and cover of one card. Do not admit a promotional link.
final _compoundAd = RegExp(r'^[a-z]+[-_]ads?$', caseSensitive: false);
final _postLinks = Expando<Set<Element>>();

bool _pairedListLink(Element link, Uri? page) {
  if (page == null || !_compoundAd.hasMatch(link.className)) return false;
  Element? row = link.parent;
  for (var depth = 0;
      row != null && row.localName != 'li' && depth < 5;
      depth++) {
    row = row.parent;
  }
  if (row == null || row.localName != 'li') return false;
  return (_postLinks[row] ??= _verifiedPair(row, page)).contains(link);
}

Set<Element> _verifiedPair(Element row, Uri page) {
  final cover = row.querySelector(
      '.post-img a[href], .post-thumbnail a[href], figure a[href]');
  final title = row.querySelector(
      '.post-title a[href], .entry-title a[href], h2 a[href], h3 a[href]');
  if (cover == null ||
      title == null ||
      cover == title ||
      cover.attributes['href'] != title.attributes['href'] ||
      cover.querySelector('img,picture') == null ||
      title.text.trim().isEmpty ||
      row.querySelector('time,.updated,.post-date') == null) return {};
  for (final link in [cover, title]) {
    if ((link.attributes['rel'] ?? '')
            .toLowerCase()
            .split(spaces)
            .contains('sponsored') ||
        link.attributes.containsKey('onclick') ||
        !_compoundAd.hasMatch(link.className)) return {};
  }
  final url = resolveNavigation(page, title.attributes['href']);
  if (url == null || !pageAllowed(url, from: page) || !documentLink(url)) {
    return {};
  }
  return {title, cover};
}

final _more = RegExp(
    r'(?:load[-_ ]?more|show[-_ ]?more|加载更多|更多内容|顯示更多|載入更多|もっと見る)',
    caseSensitive: false);
// Layout modifiers describe controls inside the container, not the
// contents of the container itself (for example pagination_nav_1).
final _navStyle = RegExp(r'(?:pagination|slider|carousel)[-_]nav(?=[-_\s]|$)');
final _menu = RegExp(
    r'(?:^|[\s_-])(?:nav|navbar|menu|navigation|breadcrumb|categories|genres|taxonomy|tagcloud|topics)(?:$|[\s_-])');
final _noSidebar = RegExp(
    r'(?:^|[-_\s])(?:(?:no|without)[-_]sidebar|sidebar[-_](?:none|disabled))(?=\s|$)');
// A widget can be the main page builder. Only a widget area or an
// explicit sidebar is evidence of a secondary column.
final _aside = RegExp(
    r'(?:^|[\s_-])(?:sidebar|comments?|widgets|widget[-_]area|aside)(?:$|[\s_-])');
final _related = RegExp(
    r'(?:^|[\s_-])(?:related|recommend(?:ed|ations?)?|also-like|popular|trending|suggested)(?:$|[\s_-])');
final _main = RegExp(
    r'(?:^|[\s_-])(?:main|content|primary|gallery|reader|post-body|article-body|entry-content)(?:$|[\s_-])');
final _chapter = RegExp(
    r'(?:^|[\s_-])(?:chapter|chapters|episode|episodes|volumes?|chapterlist)(?:$|[\s_-])');
final _panel = RegExp(
    r'(?:^|[\s_-])(?:panels?|pages?|thumbs?|thumbnails?|slides?|gallery-thumbs|page-list)(?:$|[\s_-])');
final _hidden = RegExp(r'(?:display\s*:\s*none|visibility\s*:\s*hidden)',
    caseSensitive: false);
final _stable = RegExp(r'^[a-z][a-z_-]{1,31}$');
const _skipTokens = {
  'div',
  'clearfix',
  'clear',
  'visible',
  'hidden',
  'active',
  'first',
  'last',
  'odd',
  'even',
  'lazy',
  'lazyload',
  'lazyloaded',
  'loaded',
  'loading',
  'selected',
  'current',
  'aligncenter',
  'container',
  'row',
  'item',
  'block',
  'flex'
};
const _cardTags = {'article', 'li', 'figure', 'tr', 'dt', 'dd', 'section'};
const _skipTags = {
  'svg',
  'style',
  'template',
  'script',
  'head',
  'select',
  'textarea',
  'button',
  'input',
  'object',
  'embed',
  'canvas',
  'audio'
};

class _Region {
  final String tag;
  final List<String> classes;
  final Area area;
  final bool chapter, panel, repeat, slide, onlyImages;
  final Element? row;
  final ArticleScope publication;
  final String? marker;
  _Region(
      this.tag,
      this.classes,
      this.area,
      this.chapter,
      this.panel,
      this.repeat,
      this.row,
      this.marker,
      this.slide,
      this.onlyImages,
      this.publication);
}

class Layout {
  final PageMetadata metadata;
  final Map<Element, _Region> _tree = {};
  final Map<Element, Set<String>> _repeated = {};
  final List<Element> targets = [];
  final cursors = <Element, String>{};
  bool truncated = false;
  bool embedded = false;
  bool hasMicrodata = false;
  Iterable<Element> get elements => _tree.keys;
  bool interactive = false;
  static const _maxNodes = 85000;
  static const _maxTargets = 24000;
  final bool rendered;
  late final CardTopology topology;
  final _tokens = <String, String>{};
  String intern(String feature) => _tokens.putIfAbsent(feature, () => feature);
  final _areas = <Element, Area>{};
  final _cards = <Element, Element?>{};

  Layout(Document doc, {required this.rendered, Uri? page})
      : metadata = PageMetadata(doc) {
    final root = doc.body ?? doc.documentElement;
    if (root == null) {
      topology = CardTopology(const [], elementLabel);
      return;
    }
    final tracks = SlideTracks();
    final stack = <(Element, int)>[(root, 0)];
    var count = 0;
    while (stack.isNotEmpty) {
      if (++count > _maxNodes || targets.length >= _maxTargets) {
        truncated = true;
        break;
      }
      final (el, depth) = stack.removeLast();
      if (depth > 100) {
        truncated = true;
        continue;
      }
      final rawTag = el.localName ?? '';
      final tag = rawTag.length <= 16 ? rawTag : 'custom';
      if (tag == 'script') {
        if (!rendered) metadata.script(el);
        continue;
      }
      if (tracks.clone(el)) continue;
      final owner = _tree[el.parent];
      final inactive = !rendered && tracks.inactive(el);
      // A zoom control can contain the only copy of a gallery frame.
      // Keep its artwork without treating the button as a navigation link.
      final zoom = tag == 'button' &&
          !LinkAttributes.gettable(el) &&
          !el.attributes.containsKey('formaction') &&
          (el.attributes['aria-haspopup'] == 'dialog' ||
              el.attributes['type'] == 'button' &&
                  _repeated[el.parent]?.contains('button') == true &&
                  el.children.any((child) =>
                      child.localName == 'img' ||
                      child.localName == 'picture'));
      var imagesOnly = zoom || inactive || (owner?.onlyImages ?? false);
      if (imagesOnly &&
          !zoom &&
          !const {
            'div',
            'figure',
            'picture',
            'section',
            'li',
            'article',
            'img',
            'a',
            'span',
            'p'
          }.contains(tag)) continue;
      if (!zoom && _skipTags.contains(tag)) {
        if (tag == 'select') {
          if (!LinkAttributes.chooser(el)) continue;
        } else if (tag != 'button' || !LinkAttributes.gettable(el)) {
          if (tag == 'button' &&
              _more.hasMatch('${el.id} ${el.className} ${elementLabel(el)}')) {
            interactive = true;
          }
          continue;
        }
      }
      if (tag == 'option' &&
          (!const {'select', 'optgroup'}.contains(el.parent?.localName) ||
              el.attributes.containsKey('disabled'))) continue;
      final attrs = el.attributes;
      if (attrs.containsKey('hidden') ||
          attrs['aria-hidden'] == 'true' && !inactive ||
          attrs['rel'] == 'sponsored' ||
          _hidden.hasMatch(attrs['style'] ?? '')) continue;
      final desc =
          compact('${el.className} ${el.id} ${attrs['role'] ?? ''}', limit: 256)
              .toLowerCase();
      if (_unsafe.hasMatch(desc)) {
        // A popup-enabled inline gallery is still a visible track. Never
        // include its buttons or links, or relax the hidden-element checks.
        final track = tag == 'div' &&
            _sliderPopup.hasMatch(desc) &&
            !_unsafe.hasMatch(desc.replaceAll(_sliderPopup, ' ')) &&
            el.children.length >= 3 &&
            el.children.take(3).every((slide) =>
                slide.attributes.containsKey('data-item-index') &&
                slide.querySelector('img') != null);
        if (track) {
          imagesOnly = true;
        } else if (tag != 'a' ||
            (!_pairedArticleLink(el) && !_pairedListLink(el, page))) {
          continue;
        }
      }
      if (tag == 'noscript') continue;
      if (!imagesOnly) metadata.observe(el);
      if (attrs.containsKey('itemscope')) hasMicrodata = true;
      final above = owner?.area ?? Area.unknown;
      final area = _area(tag, desc, above);
      final classes = desc
          .split(' ')
          .where((s) => _stable.hasMatch(s) && !_skipTokens.contains(s))
          .take(4)
          .toList();
      final repeat = _repeated[el.parent]?.contains(tag) == true;
      final row = _cardTags.contains(tag) ||
              repeat && const {'a', 'div', 'td', 'p', 'section'}.contains(tag)
          ? el
          : owner?.row;
      final region = _Region(
          tag,
          classes,
          area,
          (owner?.chapter ?? false) || _chapter.hasMatch(desc),
          (owner?.panel ?? false) || _panel.hasMatch(desc),
          repeat,
          row,
          rendered ? attrs['data-pf-mark'] : null,
          tracks.isSlide(el) || (owner?.slide ?? false),
          imagesOnly,
          (owner?.publication ?? ArticleScope.none).enter(el, tag, area, desc));
      _tree[el] = region;
      if (isFrame(el)) {
        embedded = true;
        targets.add(el);
        continue;
      }
      if (tag == 'a' ||
          tag == 'img' ||
          PlayerHints.declared(el) ||
          tag == 'area' ||
          attrs.containsKey('data-bg') ||
          attrs.containsKey('data-background') ||
          attrs.containsKey('data-background-image') ||
          (attrs['style']?.contains('url(') ?? false) ||
          (attrs['style']?.contains('image-set(') ?? false) ||
          LinkAttributes.gettable(el) ||
          attrs.containsKey('data-poster')) {
        targets.add(el);
      }
      if (!imagesOnly &&
          const {'div', 'section', 'article', 'main', 'ol', 'ul', 'tbody'}
              .contains(tag)) {
        final continuation = LinkAttributes.next(el);
        if (continuation != null) {
          if (cursors.length < 96) {
            cursors[el] = continuation;
          } else {
            truncated = true;
          }
        }
      }
      if (attrs.containsKey('data-next-page') ||
          attrs.containsKey('data-infinite-scroll') ||
          desc.contains('infinite-scroll') ||
          desc.contains('load-more')) interactive = true;
      if (!rendered && tag == 'picture') FallbackMedia.picture(el);
      final children = el.children;
      if (children.length > 1) {
        if (!imagesOnly) tracks.observe(el, desc, children);
        final seen = <String>{};
        for (final child in children) {
          final name = child.localName ?? '';
          if (!seen.add(name)) (_repeated[el] ??= {}).add(name);
        }
      }
      for (final child in children.reversed) {
        stack.add((child, depth + 1));
      }
    }
    _repeated.clear();
    topology = CardTopology(_tree.keys, elementLabel);
  }

  Area _area(String tag, String desc, Area parent) {
    // Body classes describe site-wide settings such as no-sidebar or
    // sticky-menu. They do not locate the page inside a navigation rail.
    if (tag == 'body') return Area.unknown;
    if (tag == 'footer') return Area.footer;
    if (_related.hasMatch(desc)) return Area.related;
    if (tag == 'aside' || _aside.hasMatch(desc.replaceAll(_noSidebar, ' '))) {
      return Area.sidebar;
    }
    if (tag == 'nav' ||
        _menu.hasMatch(desc.replaceAll(_navStyle, ' ')) ||
        tag == 'header' && parent == Area.unknown) return Area.menu;
    if (const {Area.menu, Area.sidebar, Area.related, Area.footer}
        .contains(parent)) return parent;
    if (tag == 'main') return Area.main;
    if (tag == 'article') return Area.article;
    if (parent == Area.unknown && _main.hasMatch(desc)) return Area.main;
    return parent;
  }

  bool isFrame(Element el) =>
      el.localName == 'iframe' ||
      rendered && el.attributes.containsKey('data-pf-frame');

  Area area(Element el) => _areas.putIfAbsent(
      el, () => topology.area(el, _tree[el]?.area ?? Area.unknown));
  bool chapterGroup(Element el) => switch (LinkPicker.role(el)) {
        PickerRole.chapters => true,
        PickerRole.pages => false,
        PickerRole.other =>
          _tree[el]?.chapter == true || topology.chapterGroup(el),
      };

  ArticleScope publication(Element el) =>
      _tree[el]?.publication ?? ArticleScope.none;

  bool imagesOnly(Element el) => _tree[el]?.onlyImages ?? false;
  String? marker(Element el) => _tree[el]?.marker;
  Element? card(Element el) =>
      _cards.putIfAbsent(el, () => topology.card(el) ?? _tree[el]?.row);

  Element? anchor(Element element) {
    Element? current = element;
    for (var i = 0; current != null && i < 10; i++, current = current.parent) {
      if (LinkAttributes.gettable(current)) return current;
      if (current != element && _cardTags.contains(current.localName)) break;
    }
    return null;
  }

  /// A compact, class-independent description sits beside semantic tokens.
  /// No sibling ordinal or child count is persisted in a subscription.
  Set<String> describe(Element el) {
    final own = _tree[el]!;
    final result = {
      'area:${area(el).name}',
      ...topology.features(el),
      'tag:${own.tag}',
      if (own.chapter) 'hint:chapter-area',
      if (own.panel || own.slide) 'hint:panel',
      if (own.slide) 'hint:slide',
    };
    final path = <String>[];
    Element? current = el;
    var repeat = false;
    for (var depth = 0;
        current != null && depth < 9;
        depth++, current = current.parent) {
      final region = _tree[current];
      if (region == null || region.tag == 'body') break;
      path.add(region.tag);
      if (depth == 1 || depth == 3 || depth == 6) {
        result.add('tree:${path.join("/")}');
      }
      if (depth <= 4) {
        for (final token in region.classes.take(2)) {
          result.add('${depth == 0 ? "self" : "inside"}:$token');
        }
      }
      if (region.repeat && !repeat) {
        repeat = true;
        result.add('row:${path.take(5).join("/")}');
        final owner = _tree[current.parent];
        if (owner != null) {
          result.add('group:${owner.tag}/${region.tag}');
          for (final token in owner.classes.take(2)) {
            result.add('region:$token');
          }
        }
      }
    }
    if (repeat) result.add('hint:repeat');
    if (el.parent?.localName == 'picture') result.add('hint:responsive');
    return result;
  }
}
