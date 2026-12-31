import 'package:html/dom.dart';

/// Restrict inactive-slide extraction to publicly declared picture tracks.
/// Never relax visibility for ordinary hidden blocks, form controls,
/// rendered snapshots, nested players or the navigation inside a slide.
class SlideTracks {
  final _slides = <Element>{};
  final _inactive = <Element>{};
  final _clones = <Element>{};
  bool isSlide(Element el) => _slides.contains(el);
  bool inactive(Element el) => _inactive.contains(el);
  bool clone(Element el) => _clones.contains(el);

  static final _track = RegExp(
      r'(?:^|[\s_-])(?:carousel|slideshow|slides|swiper-wrapper|slick-track|splide__list|glide__slides)(?:$|[\s_-])',
      caseSensitive: false);
  static final _slide = RegExp(
      r'(?:^|\s)(?:slide|carousel-item|swiper-slide|slick-slide|splide__slide|glide__slide)(?:$|\s)',
      caseSensitive: false);
  static final _clone = RegExp(
      r'(?:^|\s)(?:slick-cloned|swiper-slide-duplicate|splide__slide--clone|glide__slide--clone|is-clone)(?:$|\s)',
      caseSensitive: false);
  static final _active = RegExp(
      r'(?:^|\s)(?:active|is-active|slick-active|swiper-slide-active)(?:$|\s)',
      caseSensitive: false);
  static final _slideRole =
      RegExp(r'^(?:slide|幻灯片|幻燈片)$', caseSensitive: false);
  static const _tags = {
    'div',
    'li',
    'article',
    'figure',
    'picture',
    'img',
    'section',
    'a'
  };

  void observe(Element parent, String description, List<Element> children) {
    final declared = _track.hasMatch(description) ||
        parent.attributes['aria-roledescription']?.toLowerCase() == 'carousel';
    final members = <Element>[];
    var current = false, named = false;
    for (final child in children) {
      if (!_tags.contains(child.localName)) continue;
      final attrs = child.attributes;
      final classes = attrs['class'] ?? '';
      final role = attrs['aria-roledescription'];
      final explicit = role != null && _slideRole.hasMatch(role);
      if (!explicit && !declared && !classes.contains('slide')) continue;
      if (_clone.hasMatch(classes)) {
        _clones.add(child);
        continue;
      }
      final indexed = attrs.containsKey('data-slide-index') ||
          attrs.containsKey('data-swiper-slide-index') ||
          attrs.containsKey('data-slick-index');
      if (!explicit && !indexed && !_slide.hasMatch(classes)) continue;
      named |= explicit || indexed;
      members.add(child);
      current |= attrs['aria-hidden'] == 'false' ||
          attrs['aria-current'] == 'true' ||
          _active.hasMatch(classes);
    }
    if ((!declared && !named) || members.length < 2) return;
    _slides.addAll(members);
    if (!current) return;
    for (final member in members) {
      final attrs = member.attributes;
      if (attrs['aria-hidden'] == 'true' &&
          !attrs.containsKey('hidden') &&
          attrs['aria-disabled'] != 'true' &&
          attrs['aria-current'] != 'true') _inactive.add(member);
    }
  }
}
