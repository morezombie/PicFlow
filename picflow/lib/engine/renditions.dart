import 'addresses.dart';

/// A declared rendition, never a URL derived by manipulating another asset.
class Rendition {
  final Uri url;
  final int width;
  final bool original;

  /// Only a pixel width published for this particular encoding is evidence
  /// about fidelity. Layout boxes and density multipliers are estimates.
  final bool declared;
  const Rendition(this.url, this.width,
      {this.original = false, this.declared = false});
  Map<String, Object> toJson() => {
        'url': '$url',
        'width': width,
        if (original) 'original': true,
        if (declared) 'declared': true
      };
  static Rendition? decode(Object? value) {
    if (value is! Map || value['url'] is! String || value['width'] is! int) {
      return null;
    }
    final uri = Uri.tryParse(value['url'] as String);
    final width = value['width'] as int;
    if (uri == null || !pageAllowed(uri) || width < 1 || width > 100000) {
      return null;
    }
    return Rendition(uri, width,
        original: value['original'] == true,
        declared: value['declared'] == true);
  }
}

class Renditions {
  final List<Rendition> choices;
  final double? ratio;
  const Renditions.empty()
      : choices = const [],
        ratio = null;
  Renditions(Iterable<Rendition> options, {this.ratio})
      : choices = List.unmodifiable(options);

  /// Keep a bounded sample per asset. A long list of near-identical
  /// thumbnails must not crowd out the original or the larger screen sizes.
  factory Renditions.published(Iterable<Rendition> variants,
      {required Uri full, Uri? cover, double? ratio}) {
    final rows = <Uri, Rendition>{};
    for (final option in variants) {
      final prior = rows[option.url];
      if (prior != null &&
          (prior.declared != option.declared
              ? prior.declared
              : prior.width >= option.width)) continue;
      rows[option.url] = option.original == (option.url == full)
          ? option
          : Rendition(option.url, option.width,
              declared: option.declared, original: option.url == full);
    }
    if (rows.isEmpty && ratio == null) return const Renditions.empty();
    if (rows.length <= 16) return Renditions(rows.values, ratio: ratio);
    final sorted = rows.values.toList()
      ..sort((a, b) {
        final byWidth = a.width.compareTo(b.width);
        if (byWidth != 0) return byWidth;
        if (a.declared != b.declared) return a.declared ? -1 : 1;
        return a.url.toString().compareTo(b.url.toString());
      });
    final chosen = <Rendition>{
      if (rows[full] case final original?) original,
      if (rows[cover] case final grid?) grid,
      sorted.first,
      sorted.last,
    };
    var index = 0;
    for (final pixels in const [
      160,
      240,
      320,
      480,
      640,
      800,
      960,
      1200,
      1440,
      1920,
      2560,
      3840
    ]) {
      while (index < sorted.length && sorted[index].width < pixels) {
        index++;
      }
      if (index == sorted.length) break;
      chosen.add(sorted[index]);
    }
    // Fill spare slots with alternate encodings, using publication order.
    for (final option in rows.values) {
      if (chosen.length == 16) break;
      chosen.add(option);
    }
    return Renditions(chosen, ratio: ratio);
  }

  int declaredWidth(Uri uri) {
    for (final choice in choices) {
      if (choice.url == uri && choice.declared) return choice.width;
    }
    return 0;
  }

  /// An alternative encoding may be just as large as the missing original.
  /// Never credit a fallback on the strength of a guessed size alone.
  bool reduced(Uri primary, Uri current, int decodedWidth) {
    final expected = declaredWidth(primary);
    if (primary == current) {
      return expected > 0 && decodedWidth > 0 && decodedWidth * 2 < expected;
    }
    return expected == 0 ||
        declaredWidth(current) < expected ||
        decodedWidth < expected;
  }

  static int coverWidth(int physicalWidth, int physicalHeight, double? aspect) {
    final fill = aspect == null || !aspect.isFinite || aspect <= 0
        ? physicalWidth
        : (physicalHeight * aspect).ceil();
    return (physicalWidth > fill ? physicalWidth : fill)
        .clamp(160, 1440)
        .toInt();
  }

  /// Choose the narrowest source that can fill the actual physical tile.
  /// For contain/reader mode callers use the published original instead.
  Uri choose(Uri fallback, int physicalWidth, int physicalHeight) {
    if (choices.isEmpty) return fallback;
    final need = coverWidth(physicalWidth, physicalHeight, ratio);
    Rendition? sufficient, largest;
    for (final source in choices) {
      if (largest == null || source.width > largest.width) largest = source;
      if (source.width < need) continue;
      if (sufficient == null ||
          source.width < sufficient.width ||
          source.width == sufficient.width &&
              !source.original &&
              sufficient.original) {
        sufficient = source;
      }
    }
    return sufficient?.url ?? largest?.url ?? fallback;
  }

  /// Limit automatic retries to other declared encodings of this image.
  /// Large variants have priority in the reader; cards prefer a close fit.
  List<Uri> alternatives(Uri selected,
      {required bool thumb, required int width, Uri? fallback}) {
    final choices = this.choices.where((e) => e.url != selected).toList();
    int distance(Rendition item) {
      if (!thumb) return -item.width;
      final gap = item.width - width;
      return gap < 0 ? -gap * 4 : gap;
    }

    choices.sort((a, b) {
      final delta = distance(a).compareTo(distance(b));
      if (delta != 0) return delta;
      if (a.declared != b.declared) return a.declared ? -1 : 1;
      if (a.url == b.url) return 0;
      if (a.url == fallback) return -1;
      return b.url == fallback ? 1 : 0;
    });
    final result = <Uri>{
      for (final item in choices) item.url,
      if (fallback != null) fallback,
    }..remove(selected);
    final valid = result.where(pageAllowed).toList();
    if (valid.length <= 2) return valid;
    final format = _encoding(selected);
    final known = format == null
        ? null
        : valid.where((url) {
            final next = _encoding(url);
            return next != null && next != format;
          }).firstOrNull;
    return [
      valid.first,
      known != null && known != valid.first ? known : valid[1]
    ];
  }

  static final _extension =
      RegExp(r'\.(jpe?g|avif|webp|png|gif|heic)$', caseSensitive: false);
  static String? _encoding(Uri url) {
    final suffix = _extension.firstMatch(url.path)?[1]?.toLowerCase();
    return suffix == 'jpeg' ? 'jpg' : suffix;
  }

  Uri? sharper(Uri current, int decodedWidth, int targetWidth) {
    if (decodedWidth >= targetWidth * .70 || decodedWidth <= 0) return null;
    final candidates = choices
        .where((v) => v.url != current && v.width > decodedWidth * 1.4)
        .toList()
      ..sort((a, b) => a.width.compareTo(b.width));
    if (candidates.isEmpty) return null;
    return candidates
        .firstWhere((v) => v.width >= targetWidth,
            orElse: () => candidates.last)
        .url;
  }

  Map<String, Object> toJson() => {
        'choices': choices.map((e) => e.toJson()).toList(),
        if (ratio != null) 'ratio': ratio!
      };
  static Renditions decode(Object? data) {
    if (data is! Map || data['choices'] is! List) {
      return const Renditions.empty();
    }
    final ratio = data['ratio'];
    return Renditions(
        (data['choices'] as List)
            .take(16)
            .map(Rendition.decode)
            .whereType<Rendition>(),
        ratio:
            ratio is num && ratio > 0 && ratio < 100 ? ratio.toDouble() : null);
  }
}
