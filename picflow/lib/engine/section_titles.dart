import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:html/dom.dart';

/// A section can move relative to its siblings without changing its identity.
/// Keep its visible label in the current document only. The matching key
/// persists only when a chosen range actually depends on that distinction.
class SectionTitle {
  final String caption;
  final String token;
  SectionTitle._(this.caption, String name)
      : token = 'heading:${sha256.convert(utf8.encode(name))}';
  static SectionTitle? named(String value) {
    final caption = clean(value);
    return caption == null
        ? null
        : SectionTitle._(caption, caption.toLowerCase());
  }

  static final _count =
      RegExp(r'\s*[(（\[【]\s*\d+\s*(?:项|条|件|部|张)?\s*[)）\]】]\s*$');
  static final _spaces = RegExp(r'\s+');
  static final _noise =
      RegExp(r'[@\\/:?=#\u0000-\u001f]|\d{4,}|https?', caseSensitive: false);
  static final _letters = RegExp(r'\p{L}', unicode: true);
  static String? clean(String value) {
    if (value.length > 70) return null;
    final text = value.replaceFirst(_count, '').replaceAll(_spaces, ' ').trim();
    if (text.isEmpty ||
        text.length > 36 ||
        _noise.hasMatch(text) ||
        !_letters.hasMatch(text)) return null;
    return text;
  }
}

class _Group {
  final String caption;
  final Element heading;
  final List<Element> roots = [];
  int rows = 0;
  _Group(this.caption, this.heading);
}

/// Distinguish repeated rails, not individual work names. Associate captions
/// with a following set of cards or an explicitly labelled group, never use
/// a card's own title as a filter. Ignore ambiguous duplicate captions.
class SectionTitles {
  final _groups = <Element, _Group>{};
  final _named = <Element, SectionTitle>{};
  final _counts = <Element, int>{};
  final _ids = <String, Element?>{};
  final String Function(Element) label;
  SectionTitles(List<Element> tree, this.label) {
    if (!tree.any((el) => el.attributes.containsKey('aria-labelledby'))) return;
    for (final el in tree) {
      if (el.id.isEmpty || el.id.length > 128) continue;
      _ids[el.id] = _ids.containsKey(el.id) ? null : el;
    }
  }

  static const _heading = {'h2', 'h3', 'h4', 'header', 'legend'};
  static const _group = {'section', 'main', 'fieldset', 'ul', 'ol', 'div'};
  static const _role = {'tabpanel', 'region', 'feed', 'group', 'list'};
  static const _omit = {
    'figure',
    'article',
    'li',
    'tr',
    'td',
    'a',
    'nav',
    'aside',
    'footer'
  };
  static const _items = {'li', 'article', 'tr', 'figure', 'a', 'video', 'img'};
  void visit(Element container, {required bool content}) {
    if (!content) return;
    int count = 0;
    for (final child in container.children) {
      count += _counts[child] ?? 0;
      if (count >= 2) break;
    }
    if (count == 0 && _items.contains(container.localName)) count = 1;
    _counts[container] = count;
    if (count < 2 ||
        _groups.length >= 64 ||
        _omit.contains(container.localName)) return;
    final role = container.attributes['role'];
    if (!_group.contains(container.localName) && !_role.contains(role)) return;
    final explicit = container.attributes['aria-labelledby'];
    final ref = explicit == null ? null : _ids[explicit];
    final name = SectionTitle.clean(
        ref == null ? container.attributes['aria-label'] ?? '' : label(ref));
    if (name != null) {
      final block = _Group(name, container)
        ..roots.add(container)
        ..rows = count;
      _groups[container] = block;
    }
    _Group? current;
    for (final child in container.children) {
      if (_heading.contains(child.localName) ||
          child.attributes['role'] == 'heading') {
        current = null;
        if (child.attributes.containsKey('hidden') ||
            child.attributes['aria-hidden'] == 'true' ||
            (_counts[child] ?? 0) > 1) continue;
        final caption = SectionTitle.clean(label(child));
        if (caption != null) current = _Group(caption, child);
        continue;
      }
      final rows = _counts[child] ?? 0;
      if (current == null || rows == 0) continue;
      current.rows += rows;
      current.roots.add(child);
      if (current.rows >= 2) {
        _groups[current.heading] = current;
        if (_groups.length >= 64) break;
      }
    }
  }

  void finish() {
    _counts.clear();
    _ids.clear();
    final choices = <String, _Group?>{};
    for (final item in _groups.values) {
      final name = item.caption.toLowerCase();
      choices[name] = choices.containsKey(name) ? null : item;
    }
    for (final entry in choices.entries) {
      final block = entry.value;
      if (block == null) continue;
      final title = SectionTitle._(block.caption, entry.key);
      for (final root in block.roots) {
        _named[root] = title;
      }
    }
    _groups.clear();
  }

  SectionTitle? find(Iterable<Element> ancestors) {
    if (_named.isEmpty) return null;
    for (final el in ancestors) {
      final title = _named[el];
      if (title != null) return title;
    }
    return null;
  }
}
