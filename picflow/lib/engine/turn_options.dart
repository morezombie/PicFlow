part of 'execution.dart';

/// Keep only the actual controls belonging to the projected range. Neither
/// the source document nor its node list needs to stay resident. A choice
/// may be used once even when two controls have indistinguishable shapes.
class TurnOptions {
  final PageForm form;
  final Uri page;
  final List<PageLink> links;
  late final _eligible = links
      .where((link) =>
          pageAllowed(link.url, from: page) &&
          documentLink(link.url) &&
          !subscriptionAction(link.url))
      .toSet();
  TurnOptions._(this.page, this.form, this.links);

  static TurnOptions? forPage(Source source, Projection result) {
    if (!result.notes.contains(Advisory.navigation) &&
        !result.notes.contains(Advisory.endUnknown)) return null;
    final controls = const Interpreter().turns(source, result.hits);
    if (controls.isEmpty) return null;
    return TurnOptions._(source.url, source.form, controls);
  }

  bool permits(PageLink link) => _eligible.contains(link);

  Turn? learn(PageLink link) {
    if (!permits(link) ||
        clientRoute(link.url) ||
        !link.features
            .any((key) => key.startsWith('axis:') || key == 'nav:collection')) {
      return null;
    }
    try {
      return _compile(links, link);
    } on FormatException {
      return null;
    }
  }

  static Turn _compile(List<PageLink> links, PageLink link) {
    final keys = link.features.where((k) => k.startsWith('axis:')).toSet();
    for (final key in [
      'nav:collection',
      'nav:cursor',
      'nav:continuous',
      'nav:adjacent',
      'nav:forward',
      'nav:number',
      'nav:rel',
      'nav:container',
      ...link.features
          .where((k) => k.startsWith('family:') || k.startsWith('path:'))
    ]) {
      if (!link.features.contains(key)) continue;
      keys.add(key);
      if (!links.any((other) =>
          other.url != link.url && other.features.containsAll(keys))) {
        return Turn.chosen(SelectionPattern(keys));
      }
    }
    throw const FormatException('这两个链接无法区分，请选择仅看本页');
  }
}
