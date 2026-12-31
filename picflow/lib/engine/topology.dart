import 'players.dart';
import 'link_attributes.dart';
import 'package:html/dom.dart';
import 'model.dart';
import 'section_titles.dart';

/// A compact signature of a repeated container, independent of CSS and the
/// number of siblings. Work at the row boundary, not on every descendant.
class _Shape {
  bool link = false, art = false, headline = false, time = false, video = false;
  bool get content => link || art || video;
  String get flags =>
      '${link ? "a" : ""}${art ? "i" : ""}${video ? "v" : ""}${headline ? "h" : ""}${time ? "t" : ""}';
  void add(_Shape other) {
    link = link || other.link;
    art = art || other.art;
    headline = headline || other.headline;
    time = time || other.time;
    video = video || other.video;
  }

  _Shape(Element el) {
    final tag = el.localName;
    link = LinkAttributes.gettable(el);
    art = tag == 'img' ||
        tag == 'picture' ||
        el.attributes.containsKey('data-bg') ||
        (el.attributes['style']?.contains('url(') ?? false);
    video = PlayerHints.declared(el);
    headline = const {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'}.contains(tag) ||
        el.attributes['itemprop'] == 'headline';
    time = tag == 'time' || el.attributes['itemprop'] == 'datePublished';
  }
}

class _Band {
  final String signature;
  final bool repeated;
  final bool isCard;
  const _Band(this.signature, this.repeated, this.isCard);
}

class CardTopology {
  late final SectionTitles _titles;
  SectionTitle? title(Element el) => _titles.find(ancestors(el));
  final _bands = <Element, _Band>{};
  final _sections = <Element, String>{};
  static const _containers = {
    'li',
    'article',
    'figure',
    'tr',
    'div',
    'td',
    'section',
    'p',
    'a',
    'dl',
    'dt',
    'dd'
  };
  static final _related = RegExp(
      r'^(?:you (?:may|might) also like|related(?: posts| works| content| videos)?|recommended|popular posts|猜你喜欢|猜你喜歡|相关推荐|相關推薦|相关作品|更多推荐|热门推荐|相关阅读|相关文章|推荐阅读|其他作品)',
      caseSensitive: false);
  static final _catalogue = RegExp(
      r'^(?:章节(?:目录|列表)?|章節(?:目錄|列表)?|目录|目錄|全話|chapters|episodes|table of contents|volume list)',
      caseSensitive: false);
  static final _latest = RegExp(
      r'^(?:最新(?:作品|更新|发布|文章)|recent posts|new releases|latest(?: posts| updates)?|recently added)',
      caseSensitive: false);
  static final _body = RegExp(
      r'^(?:作品内容|作品內容|正文|图集内容|画廊|相册|gallery|photos|image gallery|photo gallery)$',
      caseSensitive: false);

  /// Collapse each DOM subtree once. A heading contributes a categorical role
  /// only. Never store heading text, a post ID or an absolute XPath in a plan.
  CardTopology(Iterable<Element> elements, String Function(Element) label) {
    final nodes = elements.toList(growable: false);
    _titles = SectionTitles(nodes, label);
    final shapes = <Element, _Shape>{};
    for (final el in nodes.reversed) {
      final shape = _Shape(el);
      final cells = <String, List<Element>>{};
      String? section;
      for (final child in el.children) {
        final part = shapes[child];
        if (part == null) continue;
        shape.add(part);
        final tag = child.localName ?? '';
        if (part.headline &&
            !part.link &&
            const {'h1', 'h2', 'h3', 'h4', 'header'}.contains(tag)) {
          final title = label(child);
          section = _related.hasMatch(title)
              ? 'related'
              : _catalogue.hasMatch(title)
                  ? 'chapters'
                  : _latest.hasMatch(title)
                      ? 'latest'
                      : _body.hasMatch(title)
                          ? 'body'
                          : null;
        } else if (section != null && part.content) {
          _sections[child] = section;
        }
        if (!_containers.contains(tag) || !part.content) continue;
        (cells[tag] ??= []).add(child);
      }
      for (final group in cells.entries) {
        final siblings = group.value;
        final multiple = siblings.length > 1;
        final parent = el.localName ?? '';
        final tag = group.key;
        final shapeCounts = <String, int>{};
        for (final row in siblings) {
          final key = shapes[row]!.flags;
          shapeCounts[key] = (shapeCounts[key] ?? 0) + 1;
        }
        for (final row in siblings) {
          final part = shapes[row]!;
          final flags = part.flags;
          final repeated = multiple && shapeCounts[flags]! >= 2;
          final explicit =
              const {'li', 'tr', 'article', 'figure', 'dd', 'dt'}.contains(tag);
          if (!explicit && !multiple && tag != 'a') continue;
          final container = tag != 'a' &&
              (explicit || repeated) &&
              part.link &&
              (part.art ||
                  part.time ||
                  part.headline ||
                  tag == 'tr' ||
                  tag == 'li');
          _bands[row] = _Band('$parent/$tag/$flags', repeated, container);
        }
      }
      shapes[el] = shape;
      _titles.visit(el, content: shape.content);
    }
    _titles.finish();
  }

  Iterable<Element> ancestors(Element el) sync* {
    Element? cursor = el;
    for (int depth = 0; cursor != null && depth < 12; depth++) {
      if (cursor.localName == 'body') break;
      yield cursor;
      cursor = cursor.parent;
    }
  }

  Element? card(Element el) {
    for (final ancestor in ancestors(el)) {
      if (_bands[ancestor]?.isCard == true) return ancestor;
    }
    return null;
  }

  Area area(Element el, Area fallback) {
    for (final ancestor in ancestors(el)) {
      final role = _sections[ancestor];
      if (role == 'related') return Area.related;
      if (fallback == Area.unknown &&
          (role == 'latest' || role == 'body' || role == 'chapters')) {
        return Area.main;
      }
    }
    return fallback;
  }

  bool chapterGroup(Element el) =>
      ancestors(el).any((ancestor) => _sections[ancestor] == 'chapters');

  Set<String> features(Element el) {
    final result = <String>{};
    bool hasRow = false;
    for (final ancestor in ancestors(el)) {
      final section = _sections[ancestor];
      if (section != null) {
        result.add('section:$section');
      }
      final item = ancestor.attributes['itemprop']?.toLowerCase();
      if (const {
        'articlebody',
        'image',
        'thumbnailurl',
        'video',
        'itemlistelement',
        'associatedmedia',
        'contenturl',
        'headline'
      }.contains(item)) {
        result.add('schema:$item');
      }
      final band = _bands[ancestor];
      if (band == null) continue;
      if (!hasRow && band.repeated) {
        result.add('band:${band.signature}');
        hasRow = true;
      }
      if (band.isCard && !result.any((s) => s.startsWith('card:'))) {
        result.add('card:${band.signature}');
        if (band.repeated) result.add('hint:card');
      }
    }
    return result;
  }
}
