import 'package:html/dom.dart';
import 'media_fields.dart';
import 'image_set.dart';

typedef PictureOption = ({String value, int width, bool declared});

/// A media query can switch to another crop. Compare widths only inside a
/// single family. When a rendered snapshot has a currentSrc, honour the
/// browser's concrete choice rather than guessing a viewport in the worker.
class PictureFamily {
  final List<PictureOption> choices;
  final bool useDefault;
  const PictureFamily._(this.choices, this.useDefault);
  static const _keys = ['srcset', 'data-srcset', 'data-lazy-srcset'];
  static final _spaces = RegExp(r'\s+');
  static Iterable<PictureOption> options(Element el, int width) sync* {
    for (final key in _keys) {
      final raw = el.attributes[key];
      if (raw == null) continue;
      yield* ImageSet.parse(raw, layoutWidth: width);
    }
  }

  static PictureFamily select(Element image, Resolver resolve, int width,
      {required bool fallback}) {
    final current = resolve(image.attributes['data-pf-current']);
    final families = <String, List<PictureOption>>{};
    final selected = <String>{};
    var budget = 1024;
    void collect(String name, Element source) {
      final layoutWidth = dimension(source.attributes['width']);
      for (final option
          in options(source, layoutWidth > 0 ? layoutWidth : width)) {
        if (--budget < 0) break;
        (families[name] ??= []).add(option);
        if (current != null && resolve(option.value) == current) {
          selected.add(name);
        }
      }
    }

    collect('', image);
    for (final el in image.parent!.children) {
      if (identical(el, image) || budget <= 0) break;
      if (el.localName != 'source') continue;
      final type = mediaType(el.attributes['type']);
      if (type != null && !imageMime(type)) continue;
      final raw = el.attributes['media']?.trim().toLowerCase() ?? '';
      if (raw.length > 512 || raw == 'print' || raw.startsWith('print and')) {
        continue;
      }
      final family =
          raw == 'all' || raw == 'screen' ? '' : raw.replaceAll(_spaces, ' ');
      collect(family, el);
    }
    String? family;
    if (selected.length == 1) {
      family = selected.single;
    } else if (current != null &&
        selected.isEmpty &&
        current != resolve(image.attributes['src'])) {
      return const PictureFamily._([], false);
    } else if (families.containsKey('') || fallback || current != null) {
      family = '';
    } else {
      family = families.keys.firstOrNull;
    }
    return PictureFamily._(
        families[family] ?? const [], family == null || family.isEmpty);
  }
}
