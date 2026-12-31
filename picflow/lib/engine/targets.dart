part of 'model.dart';

/// Link identity and occurrence identity have different jobs. Learn location
/// from the original node, but compare selected targets after grouping known
/// variants. No alias can create a new entry, URL, or DOM match.
class TargetIndex {
  final _keys = <(Kind, Uri), Uri>{};

  TargetIndex(List<Occurrence> nodes,
      {Set<Kind>? kinds, void Function(Occurrence)? onOccurrence}) {
    final first = <(Kind, String), Uri>{};
    final editions = <(Kind, Uri), Uri>{};
    final shared = <(Kind, Uri)>{};
    var alternatives = false;
    for (final node in nodes) {
      final item = node.entry;
      if (kinds != null && !kinds.contains(item.kind)) continue;
      onOccurrence?.call(node);
      alternatives |= item.kind == Kind.image &&
              (item.renditions.choices.isNotEmpty ||
                  item.linkedThumbnail != null) ||
          item.kind == Kind.video && item.streams.length > 1 ||
          item.kind == Kind.video &&
              item.streams.isNotEmpty &&
              item.streams.first.url != item.url;
      final key = (item.kind, item.url);
      if (_keys.containsKey(key)) continue;
      // Bare assets can keep their original URI. Only addresses which can
      // differ from their comparison key need a string-index entry.
      final simple = !item.url.hasQuery &&
          !item.url.hasFragment &&
          item.url.path.isNotEmpty;
      if (simple) {
        _keys[key] = item.url;
      } else {
        _keys[key] =
            first.putIfAbsent((item.kind, item.identity), () => item.url);
      }
    }
    // A tracked link may appear before or after its bare counterpart.
    // Prefer the published bare URI in either order, without manufacturing
    // an address or using an identity key for transport.
    if (first.isNotEmpty) {
      final bare = <(Kind, Uri), Uri>{};
      for (final group in first.entries) {
        final ref = group.key;
        if (ref.$2.contains('?') || ref.$2.contains('#')) continue;
        final clean = Uri.tryParse(ref.$2);
        if (clean == null ||
            group.value == clean ||
            !_keys.containsKey((ref.$1, clean))) continue;
        bare[(ref.$1, group.value)] = clean;
      }
      if (bare.isNotEmpty) {
        _keys.updateAll((key, value) => bare[(key.$1, value)] ?? value);
      }
    }
    if (!alternatives) return;

    void link(Entry item, Uri asset) {
      final candidate = _keys[(item.kind, asset)];
      if (candidate == null) return;
      final owner = _keys[(item.kind, item.url)]!;
      if (owner == candidate) return;
      final key = (item.kind, candidate);
      if (editions.putIfAbsent(key, () => owner) != owner) shared.add(key);
    }

    for (final node in nodes) {
      final item = node.entry;
      if (kinds != null && !kinds.contains(item.kind)) continue;
      if (item.kind == Kind.image) {
        // A cover or poster alone is not a rendition declaration. Different
        // works can legitimately publish the same cover and different files.
        for (final option in item.renditions.choices) {
          if (!option.original) link(item, option.url);
        }
        final thumb = item.linkedThumbnail;
        if (thumb != null) link(item, thumb);
      } else if (item.kind == Kind.video) {
        for (final stream in item.streams) {
          link(item, stream.url);
        }
      }
    }
    if (editions.isEmpty) return;
    _keys.updateAll((key, value) {
      final ref = (key.$1, value);
      final owner = editions[ref];
      if (owner == null ||
          shared.contains(ref) ||
          editions.containsKey((key.$1, owner))) return value;
      return owner;
    });
  }

  Uri of(Entry entry) => _keys[(entry.kind, entry.url)] ?? entry.url;
  Uri target(Occurrence hit) => of(hit.entry);

  List<Occurrence> distinct(Iterable<Occurrence> hits) {
    final selected = <Uri, Occurrence>{};
    for (final hit in hits) {
      final key = target(hit);
      final old = selected[key];
      if (old == null || _prefer(hit, old, key)) selected[key] = hit;
    }
    return selected.values.toList(growable: false);
  }

  bool _prefer(Occurrence next, Occurrence old, Uri key) {
    final a = next.entry, b = old.entry;
    if (a.url != b.url && a.kind != Kind.album) {
      if (a.url == key &&
          (a.renditions.choices.isNotEmpty || a.streams.isNotEmpty)) {
        return true;
      }
      if (b.url == key &&
          (b.renditions.choices.isNotEmpty || b.streams.isNotEmpty)) {
        return false;
      }
    }
    if (next.quality != old.quality) return next.quality > old.quality;
    if (a.needsCover != b.needsCover) return !a.needsCover;
    return a.label.length > b.label.length;
  }
}
