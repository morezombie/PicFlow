import 'package:html/dom.dart';

import 'addresses.dart';
import 'layout.dart';
import 'model.dart';

/// Capture explicit parent references separately from work cards and
/// same-level pagination. Only an explicit choice will follow a reference.
class ParentLinks {
  final Uri here;
  final _items = <String, ParentLink>{};
  final _labels = <Element, bool>{};
  late final _self = sequenceIdentity(here);
  ParentLinks(this.here);

  static final _breadcrumb = RegExp(
      r'(?:bread[-_ ]?crumbs?|(?:^|\s)crumbs(?:\s|$)|面包屑|麵包屑|所在位置|当前位置|パンくず)',
      caseSensitive: false);

  void add(Uri? url, String? title, ParentRelation relation) {
    if (url == null ||
        _items.length >= 128 ||
        !pageAllowed(url, from: here) ||
        !documentLink(url) ||
        clientRoute(url)) return;
    final key = sequenceIdentity(url);
    if (_self == key) return;
    final name = compact(title, limit: 80);
    final old = _items[key];
    if (old != null && old.relation.index <= relation.index) return;
    _items[key] = ParentLink(url, name, relation);
  }

  bool _inPath(Element element) {
    Element? current = element;
    for (var i = 0; i < 7 && current != null; i++) {
      final node = current;
      final found = _labels.putIfAbsent(node, () {
        final attributes = node.attributes;
        final label =
            '${node.id} ${node.className} ${attributes["aria-label"] ?? ""} ${attributes["itemtype"] ?? ""}';
        return label.length < 1024 && _breadcrumb.hasMatch(label);
      });
      if (found) return true;
      if (node.localName == 'body') return false;
      current = node.parent;
    }
    return false;
  }

  /// Return true only for definite hierarchy links. Tags and categories
  /// may still appear as ordinary choices in the directory view.
  bool record(Element el, Uri target, String text) {
    final raw = el.attributes['rel']?.toLowerCase();
    final rel = raw?.split(' ') ?? const <String>[];
    if (rel.contains('up') || rel.contains('collection')) {
      add(target, text, ParentRelation.up);
      return true;
    }
    if (rel.contains('index') || rel.contains('contents')) {
      add(target, text, ParentRelation.contents);
      return true;
    }
    if (_inPath(el)) {
      add(target, text, ParentRelation.breadcrumb);
      return true;
    }
    if (rel.contains('category') || rel.contains('tag')) {
      add(target, text, ParentRelation.category);
    }
    return false;
  }

  List<ParentLink> finish() {
    final all = _items.values.toList(growable: false);
    return [
      for (final type in ParentRelation.values)
        for (final item
            in type == ParentRelation.breadcrumb ? all.reversed : all)
          if (item.relation == type) item
    ];
  }
}
