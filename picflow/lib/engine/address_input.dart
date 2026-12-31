import 'addresses.dart';

Uri? subscriptionUrl(String value) {
  var input = value.trim();
  if (input.isEmpty) return null;
  final links = RegExp(r'''https?://[^\s<>"“”《》]+''', caseSensitive: false)
      .allMatches(input);
  if (links.length > 1) return null;
  if (links.isNotEmpty) {
    final match = links.first;
    if (match.start > 0 &&
        !RegExp(r'[\s：:（(【]').hasMatch(input[match.start - 1])) return null;
    input = match[0]!.replaceFirst(RegExp(r'[。；，！？、）】]+$'), '');
  } else {
    if (input.contains('://') || input.contains(RegExp(r'\s'))) return null;
    input = 'https://$input';
  }
  final url = webLocation(input);
  if (url == null ||
      !valid(url) ||
      subscriptionAction(url) ||
      url.host.contains('%') ||
      !url.host.contains('.') && url.host != 'localhost') return null;
  return url;
}

/// Multi-address intake is opt-in at the selection screen. Never extract
/// embedded target URLs from query fields or reinterpret arbitrary words
/// from shared text as new destinations.
class SharedAddresses {
  final List<Uri> items;
  final int skipped, duplicates;
  const SharedAddresses._(this.items, this.skipped, this.duplicates);
  static final _link = RegExp(r'''(?:^|[\s：:（(【<“《])(https?://[^\s<>"“”《》]+)''',
      caseSensitive: false);
  static SharedAddresses? parse(String text) {
    if (text.length > 256 * 1024) return null;
    final hits = _link.allMatches(text);
    var count = 0, skipped = 0, repeated = 0;
    final rows = <String, Uri>{};
    for (final match in hits) {
      count++;
      final raw = match[1]!;
      final url = subscriptionUrl(raw);
      if (url == null || !pageAllowed(url)) {
        skipped++;
        continue;
      }
      final key = pageIdentity(url);
      if (rows.containsKey(key)) {
        repeated++;
      } else {
        rows[key] = url;
      }
    }
    return count < 2 || rows.isEmpty
        ? null
        : SharedAddresses._(List.unmodifiable(rows.values), skipped, repeated);
  }
}
