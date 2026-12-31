part of 'template.dart';

/// A narrow description of an entire published list, independent of HTML
/// classes and data field names. It can only be used at a real next link.
class _ContinuationScope {
  static const _supported = {
    PageForm.document,
    PageForm.fragment,
    PageForm.records,
    PageForm.feed,
  };
  final PageForm initial;
  final ContentRole role;
  final String path, family;
  final String? topic;
  const _ContinuationScope(
      this.initial, this.role, this.path, this.family, this.topic);

  static bool _main(Occurrence row) =>
      (row.area == Area.main || row.area == Area.article) &&
      row.entry.kind == Kind.album &&
      !row.has('hint:auxiliary') &&
      !row.has('hint:column');

  static String? _feature(Occurrence row, String prefix) {
    for (final key in row.features) {
      if (key.startsWith(prefix)) return key;
    }
    return null;
  }

  /// The learned signature must reconstruct the complete sample in source
  /// order. A selected sub-list must never accidentally become a whole site.
  static _ContinuationScope? learn(
      Source source, List<Occurrence> sample, Set<ContentRole> roles) {
    if (!_supported.contains(source.form) ||
        source.truncated ||
        sample.length < 2 ||
        roles.length != 1 ||
        !sample.every(_main)) return null;
    final role = roles.single;
    if (role != ContentRole.work && role != ContentRole.chapter) return null;
    final first = sample.first;
    final path = _feature(first, 'path:');
    final family = _feature(first, 'family:');
    if (path == null ||
        family == null ||
        path.length > 192 ||
        family.length > 48 ||
        path == 'path:' ||
        family == 'family:') return null;
    final topic = _feature(first, 'topic:');
    if (topic != null && topic.length > 40) return null;
    final signature =
        _ContinuationScope(source.form, role, path, family, topic);
    final all = signature.collect(source);
    if (all == null) return null;
    final unique = source.targets.distinct(all);
    if (unique.length != sample.length) return null;
    for (var i = 0; i < unique.length; i++) {
      if (source.targets.target(unique[i]) !=
          source.targets.target(sample[i])) {
        return null;
      }
    }
    return signature;
  }

  /// One unambiguous lane only. Decline a response containing multiple
  /// headings, sibling feeds or differently typed links of the same shape.
  List<Occurrence>? collect(Source source) {
    final hits = <Occurrence>[];
    (Area, String?, String?)? lane;
    for (final row in source.nodes) {
      if (!_main(row) || !row.has(path) || !row.has(family)) continue;
      if (Template._role(row) != role || _feature(row, 'topic:') != topic) {
        return null;
      }
      final channel = (row.area, _feature(row, 'origin:'), row.heading);
      if (channel.$2 == null || lane != null && lane != channel) return null;
      lane = channel;
      hits.add(row);
    }
    return hits.isEmpty ? null : hits;
  }

  List<Occurrence>? transfer(Source source) => source.truncated ||
          !_supported.contains(source.form) ||
          source.form == initial
      ? null
      : collect(source);

  Map<String, Object> toJson() => {
        'from': initial.name,
        'role': role.name,
        'path': path,
        'family': family,
        if (topic != null) 'topic': topic!,
      };

  static _ContinuationScope? decode(Object? value) {
    if (value is! Map) return null;
    final from = PageForm.values.byName(value['from'] as String);
    final role = ContentRole.values.byName(value['role'] as String);
    final path = value['path'] as String;
    final family = value['family'] as String;
    final topic = value['topic'] as String?;
    if (!_supported.contains(from) ||
        role != ContentRole.work && role != ContentRole.chapter ||
        !path.startsWith('path:') ||
        path.length > 192 ||
        !family.startsWith('family:') ||
        family.length > 48 ||
        topic != null && (!topic.startsWith('topic:') || topic.length > 40)) {
      throw const FormatException('后续页范围格式异常。');
    }
    return _ContinuationScope(from, role, path, family, topic);
  }
}
