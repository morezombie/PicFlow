part of 'directory.dart';

/// A section is a location in a document. Only its entry document has a
/// URL. Keep the exact origin and heading, never invent a fragment address
/// or teach a positive example for every unrelated row in a carousel.
class DirectoryRange {
  final String name;
  final Level level;
  final Entry first;
  final int length;
  const DirectoryRange._(this.name, this.level, this.first, this.length);

  static List<DirectoryRange> collect(Source source) {
    final grouped = <(String, String, Kind, Area), List<Occurrence>>{};
    for (final hit in source.nodes) {
      if (hit.heading == null ||
          const {Area.sidebar, Area.menu, Area.footer, Area.related}
              .contains(hit.area) ||
          hit.has('hint:artwork-only') ||
          hit.has('hint:auxiliary') ||
          hit.has('hint:teaser') ||
          hit.has('hint:linked-card') && !hit.has('hint:original')) continue;
      String? heading, origin;
      for (final key in hit.features) {
        if (key.startsWith('heading:')) heading = key;
        if (key.startsWith('origin:')) origin = key;
      }
      if (heading == null || origin == null) continue;
      (grouped[(heading, origin, hit.entry.kind, hit.area)] ??= []).add(hit);
    }
    final results = <DirectoryRange>[];
    for (final row in grouped.entries) {
      final (title, origin, kind, area) = row.key;
      final stage = switch (kind) {
        Kind.album => row.value.every((e) => e.entry.chapter)
            ? Stage.chapters
            : Stage.works,
        Kind.video => Stage.films,
        Kind.image => Stage.pictures
      };
      final selection = SelectionPattern({
        title,
        origin,
        'area:${area.name}'
      }, except: {
        if (kind == Kind.video) 'hint:teaser',
        if (kind == Kind.image) 'hint:artwork-only',
        if (kind == Kind.image &&
            row.value.every((n) => !n.has('hint:linked-card')))
          'hint:linked-card',
      });
      final hits = source.targets.distinct(
          row.value.where((item) => selection.accepts(item.features)));
      final items = const Interpreter().entries(source, stage, hits);
      if (items.isEmpty) continue;
      final level = Level(stage, selection,
          taught: true,
          repeated: items.length > 1,
          template: Template.learn(hits),
          rendered: source.surface == Surface.rendered);
      results.add(DirectoryRange._(
          hits.first.heading!, level, items.first, items.length));
    }
    return List.unmodifiable(results);
  }
}

class DirectorySeed {
  final Source page;
  final Lesson? examples;
  final DirectoryRange? range;
  final _DirectoryCourse? _course;
  int get pages => (_course?.rest.length ?? 0) + 1;
  int get count =>
      (examples?.wanted.length ?? 0) +
      (_course?.rest.fold<int>(0, (n, next) => n + next.lesson.wanted.length) ??
          0);
  DirectorySeed._paged(Lesson head, List<_FollowingSheet> sheets, Stage stage)
      : page = head.page,
        examples = head,
        range = null,
        _course = _DirectoryCourse(head, sheets, stage);
  DirectorySeed.learn(Lesson lesson)
      : _course = null,
        page = lesson.page,
        examples = lesson,
        range = null;
  DirectorySeed.named(this.page, DirectoryRange group)
      : _course = null,
        range = group,
        examples = null;

  Source? snapshot(Uri requested) {
    final course = _course;
    if (course == null) return null;
    for (final sheet in course.rest) {
      if (sheet.requested == requested && sheet.lesson.page.reusable) {
        return sheet.lesson.page;
      }
    }
    return null;
  }

  late final Set<String> selected = {
    if (examples case final head?)
      for (final id in head.wanted) head.page.nodes[id].entry.identity,
    if (_course case final course?)
      for (final item in course.rest)
        for (final id in item.lesson.wanted)
          item.lesson.page.nodes[id].entry.identity,
  };

  Proposal select() {
    final course = _course;
    if (course != null) return course.select();
    final taught = examples;
    if (taught != null) return const Teaching().learn(taught);
    final match = const Induction().propose(page, range!.level);
    if (match.items.isEmpty) throw const FormatException('此分区已变化，请重新打开栏目。');
    return match;
  }
}
