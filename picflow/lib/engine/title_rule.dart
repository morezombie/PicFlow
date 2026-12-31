/// An explicit reader preference. Literal substrings only, no regex or URL
/// fields. Apply after structural selection so empty results cannot be
/// mistaken for template drift or change which pager the document uses.
class TitleRule {
  final List<String> include, exclude;
  const TitleRule.none()
      : include = const [],
        exclude = const [];
  const TitleRule._(this.include, this.exclude);
  bool get empty => include.isEmpty && exclude.isEmpty;

  static final _separator = RegExp(r'[,，、\n]+');
  static final _spaces = RegExp(r'\s+');
  static String _key(String s) =>
      s.trim().toLowerCase().replaceAll(_spaces, ' ');
  static List<String> _terms(Iterable<String> values) {
    final distinct = <String>{};
    for (final value in values) {
      final term = _key(value);
      if (term.isEmpty) continue;
      if (term.runes.length > 48 || term.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
        throw const FormatException('每个关键词最多 48 个字，请用逗号隔开。');
      }
      distinct.add(term);
      if (distinct.length > 12) throw const FormatException('每组最多 12 个关键词。');
    }
    return List.unmodifiable(distinct);
  }

  factory TitleRule.parse(String wanted, String hidden) {
    final include = _terms(wanted.split(_separator));
    final exclude = _terms(hidden.split(_separator));
    if (include.isNotEmpty &&
        include.every((term) => exclude.any(term.contains))) {
      throw const FormatException('想看的关键词都被排除了，请修改条件。');
    }
    return TitleRule._(include, exclude);
  }
  bool accepts(String label) {
    if (empty) return true;
    final key = _key(label);
    return (include.isEmpty || include.any(key.contains)) &&
        !exclude.any(key.contains);
  }

  Map<String, Object> toJson() => {'include': include, 'exclude': exclude};
  factory TitleRule.decode(Object? raw) {
    if (raw == null) return const TitleRule.none();
    if (raw is! Map) throw const FormatException('标题关键词格式错误。');
    String field(String key) => List<String>.from(raw[key] as List).join(',');
    return TitleRule.parse(field('include'), field('exclude'));
  }
}
