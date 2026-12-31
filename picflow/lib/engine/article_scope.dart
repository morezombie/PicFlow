part of 'layout.dart';

/// Article labels are navigation aids local to this response. Never hash
/// a post title into a reusable selector. A nested article owns its own
/// heading, even when its parent is a feed or another discussion post.
class _Article {
  String? title;
  int _weight = 0;
  void label(Element element, int weight) {
    if (weight <= _weight) return;
    final text = elementLabel(element);
    if (text.isEmpty) return;
    title = text;
    _weight = weight;
  }

  MediaSection? _part;
  MediaSection? section(Uri url) {
    final name = title;
    if (name == null) return null;
    return _part ??= MediaSection(name,
        chapter: ReadingLink.inspect(url, name, chapterGroup: false).chapter);
  }
}

class ArticleScope {
  final _Article? _article;
  final bool body, auxiliary;
  const ArticleScope._(this._article, this.body, this.auxiliary);
  static const none = ArticleScope._(null, false, false);

  static final _byline = RegExp(
      r'(?:^|\s)(?:h-card|p-author|u-author|byline|post-author|author-box|author-info|author|avatar|comment-author)(?:$|\s)');
  static final _body = RegExp(
      r'(?:^|\s)(?:e-content|entry-content|post-content|post-body|article-body|article-content|articlebody)(?:$|\s)');
  static final _headline =
      RegExp(r'(?:^|\s)(?:p-name|entry-title|post-title|headline)(?:$|\s)');
  static final _post = RegExp(r'(?:^|\s)(?:h-entry|hentry|article)(?:$|\s)');
  static const _headings = {'h1', 'h2', 'h3', 'h4'};

  /// Called in the existing bounded layout walk. Most descendants can
  /// share the parent's immutable context. Skip excluded areas entirely.
  ArticleScope enter(Element node, String tag, Area area, String desc) {
    if (area == Area.footer || area == Area.related || area == Area.sidebar) {
      return none;
    }
    if (tag == 'form' || node.attributes.containsKey('contenteditable')) {
      return const ArticleScope._(null, false, true);
    }
    if (auxiliary) return this;
    final property = node.attributes['itemprop'];
    final roles = property == null ? desc : '$desc ${property.toLowerCase()}';
    if (roles.isEmpty && tag != 'article') {
      if (!body && _headings.contains(tag)) _article?.label(node, 1);
      return this;
    }
    if (_byline.hasMatch(roles)) return const ArticleScope._(null, false, true);
    final start = tag == 'article' || _post.hasMatch(roles);
    final owner = start ? _Article() : _article;
    final inBody = (!start && body) || _body.hasMatch(roles);
    if (owner != null) {
      if (_headline.hasMatch(roles)) {
        owner.label(node, 2);
      } else if (!inBody && _headings.contains(tag)) {
        owner.label(node, 1);
      }
    }
    if (!start && body == inBody) return this;
    return ArticleScope._(owner, inBody, false);
  }

  MediaSection? section(Uri url) => body ? _article?.section(url) : null;
}
