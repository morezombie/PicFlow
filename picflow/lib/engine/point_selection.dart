import 'addresses.dart';
import 'chapter_order.dart';
import 'content_evidence.dart';
import 'list_search.dart';
import 'location_labels.dart';
import 'model.dart';
import 'plan.dart';
import 'study.dart';
import 'example_rows.dart';
import 'induction.dart';
import 'intent.dart';

/// A tap identifies a destination. Match it across all of its occurrences,
/// including structured galleries which may be longer than the visible DOM.
class PointSelection {
  final StudyPage page;
  final ReadingGoal goal;
  final Map<Kind, List<Occurrence>> rows = {};
  late final Kind initial;
  final _filter = ListSearch<Occurrence>(allWords: true);

  List<Occurrence> search(Kind kind, String text) {
    final source = rows[kind] ?? const <Occurrence>[];
    final query = text.trim();
    if (query.isEmpty) return source;
    // A pasted link selects an existing candidate. It never becomes a request.
    if (query.contains('://')) {
      final url = webLocation(query);
      if (url == null) return const [];
      final key = sequenceIdentity(url);
      final exact =
          source.where((n) => sequenceIdentity(n.entry.url) == key).toList();
      if (exact.isNotEmpty || clientRoute(url)) return exact;
      // Clipboard URLs may escape punctuation left literal in an href.
      // Compare only paths and keep the original href for every request.
      final path = _displayPath(url);
      bool matches(Uri other) {
        return !clientRoute(other) &&
            other.origin == url.origin &&
            other.hasQuery == url.hasQuery &&
            other.query == url.query &&
            _displayPath(other) == path;
      }

      final direct = source.where((n) => matches(n.entry.url)).toList();
      if (direct.isNotEmpty || kind != Kind.image) return direct;
      // A copied srcset or thumbnail URL is evidence for an existing image.
      // Never manufacture a filename or replace the full-size resource.
      return source.where((n) {
        final item = n.entry;
        return matches(item.cover) ||
            item.renditions.choices.any((r) => matches(r.url));
      }).toList();
    }
    return _filter.filter(source, readable(query), page.labels.occurrence);
  }

  static final _escapedPunctuation =
      RegExp(r'%(?:28|29|2C|40)', caseSensitive: false);
  static String _displayPath(Uri url) => url.path
      .replaceAllMapped(_escapedPunctuation, (m) => Uri.decodeComponent(m[0]!));

  static bool secondary(Occurrence n) =>
      n.area == Area.related || n.area == Area.sidebar;

  late final int recommendations =
      rows[Kind.album]?.where(secondary).length ?? 0;
  late final int gifs =
      rows[Kind.image]?.where((n) => n.has('hint:gif')).length ?? 0;

  // Switch tabs only for a pasted URL that identifies one kind unambiguously.
  Kind tabForLink(Kind current, String text) {
    if (!text.contains('://') || search(current, text).isNotEmpty) {
      return current;
    }
    final hits = rows.keys
        .where((k) => k != current && search(k, text).isNotEmpty)
        .toList();
    return hits.length == 1 ? hits.single : current;
  }

  PointSelection(this.page, this.goal, {required bool inside}) {
    final examples = ExampleRows(page.source, Kind.values);
    for (final kind in Kind.values) {
      final all = examples[kind].map((r) => r.primary).toList();
      if (all.isEmpty) continue;
      final priority = <Uri>{};
      if (kind == Kind.album) {
        for (final node in page.source.nodes) {
          if (node.entry.kind == kind &&
              (node.has('hint:cover') || node.entry.chapter)) {
            priority.add(page.source.targets.target(node));
          }
        }
      } else {
        final best = page.groups.where((g) => g.stage.kind == kind).firstOrNull;
        if (best != null) {
          for (final hit in best.result.hits) {
            if (!hit.has('hint:front-cover')) {
              priority.add(page.source.targets.target(hit));
            }
          }
        }
      }
      bool primary(Occurrence n) =>
          priority.contains(page.source.targets.target(n));
      // Put the main list ahead of navigation and sidebars. Do not
      // reorder summaries within the list or hide alternative choices.
      final main = <Uri>{};
      if (kind == Kind.album) {
        final group = page.groups
            .where((g) =>
                g.stage.kind == kind &&
                g.items.length > 2 &&
                g.result.hits.every(
                    (h) => h.area == Area.main || h.area == Area.article))
            .firstOrNull;
        if (group != null) {
          main.addAll(group.result.hits.map(page.source.targets.target));
        }
      }
      bool featured(Occurrence n) =>
          main.isNotEmpty && main.contains(page.source.targets.target(n));
      rows[kind] = [
        if (main.isNotEmpty) ...all.where(featured),
        ...all.where((n) => !featured(n) && primary(n)),
        ...all.where((n) => !featured(n) && !primary(n)),
      ];
    }
    final video = rows.containsKey(Kind.video);
    final photos = rows.containsKey(Kind.image);
    final links = rows.containsKey(Kind.album);
    final body = page.groups.any((g) =>
        g.stage == Stage.pictures &&
        g.items.length > 1 &&
        g.result.hits.any((hit) =>
            !hit.has('hint:linked-card') &&
            (hit.has('section:body') ||
                hit.has('hint:standalone') ||
                hit.has('hint:structured'))));
    final inlineGallery =
        inside && page.groups.any(ContentEvidence.inlineGallery);
    initial = video && (goal == ReadingGoal.films || inside && !body)
        ? Kind.video
        : photos &&
                (goal == ReadingGoal.here ||
                    !links ||
                    (body || inlineGallery) && inside ||
                    body &&
                        page.preferred(goal)?.stage == Stage.pictures &&
                        !page.source.nodes.any((n) =>
                            n.has('hint:cover') && n.entry.kind == Kind.album))
            ? Kind.image
            : links
                ? Kind.album
                : rows.keys.firstOrNull ?? Kind.image;
  }

  // Volume numbers occur in independent photo sets too. Do not split a
  // repeating shelf into a chapter list for the few titles with numbers.
  bool _numberedCards(Proposal group) {
    if (goal == ReadingGoal.comics ||
        group.stage != Stage.chapters ||
        group.items.isEmpty) return false;
    final sample = group.items.take(24);
    return sample.where((e) => !e.needsCover).length * 2 >= sample.length &&
        !sample.any((e) =>
            e.topic == WorkTopic.comics ||
            ChapterNumber.parse(e.label) != null);
  }

  Proposal? match(Occurrence example) {
    final item = example.entry;
    final choices = page.groups.where((g) =>
        g.stage.kind == item.kind && g.items.any((e) => e.url == item.url));
    Proposal? best;
    var score = double.negativeInfinity;
    for (final group in choices) {
      var rank = group.score;
      if (group.branches) {
        // A change of URL shape or a missing title need not split a shelf
        // of identical cards. Prefer the repeating container in that case.
        final terms = group.level.match.require;
        if (terms.contains('hint:card-owner') ||
            terms.contains('hint:chapter') ||
            terms.any((s) => s.startsWith('path:'))) rank -= 9;
        if (group.result.next != null) rank += 4;
        if (terms.contains('hint:chapter') && _numberedCards(group)) rank -= 40;
        if (group.items.length == 1) rank -= 12;
      }
      if (rank > score) {
        best = group;
        score = rank;
      }
    }
    if (best == null) return null;
    if (_numberedCards(best)) {
      return best.directory(page.source, Stage.works);
    }
    return best.withoutCover(page.source, selected: item.url);
  }
}
