import 'package:html/dom.dart';

enum PickerRole { pages, chapters, other }

/// A numbered page menu embedded inside a chapter reader may inherit the
/// chapter's CSS. Use the control's own description before ancestor hints.
class LinkPicker {
  static final _pages = RegExp(
      r'page(?:s|no|num|index|select|jump)?|页码|頁碼|选择页|選擇頁|分页|分頁|ページ|페이지',
      caseSensitive: false);
  static final _chapters = RegExp(
      r'chapters?|episodes?|volumes?|章节|章節|话数|話數|巻|第.+[話话]',
      caseSensitive: false);
  static final _kind = Expando<PickerRole>();

  static Element? owner(Element option) {
    if (option.localName != 'option') return null;
    final parent = option.parent;
    final menu = parent?.localName == 'optgroup' ? parent?.parent : parent;
    return menu?.localName == 'select' ? menu : null;
  }

  static String label(Element el) =>
      '${el.id} ${el.className} ${el.attributes["aria-label"] ?? ""} ${el.attributes["title"] ?? ""}';

  static PickerRole role(Element option) {
    final menu = owner(option);
    if (menu == null) return PickerRole.other;
    return _kind[menu] ??= _classify(menu);
  }

  static PickerRole _classify(Element menu) {
    for (final value in [
      menu.attributes['aria-label'],
      menu.attributes['title'],
      label(menu)
    ]) {
      if (value == null || value.isEmpty || value.length > 512) continue;
      final page = _pages.hasMatch(value);
      final chapter = _chapters.hasMatch(value);
      if (page != chapter) return page ? PickerRole.pages : PickerRole.chapters;
    }
    return PickerRole.other;
  }
}

/// Accept declarative targets only. A data attribute on a player or an
/// image is often a media URL; it does not imply navigable content.
class LinkAttributes {
  static final _path = RegExp(
      r'^(?:https://|#!?/|/|\.\.?/|\?[^#\s]+=|[\p{L}\d_-]+/|[\w.-]+\.(?:s?html?|php|asp[x]?)(?:\?|$))',
      caseSensitive: false,
      unicode: true);
  static final _chooser = RegExp(
      r'(?:chapters?|episodes?|volumes?|pages?|reader|jump|sections?|categor(?:y|ies)|章节|章節|目录|目錄|页码|頁碼|选择页|選擇頁|分页|分頁|ページ|페이지|话数|話數|巻|第.+[話话])',
      caseSensitive: false);

  static bool explicitReference(String? value) =>
      value != null && value.length <= 8192 && _path.hasMatch(value.trim());
  static bool chooser(Element el) {
    if (el.localName != 'select' ||
        el.attributes.containsKey('disabled') ||
        el.attributes.containsKey('multiple') ||
        el.attributes.containsKey('form')) return false;
    for (var cur = el.parent; cur != null; cur = cur.parent) {
      if (cur.localName == 'form') return false;
    }
    return _chooser.hasMatch(LinkPicker.label(el));
  }

  static String? _option(Element el) {
    if (el.parent?.localName == 'optgroup' &&
        el.parent!.attributes.containsKey('disabled')) return null;
    for (final key in const ['data-href', 'data-url', 'value']) {
      final value = el.attributes[key];
      if (explicitReference(value)) return value;
    }
    return null;
  }

  static const _next = [
    'data-next-url',
    'data-next-page',
    'data-next-page-url',
    'data-load-more-url',
    'data-next-href'
  ];
  static String? next(Element element) {
    final attrs = element.attributes;
    for (final key in _next) {
      final value = attrs[key];
      if (!explicitReference(value)) continue;
      if (attrs.containsKey('form') ||
          attrs.containsKey('disabled') ||
          attrs['aria-disabled'] == 'true' ||
          (attrs['data-method'] ?? 'get').toLowerCase() != 'get') return null;
      for (var el = element.parent; el != null; el = el.parent) {
        if (el.localName == 'form') return null;
      }
      return value;
    }
    return null;
  }

  static bool gettable(Element el) {
    final tag = el.localName;
    if (tag == 'a' || tag == 'area') return true;
    final attrs = el.attributes;
    if (tag == 'option') return _option(el) != null;
    if (tag == 'button') return next(el) != null;
    if (const {'video', 'img', 'audio', 'source', 'form', 'input', 'iframe'}
        .contains(tag)) return false;
    return attrs.containsKey('data-href') ||
        explicitReference(attrs['data-link']) ||
        (attrs['role'] == 'link' || const {'article', 'li'}.contains(tag)) &&
            explicitReference(attrs['data-url']);
  }

  static Iterable<String?> values(Element el) sync* {
    final attrs = el.attributes;
    if (el.localName == 'option') {
      yield _option(el);
      return;
    }
    if (el.localName == 'button') {
      yield next(el);
      return;
    }
    if (el.localName == 'a' &&
        attrs['data-type'] == 'image' &&
        (attrs.containsKey('data-fancybox') ||
            attrs.containsKey('data-lightbox'))) yield attrs['data-src'];
    if (el.localName == 'a' ||
        el.localName == 'area' ||
        el.localName == 'link') {
      yield attrs['href'];
    }
    if (!gettable(el)) return;
    yield attrs['data-href'];
    if (explicitReference(attrs['data-link'])) yield attrs['data-link'];
    if (explicitReference(attrs['data-url'])) yield attrs['data-url'];
  }
}
