import 'pages.dart';
import 'parser.dart';

/// A temporary asset address can rotate while the publisher's page stays
/// fixed. Only re-read the original page, using the selected route and item.
/// Never generate signatures or substitute the first unrelated media item.
class MediaOrigin {
  final Uri page;
  final ReadPlan plan;
  final Entry item;
  const MediaOrigin(this.page, this.plan, this.item);

  bool get renewable =>
      plan.terminal &&
      plan.current.stage.kind == item.kind &&
      !directVideo(page) &&
      !directPicture(page) &&
      pageAllowed(page) &&
      !plan.needsVisiblePage &&
      page != item.url;

  Future<Entry> renew(Cancellation cancel) async {
    if (!renewable) throw const FormatException('需要从原网页重新选取');
    final result = await pages.load((url: page, plan: plan.turnPage),
        cancel: cancel, refresh: true, unconditional: true);
    cancel.check();
    final same =
        result.entries.where((entry) => entry.kind == item.kind).toList();
    final exact =
        same.where((candidate) => candidate.url == item.url).singleOrNull;
    if (exact != null) return exact;
    final identifiable =
        same.where((candidate) => _matches(candidate)).singleOrNull;
    if (identifiable != null) return identifiable;
    throw const FormatException('原网页内容已变化，请从原作品重新选取。');
  }

  bool _matches(Entry candidate) {
    // A reused poster is not an identity. Accept a declared encoding of
    // the original media, or the exact asset path with stable identifiers.
    if (item.kind == Kind.video &&
        candidate.streams.any((variant) => variant.url == item.url)) {
      return true;
    }
    if (item.kind == Kind.image &&
        candidate.renditions.choices
            .any((variant) => variant.url == item.url)) {
      return true;
    }
    if (item.url.origin != candidate.url.origin ||
        item.url.path != candidate.url.path) return false;
    if (item.url.pathSegments.isEmpty || item.url.pathSegments.last.isEmpty) {
      return false;
    }
    final before = item.url.queryParametersAll;
    final after = candidate.url.queryParametersAll;
    // All fields except common expiry and delivery fields must still match.
    for (final key in {...before.keys, ...after.keys}) {
      if (_ephemeral.hasMatch(key)) continue;
      final left = before[key], right = after[key];
      if (left == null || right == null || left.length != right.length) {
        return false;
      }
      for (var i = 0; i < left.length; i++) {
        if (left[i] != right[i]) return false;
      }
    }
    return true;
  }

  static final _ephemeral = RegExp(
      r'^(?:expire|expires|exp|sig|signature|token|policy|key-pair-id|x-amz-(?:date|expires|signature|credential|security-token))$',
      caseSensitive: false);
}
