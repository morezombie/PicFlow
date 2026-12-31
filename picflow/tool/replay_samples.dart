// Offline replay of saved subscriptions. Provide samples.json,
// fixed.jsonl rows [requestUrl, filename, status, finalUrl, usable, ...]
// and UTF-8 pages under html/. No live requests or saved user state.
// dart tool/replay_samples.dart build/snapshots [--first-page] [1 2 ...]
import 'dart:io';
import 'dart:convert';
import 'package:picflow/parser.dart';
import 'package:picflow/engine/document_input.dart';
import 'package:picflow/engine/point_selection.dart';
import 'package:picflow/pages.dart';

late final String dir;
late final int listingLimit;
final data = jsonDecode(File('$dir/samples.json').readAsStringSync()) as List;
final cache = <Uri, Source>{};
final files = <Uri, (File, Uri)>{};
Uri uri(String s) => Uri.parse(s);
final missing = <Uri>{};
// Accept only regular files below the declared snapshot folder.
File snapshotFile(Directory root, String name) {
  if (name.isEmpty ||
      name == '.' ||
      name == '..' ||
      name.contains(RegExp(r'[/\\:\x00-\x1f]'))) {
    throw const FormatException('Expected a local snapshot filename.');
  }
  final file = File('${root.path}/$name');
  if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
      FileSystemEntityType.file) {
    throw const FormatException('Snapshot must be a regular file.');
  }
  return file;
}

void init() {
  for (final line in File('$dir/fixed.jsonl').readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    final row = jsonDecode(line);
    if (row is! List || row.length < 5) {
      throw const FormatException('Expected a five-field snapshot record.');
    }
    if (row[4] != true) continue;
    final file = snapshotFile(Directory('$dir/html'), row[1] as String);
    final record = (file, uri(row[3]));
    files[uri(row[0])] = record;
    files[record.$2] = record;
  }
  for (final d in data) {
    for (final s in d['samples']) {
      if (s['listing_href'] != null && files[uri(s['url'])] != null) {
        files[uri(s['listing_href'])] = files[uri(s['url'])]!;
      }
    }
  }
}

Source load(Uri url) => cache.putIfAbsent(url, () {
      final f = files[url];
      if (f == null) {
        missing.add(url);
        throw const FormatException('absent');
      }
      return indexDocument(
          f.$2, utf8.decode(f.$1.readAsBytesSync(), allowMalformed: true));
    });
bool same(Uri url, Map sample) =>
    url == uri(sample['url']) ||
    sample['listing_href'] != null && url == uri(sample['listing_href']);
Proposal match(PointSelection pick, Occurrence n) =>
    pick.match(n) ??
    const Teaching().learn(Lesson(pick.page.source, wanted: [n.id]));
Map assess(Journey j, Map row) {
  final plan = ReadPlan.decode(jsonDecode(jsonEncode(j.compile().toJson())));
  final src = j.prefix.first.page.source;
  final home = buildPage((url: src.url, plan: plan), src);
  final listing = FeedSequence()..append(src.url, home, (e) => e);
  while (listing.automatic &&
      listing.pagesRead < listingLimit &&
      files.containsKey(listing.next)) {
    try {
      final u = listing.next!;
      final actual = load(u);
      final p = buildPage((url: actual.url, plan: plan.turnPage), actual);
      listing.append(actual.url, p, (e) => e);
    } catch (_) {
      break;
    }
  }
  final out = <Map>[];
  for (final s in row['samples']) {
    final item = listing.entries.where((e) => same(e.url, s)).firstOrNull;
    final r = <String, dynamic>{
      'visible': item != null,
      'expect': s['image_links']
    };
    out.add(r);
    if (item == null || !files.containsKey(item.url)) continue;
    final feed = FeedSequence();
    var u = item.url;
    try {
      while (true) {
        final child = feed.pagesRead == 0 ? plan.child : plan.child.turnPage;
        final source = load(u);
        final page = buildPage((url: source.url, plan: child), source);
        feed.append(source.url, page, (e) => e);
        if (!feed.automatic || feed.pagesRead >= 12) break;
        u = feed.next!;
        if (!files.containsKey(u)) {
          r['unfetched'] = true;
          break;
        }
      }
    } catch (e) {
      r['error'] = e.runtimeType.toString();
    }
    final wanted = [for (final x in s['images']) uri(x['url'])];
    final pos =
        wanted.map((v) => feed.entries.indexWhere((e) => e.url == v)).toList();
    r.addAll({
      'count': feed.length,
      'pages': feed.pagesRead,
      'found': pos.where((i) => i >= 0).length,
      'total': pos.length,
      'ordered': pos.isNotEmpty &&
          pos.first >= 0 &&
          List.generate(pos.length - 1, (i) => pos[i + 1] > pos[i])
              .every((v) => v)
    });
  }
  return {
    'pages': listing.pagesRead,
    'size': listing.length,
    'next': home.next != null,
    'samples': out
  };
}

