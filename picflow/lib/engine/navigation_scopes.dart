import 'package:html/dom.dart';
import 'model.dart';

/// Match a DOM control to its actual contents while both are still in
/// memory. IDs, selector text and DOM objects never enter a saved rule.
class NavigationScopes {
  final Iterable<Element> tree;
  final _items = <Element>[];
  final _roots = <Element>{};
  final _implicit = <Element, Element?>{};
  late final _lookup = _indexIds();
  NavigationScopes(this.tree);

  void record(Element item) => _items.add(item);
  Element bind(Element root) {
    _roots.add(root);
    return root;
  }

  Map<String, Element?> _indexIds() {
    final result = <String, Element?>{};
    for (final el in tree) {
      final id = el.id;
      if (id.isEmpty || id.length > 128) continue;
      result[id] = result.containsKey(id) ? null : el;
    }
    return result;
  }

  Element? _region(Element el) {
    if (el.localName == 'section' ||
        el.localName == 'main' ||
        const {'tabpanel', 'feed', 'region', 'listbox'}
            .contains(el.attributes['role'])) return el;
    final parent = el.parent;
    if (parent == null || parent.localName == 'body') return null;
    return _implicit.putIfAbsent(parent, () => _region(parent));
  }

  ({Element? root, bool declared})? owner(Element control) {
    if (control.localName == 'link') return (root: null, declared: false);
    Element? cursor = control;
    for (var i = 0; i < 5 && cursor != null; i++, cursor = cursor.parent) {
      final attrs = cursor.attributes;
      final id = attrs['aria-controls']?.trim();
      final target = attrs['data-target'] ?? attrs['data-controls'];
      final name = id ??
          (target != null && target.startsWith('#')
              ? target.substring(1)
              : null);
      if (name != null) {
        final explicit = _lookup[name];
        // An unresolved or duplicate ID cannot authorize a turn in the
        // surrounding landmark or in a different tab.
        if (explicit == null) return null;
        return (root: bind(explicit), declared: true);
      }
      if (cursor.localName == 'section' || cursor.localName == 'main') break;
    }
    final root = _region(control);
    if (root != null) _roots.add(root);
    return (root: root, declared: false);
  }

  /// Layout visits targets in preorder. Each enclosing block therefore owns
  /// one contiguous half-open interval, also when two lists share a URL.
  Map<Element, PageRange> finish() {
    final result = <Element, PageRange>{};
    if (_roots.isEmpty) return result;
    final starts = <Element, int>{}, ends = <Element, int>{};
    for (var id = 0; id < _items.length; id++) {
      for (Element? el = _items[id]; el != null; el = el.parent) {
        if (!_roots.contains(el)) continue;
        starts[el] ??= id;
        ends[el] = id + 1;
      }
    }
    for (final root in starts.keys) {
      result[root] = PageRange(starts[root]!, ends[root]!);
    }
    return result;
  }
}
