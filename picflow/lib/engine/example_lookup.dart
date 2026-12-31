import 'addresses.dart';
import 'model.dart';
import 'study.dart';
import 'scheduling.dart';
import 'workers.dart';

/// Identify the precise occurrence of an example the user already has.
/// This operation never opens the supplied URL. Only an observed item on a
/// page in the current path can become a demonstration.
typedef ExampleMatch = ({int depth, int id, bool alternative});

class _Locate implements PageTask<List<ExampleMatch>> {
  final List<Source> pages;
  final Uri address;
  const _Locate(this.pages, this.address);
  @override
  List<ExampleMatch> execute() {
    final result = <ExampleMatch>[];
    final wanted = sequenceIdentity(address);
    bool same(Uri candidate) =>
        address == candidate ||
        candidate.origin == address.origin &&
            candidate.path == address.path &&
            sequenceIdentity(candidate) == wanted;
    for (var depth = pages.length - 1; depth >= 0; depth--) {
      final rows = pages[depth].nodes;
      for (final row in rows) {
        final item = row.entry;
        final exact = same(item.url);
        final variant = !exact &&
            (switch (item.kind) {
              Kind.album => false,
              Kind.image => item.renditions.choices.any((v) => same(v.url)) ||
                  item.linkedThumbnail != null && same(item.linkedThumbnail!),
              Kind.video => item.streams.any((s) => same(s.url)),
            });
        if (!exact && !variant) continue;
        result.add((depth: depth, id: row.id, alternative: !exact));
      }
    }
    result.sort((a, b) {
      if (a.alternative != b.alternative) return a.alternative ? 1 : -1;
      if (a.depth != b.depth) return b.depth.compareTo(a.depth);
      final nodes = pages[a.depth].nodes;
      final rank = nodes[b.id].quality.compareTo(nodes[a.id].quality);
      return rank == 0 ? a.id.compareTo(b.id) : rank;
    });
    return result;
  }
}

Future<List<ExampleMatch>> findExample(Journey route, Uri address,
    {required Cancellation cancel}) async {
  cancel.check();
  if (!pageAllowed(address)) throw const FormatException('这个链接不能用作样例。');
  final pages = [
    ...route.prefix.map((hop) => hop.page.source),
    route.page.source
  ];
  final operation = _Locate(pages, address);
  final count = pages.fold<int>(0, (n, page) => n + page.nodes.length);
  if (count < 300) return operation.execute();
  return runPageTask(route.root, Priority.opened, operation,
      label: '定位已读页面中的样例', cancel: cancel);
}
