import 'anchor_target.dart';
import 'players.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' show parseFragment;
import 'addresses.dart';
import 'illustrations.dart';
import 'model.dart';

/// A feed's embedded HTML is scoped to one entry. Parse only its media,
/// never turn related links in a description into a new navigable index.
class FeedBody {
  int _remaining = 1500000;
  int _nodes = 32000;
  bool truncated = false;
  static final _visual = RegExp(r'<(?:img|video)\b', caseSensitive: false);

  Iterable<Entry> extract(
      String html, Uri base, String title, Uri? poster) sync* {
    if (!_visual.hasMatch(html)) return;
    if (_remaining < html.length || _nodes <= 0) {
      truncated = true;
      return;
    }
    _remaining -= html.length;
    Uri? resolve(String? value) {
      final result = resolveWeb(base, value);
      return result != null && pageAllowed(result) ? result : null;
    }

    final doc = parseFragment(html);
    for (final element in doc.querySelectorAll('img,video')) {
      if (--_nodes < 0) {
        truncated = true;
        return;
      }
      Element? link;
      var hidden = false;
      for (Element? node = element; node != null; node = node.parent) {
        if (node.localName == 'a') link ??= node;
        if (node.attributes.containsKey('hidden') ||
            node.attributes['aria-hidden'] == 'true' ||
            node.attributes['rel'] == 'sponsored' ||
            node.localName == 'template') {
          hidden = true;
          break;
        }
      }
      if (hidden) continue;
      if (element.localName == 'img') {
        final art = artwork(element, resolve,
            linked:
                AnchorTarget.classify(link, resolve(link?.attributes['href'])),
            anchor: link);
        if (art == null || art.quality < -40) continue;
        poster ??= art.cover;
        yield Entry(art.full, art.cover, title, Kind.image,
            renditions: art.renditions,
            original: art.full,
            linkedThumbnail: art.linked ? art.cover : null);
      } else {
        final choices = videoSources(element, resolve);
        if (choices.isEmpty) continue;
        final thumbnail = resolve(element.attributes['poster']) ?? poster;
        yield Entry(choices.first.url, thumbnail ?? choices.first.url, title,
            Kind.video,
            streams: choices);
      }
    }
  }
}
