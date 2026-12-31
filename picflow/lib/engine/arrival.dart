import 'addresses.dart';
import 'directory.dart';
import 'intent.dart';
import 'gateway.dart';
import 'model.dart';
import 'scheduling.dart';
import 'study.dart';
import 'transport.dart';
import 'workers.dart';

/// A single admission boundary for pasted, shared and restored links.
/// Inspect only the submitted document. Never sample works until the page
/// is classified, and never follow a changed origin without a visible choice.
class Arrival {
  final Source source;
  final StudyPage? study;
  final DirectoryPage? directory;
  const Arrival._(this.source, {this.study, this.directory});

  bool get sections => directory != null;
  bool get empty => source.nodes.isEmpty && source.sections.isEmpty;

  static bool _directory(Source source) {
    if (source.surface == Surface.direct) return false;
    if (source.nodes.isEmpty) return source.sections.isNotEmpty;
    final headings = <String, int>{};
    var repeatedGroups = 0;
    final uri = source.url;
    var chapters = 0, inline = 0, cards = 0, players = 0;
    for (final node in source.nodes) {
      if (const {Area.sidebar, Area.menu, Area.related, Area.footer}
          .contains(node.area)) continue;
      final name = node.heading;
      if (name != null &&
          !node.entry.chapter &&
          !node.has('hint:linked-card') &&
          !node.has('hint:artwork-only') &&
          !node.has('hint:teaser') &&
          node.entry.section?.chapter != true) {
        final count = (headings[name] ?? 0) + 1;
        headings[name] = count;
        if (count == 2) repeatedGroups++;
      }
      if (node.entry.kind == Kind.album) {
        if (node.has('hint:reader')) return false;
        if (node.entry.chapter) chapters++;
        if (node.has('hint:cover') || node.has('hint:card')) cards++;
      } else if (node.entry.kind == Kind.video) {
        if (!node.has('hint:teaser')) players++;
      } else if (!node.has('hint:linked-card') &&
          !node.has('hint:in-work') &&
          !node.has('hint:artwork-only') &&
          !node.has('schema:thumbnailurl')) {
        inline++;
      }
    }
    if (chapters >= 2) return false;
    if (repeatedGroups >= 2) return true;
    if (source.sections.isEmpty ||
        players > 0 && cards == 0 ||
        inline >= 2 && cards == 0) return false;
    final root = uri.pathSegments.every((s) => s.isEmpty) &&
        uri.queryParameters.keys.every(marketingField);
    if (root) return true;
    if (inline > 0 || players > 0 || chapters > 0) return false;
    // Pure menus, or language landing pages with a menu and mixed works.
    if (cards == 0) return source.sections.length >= 2;
    final roles = source.nodes
        .map((node) => node.entry.topic)
        .whereType<WorkTopic>()
        .toSet();
    return source.sections.length >= 3 &&
        (roles.length >= 2 || source.sections.length > cards);
  }

  static Arrival _project(Source source, bool? sections) {
    if (sections ?? _directory(source)) {
      return Arrival._(source, directory: DirectoryPage.from(source));
    }
    return Arrival._(source, study: StudyPage.infer(source));
  }

  Arrival _timed(Duration? ttl) {
    if (ttl == null) return this;
    final current = source.withExpiry(ttl);
    return Arrival._(current,
        study: study?.withLifetime(current),
        directory: directory?.withLifetime(current));
  }

  static Future<Arrival> open(Uri requested, ReadingGoal goal,
      {required Cancellation cancel,
      ReadSource? reader,
      Future<bool> Function(Uri from, Uri to)? confirm,
      bool? sections,
      Source? previous}) async {
    final mode = sections ?? (goal == ReadingGoal.here ? false : null);
    cancel.check();
    if (previous != null || reader != null) {
      final source = previous ?? await reader!(requested);
      cancel.check();
      if (!pageAllowed(source.url)) throw const FormatException('页面地址不可用');
      if (previous == null &&
          source.url.origin != requested.origin &&
          (confirm == null || !await confirm(requested, source.url))) {
        throw const Abandoned();
      }
      cancel.check();
      return runPageTask(requested, Priority.opened, _ArrivalTask(source, mode),
          label: '准备订阅入口', cancel: cancel);
    }
    var visiting = requested;
    final seen = <String>{sequenceIdentity(requested)};
    CacheHint? chain;
    for (var count = 0; count <= 3; count++) {
      cancel.check();
      try {
        final response = await documents.transform(visiting, _projector(mode),
            cancel: cancel);
        cancel.check();
        final cache = chain == null
            ? response.cache
            : response.cache.restrict(chain, redirected: true);
        return response.value
            ._timed(cache.noStore ? Duration.zero : cache.freshness);
      } on SiteHandoff catch (hop) {
        cancel.check();
        if (count == 3 || !seen.add(sequenceIdentity(hop.target))) {
          throw const FormatException('站点多次跳转，请粘贴最终的网页地址。');
        }
        if (confirm == null) rethrow;
        if (!await confirm(hop.from, hop.target)) throw const Abandoned();
        chain = chain == null
            ? hop.cache
            : hop.cache.restrict(chain, redirected: true);
        visiting = hop.target;
      }
    }
    throw const FormatException('站点跳转次数过多。');
  }

  static Arrival Function(Source) _projector(bool? sections) =>
      (source) => _project(source, sections);
}

class _ArrivalTask implements PageTask<Arrival> {
  final Source source;
  final bool? sections;
  const _ArrivalTask(this.source, this.sections);
  @override
  Arrival execute() => Arrival._project(source, sections);
}
