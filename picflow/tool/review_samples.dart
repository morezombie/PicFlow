// Diagnostic companion to replay_samples.dart. Simulate selecting EACH
// supplied example separately. A URL found through a thumbnail or punctuation
// variant is reported separately from an exact match, never scored as one.
// dart tool/review_samples.dart snapshot-dir group-number ...
import 'dart:convert';
import 'dart:io';
import 'package:picflow/engine/point_selection.dart';
import 'package:picflow/parser.dart';
import 'package:picflow/pages.dart';
import 'replay_samples.dart' as replay;

Map<String, Object> review(PointSelection list, Map sample) {
  final found =
      list.search(Kind.album, sample['listing_href'] ?? sample['url']);
  if (found.length != 1) return {'candidates': found.length};
  final row = found.single;
  final link = row.entry.url;
  final fromList = replay.match(list, row);
  final selected = fromList.items.firstWhere((e) => e.url == link);
  final source = replay.load(link);
  final page = StudyPage.infer(source);
  final body = PointSelection(page, ReadingGoal.automatic, inside: true);
  final checked = <Uri>[];
  var alternate = false;
  for (final item in sample['images']) {
    final matches = body.search(Kind.image, item['url']);
    if (matches.length != 1) return {'imageCandidates': matches.length};
    final actual = matches.single.entry.url;
    if (actual != replay.uri(item['url'])) alternate = true;
    checked.add(actual);
  }
  final node =
      body.rows[Kind.image]!.firstWhere((n) => n.entry.url == checked.first);
  var media = replay.match(body, node);
  final skip = body.gifs > 0 &&
      media.items.length - sample['image_links'] == body.gifs &&
      checked.every((u) => !u.path.toLowerCase().endsWith('.gif'));
  if (skip) media = media.withoutGifs(source);
  final journey =
      Journey(list.page).select(fromList).descend(page, selected).select(media);
  final plan =
      ReadPlan.decode(jsonDecode(jsonEncode(journey.compile().toJson())));
  final parent = list.page.source;
  final items = buildPage((url: parent.url, plan: plan), parent).entries;
  final photos = buildPage((url: source.url, plan: plan.child), source).entries;
  final positions =
      checked.map((u) => photos.indexWhere((e) => e.url == u)).toList();
  return {
    'secondary': PointSelection.secondary(row),
    'alternateWork': !replay.same(link, sample),
    'alternateImage': alternate,
    'skipGifs': skip,
    'visible': items.any((e) => e.url == link),
    'count': photos.length,
    'expect': sample['image_links'],
    'ordered': positions.isNotEmpty &&
        positions.first >= 0 &&
        positions.indexed.skip(1).every((e) => e.$2 > positions[e.$1 - 1]),
  };
}

void main(List<String> args) {
  if (args.length < 2) {
    throw ArgumentError('Supply a snapshot directory and group numbers');
  }
  replay.dir = args.first;
  replay.init();
  for (final id in args.skip(1).map(int.parse)) {
    final group = replay.data[id - 1];
    replay.cache.clear();
    final root = replay.uri(group['url']);
    if (!replay.files.containsKey(root)) {
      stdout.writeln(jsonEncode({'id': id, 'missing': true}));
      continue;
    }
    final list = PointSelection(
        StudyPage.infer(replay.load(root)), ReadingGoal.automatic,
        inside: false);
    for (final (index, sample) in (group['samples'] as List).indexed) {
      final out = <String, dynamic>{'id': id, 'sample': index + 1};
      try {
        out.addAll(review(list, sample));
      } catch (e) {
        out['error'] = e.runtimeType.toString();
      }
      stdout.writeln(jsonEncode(out));
    }
  }
}