Future<void> run(int i, Map res, {Map<String, ReadPlan>? plans}) async {
  final row = data[i];
  final start = uri(row['url']);
  if (!files.containsKey(start)) {
    res['absent'] = true;
    return;
  }
  final page = StudyPage.infer(load(start));
  final samples = row['samples'] as List;
  final picker = PointSelection(page, ReadingGoal.automatic, inside: false);
  final rows = picker.rows[Kind.album] ?? [];
  res['initial'] = picker.initial.name;
  res['rows'] = rows.length;
  res['wanted'] =
      samples.where((s) => rows.any((n) => same(n.entry.url, s))).length;
  final n = rows
      .where((n) => samples
          .any((s) => same(n.entry.url, s) && files.containsKey(n.entry.url)))
      .firstOrNull;
  if (n != null) {
    final s = samples.firstWhere((s) => same(n.entry.url, s));
    res['index'] = rows.indexOf(n);
    res['sample'] = samples.indexOf(s);
    try {
      final group = match(picker, n);
      final item = group.items.firstWhere((e) => e.url == n.entry.url);
      final body = StudyPage.infer(load(item.url));
      final parent = page.preferred(ReadingGoal.automatic);
      final best = body.preferred(ReadingGoal.automatic, parent: item);
      if (parent != null &&
          parent.branches &&
          best?.stage == Stage.pictures &&
          parent.items.any((e) => e.url == item.url)) {
        try {
          res['default'] = assess(
              Journey(page)
                  .select(parent)
                  .descend(
                      body, parent.items.firstWhere((e) => e.url == item.url))
                  .select(best!),
              row);
        } catch (e) {
          res['defaultError'] = e.runtimeType.toString();
        }
      }
      final image = PointSelection(body, ReadingGoal.automatic, inside: true);
      final pics = image.rows[Kind.image] ?? [];
      res['pics'] = pics.length;
      res['body'] = image.initial.name;
      final targets = <Uri>{for (final v in s['images']) uri(v['url'])};
      final k = pics.indexWhere((p) => targets.contains(p.entry.url));
      res['offset'] = k;
      if (k >= 0) {
        final child = match(image, pics[k]);
        final j = Journey(page).select(group).descend(body, item).select(child);
        res['guided'] = assess(j, row);
        plans?['guided'] = j.compile();
      }
    } catch (e) {
      res['guidedError'] = e.runtimeType.toString();
    }
  }
  final session = StudySession(reader: (u) async => load(u));
  try {
    final suggestion = await Explorer(session).suggest(Journey(page));
    final j = suggestion.route;
    res['stages'] = j.prefix.length + 1;
    if (j.finished &&
        j.prefix.length == 1 &&
        j.choice?.stage == Stage.pictures) {
      res['auto'] = assess(j, row);
      plans?['auto'] = j.compile();
    }
  } catch (e) {
    res['autoError'] = e.runtimeType.toString();
  } finally {
    session.close();
  }
}

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln(
        'Usage: dart tool/replay_samples.dart snapshot-dir [--first-page] [sample-group ...]');
    exitCode = 64;
    return;
  }
  dir = args.first;
  final groups = args.skip(1).toList();
  listingLimit = groups.remove('--first-page') ? 1 : 6;
  init();
  for (final i in groups.isEmpty
      ? List.generate(data.length, (i) => i)
      : groups.map((s) => int.parse(s) - 1)) {
    final result = <String, dynamic>{'id': i + 1};
    cache.clear();
    missing.clear();
    try {
      await run(i, result);
    } catch (e) {
      result['error'] = e.runtimeType.toString();
    }
    if (missing.isNotEmpty) result['missing'] = missing.length;
    stdout.writeln(jsonEncode(result));
  }
}
