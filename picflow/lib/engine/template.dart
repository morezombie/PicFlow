import 'model.dart';

part 'continuation_scope.dart';

/// A description of the role of a selected range. Does not store an item count,
/// any media identifier, or a post title. Evidence survives a CSS rename.
enum ContentRole {
  original,
  card,
  poster,
  chapter,
  directory,
  work,
  media,
  preview,
  reader,
  player
}

enum TemplateFit { consistent, uncertain, conflicting }

class Template {
  final Set<ContentRole> roles;
  final Set<String> cues;
  final _ContinuationScope? _continuation;

  List<Occurrence>? equivalentList(Source page) =>
      _continuation?.transfer(page);
  bool get transferable => _continuation != null;
  const Template.empty()
      : roles = const {},
        cues = const {},
        _continuation = null;
  Template._(Iterable<ContentRole> roles, Iterable<String> cues,
      [this._continuation])
      : roles = Set.unmodifiable(roles),
        cues = Set.unmodifiable(cues);
  bool get empty => roles.isEmpty;

  static ContentRole _role(Occurrence hit) {
    if (hit.entry.kind == Kind.video) {
      return hit.has('hint:teaser') ? ContentRole.preview : ContentRole.media;
    }
    if (hit.entry.kind == Kind.album) {
      if (hit.has('hint:chapter')) return ContentRole.chapter;
      if (hit.has('hint:frame')) return ContentRole.player;
      if (hit.has('hint:reader')) return ContentRole.reader;
      return hit.has('hint:section') ? ContentRole.directory : ContentRole.work;
    }
    if (hit.has('hint:original')) return ContentRole.original;
    if (hit.has('hint:linked-card') || hit.has('hint:in-work')) {
      return ContentRole.card;
    }
    if (hit.has('hint:artwork-only') || hit.has('schema:thumbnailurl')) {
      return ContentRole.poster;
    }
    return ContentRole.original;
  }

  static bool _cue(String term) =>
      term.startsWith('topic:') ||
      term.startsWith('section:') ||
      term.startsWith('schema:') ||
      term.startsWith('card:') ||
      term.startsWith('group:') ||
      term.startsWith('row:') ||
      term.startsWith('family:') ||
      term.startsWith('path:') ||
      const {
        'hint:teaser',
        'hint:frame',
        'hint:original',
        'hint:chapter',
        'hint:reader',
        'hint:slide',
        'hint:panel',
        'hint:large',
        'hint:standalone',
        'hint:cover',
        'hint:structured',
        'hint:figure'
      }.contains(term);

  factory Template.learn(List<Occurrence> sample, {Source? source}) {
    if (sample.isEmpty) return const Template.empty();
    final roles = sample.map(_role).toSet();
    final shared = sample.first.features.where(_cue).toSet();
    for (final item in sample.skip(1)) {
      shared.removeWhere((key) => !item.has(key));
      if (shared.isEmpty) break;
    }
    final tags = shared.toList()..sort();
    return Template._(
        roles,
        tags.take(16),
        source == null
            ? null
            : _ContinuationScope.learn(source, sample, roles));
  }

  /// Enforce the observed role before merging duplicate targets. A teaser
  /// with a better title must not win over an actual video at the same URL.
  ScopeMatch project(Iterable<Occurrence> rows, TargetIndex targets) {
    var accepted = 0, rejected = 0;
    Map<ContentRole, int>? excluded;
    final hits = targets.distinct(rows.where((row) {
      final role = _role(row);
      if (empty || roles.contains(role)) {
        accepted++;
        return true;
      }
      (excluded ??= {}).update(role, (n) => n + 1, ifAbsent: () => 1);
      rejected++;
      return false;
    }));
    final fit = rejected == 0
        ? assess(hits)
        : hits.isEmpty
            ? TemplateFit.conflicting
            : rejected * 3 > accepted
                ? TemplateFit.uncertain
                : assess(hits);
    return ScopeMatch(hits, fit, accepted - hits.length, excluded ?? const {});
  }

  TemplateFit assess(List<Occurrence> hits) {
    if (empty || hits.isEmpty) return TemplateFit.consistent;
    var aligned = 0, corroborated = 0;
    for (final hit in hits) {
      if (!roles.contains(_role(hit))) continue;
      aligned++;
      if (cues.isEmpty || cues.any(hit.has)) corroborated++;
    }
    if (aligned == 0) return TemplateFit.conflicting;
    if (aligned * 4 < hits.length * 3 || corroborated * 2 < hits.length) {
      return TemplateFit.uncertain;
    }
    return TemplateFit.consistent;
  }

  Map<String, Object> toJson() => {
        'roles': roles.map((r) => r.name).toList()..sort(),
        if (_continuation != null) 'continuation': _continuation.toJson(),
        if (cues.isNotEmpty) 'cues': cues.toList()
      };
  factory Template.decode(Object? data) {
    if (data == null) return const Template.empty();
    if (data is! Map) throw const FormatException('订阅范围格式异常');
    final roles = List<String>.from(data['roles'] as List);
    final tags = List<String>.from(data['cues'] as List? ?? const []);
    if (roles.length > ContentRole.values.length ||
        tags.length > 16 ||
        tags.any((item) => item.length > 192 || !_cue(item))) {
      throw const FormatException('请重新选择正文范围。');
    }
    return Template._(roles.map(ContentRole.values.byName), tags,
        _ContinuationScope.decode(data['continuation']));
  }
}

class ScopeMatch {
  final List<Occurrence> hits;
  final TemplateFit fit;
  final int repeated;
  final Map<ContentRole, int> excluded;
  bool get omitted => excluded.isNotEmpty;
  const ScopeMatch(this.hits, this.fit, this.repeated, this.excluded);
}
