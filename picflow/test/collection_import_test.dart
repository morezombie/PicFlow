import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:picflow/catalog_index.dart';
import 'package:picflow/engine/document_input.dart';
import 'package:picflow/parser.dart';
import 'package:picflow/subscriptions.dart';

void main() {
  final url = Uri.parse('https://example.org/albums');
  final source = StudyPage.infer(indexDocument(url,
      '<article><img src="/a.jpg"><img src="/b.jpg"><img src="/c.jpg"></article>'));
  final plan = Journey(source).select(source.groups.first).compile();
  late Directory root;
  late Subscriptions storage;
  late File staged;
  late String digest;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('collection-test-');
    storage = Subscriptions(root);
    await storage.load();
    await storage.put([Feed(url, 'Personal', plan: plan)]);
    staged = File('${root.path}/stage.json');
    await staged.writeAsString(jsonEncode([
      for (final key in [url.toString(), 'https://new.example.com/art'])
        {
          'url': key,
          'title': 'New',
          'program': plan.toJson(),
          'tags': ['风景', '自然摄影', ' 夜景 ', '夜景']
        }
    ]));
    digest = sha256.convert(await staged.readAsBytes()).toString();
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });
  test('import preserves existing settings and removal survives restart',
      () async {
    final before = storage.revision(url.toString());
    expect(await storage.importCollection(staged, digest), 1);
    expect(storage.revision(url.toString()), before);
    expect(storage.sites[url.toString()], 'Personal');
    final key = storage.active.last.key;
    await storage.setArchived([key], value: true);
    final again = Subscriptions(root);
    await again.load();
    expect(await again.importCollection(staged, digest), 0);
    expect(again.active.length, 1);
    expect(again.archived, contains(key));
    await again.setArchived([key], value: false);
    expect(again.collections.counts['自然摄影'], 2);
    expect(again.plans[key], plan);
  });

  test('invalid or modified batches cannot partially replace the library',
      () async {
    await expectLater(
        storage.importCollection(staged, 'mismatch'), throwsFormatException);
    final rows = jsonDecode(await staged.readAsString()) as List;
    rows.last['program'] = {};
    await staged.writeAsString(jsonEncode(rows));
    final bad = sha256.convert(await staged.readAsBytes()).toString();
    await expectLater(storage.importCollection(staged, bad), throwsA(anything));
    await storage.load();
    expect(storage.active.single.title, 'Personal');
    expect(storage.imported(bad), isFalse);
  });

  test('custom labels survive restart without inflating the counts', () async {
    await storage.importCollection(staged, digest);
    final again = Subscriptions(root);
    await again.load();
    expect(again.collections.groups, ['夜景', '自然摄影', '风景']);
    expect(again.collections.counts['夜景'], 2);
    expect(again.collections.counts[FeedCollections.imported], 2);
    expect(again.collections.includes(url.toString(), '风景'), isTrue);
    expect(again.collections.includes(url.toString(), FeedCollections.personal),
        isFalse);
  });

  test('invalid group data rejects the entire batch', () async {
    final rows = jsonDecode(await staged.readAsString()) as List;
    for (final bad in [FeedCollections.all, ' ', 'x\nx', 'a' * 25, 1]) {
      rows.last['tags'] = [bad];
      await staged.writeAsString(jsonEncode(rows));
      final hash = sha256.convert(await staged.readAsBytes()).toString();
      await expectLater(
          storage.importCollection(staged, hash), throwsFormatException);
      expect(storage.active.length, 1);
      expect(storage.collections.groups, isEmpty);
      expect(storage.imported(hash), isFalse);
    }
  });

  test('a batch without labels remains distinguishable from manual entries',
      () async {
    final rows = jsonDecode(await staged.readAsString()) as List;
    for (final row in rows) {
      row.remove('tags');
    }
    await staged.writeAsString(jsonEncode(rows));
    final hash = sha256.convert(await staged.readAsBytes()).toString();
    await storage.importCollection(staged, hash);
    final again = Subscriptions(root);
    await again.load();
    expect(again.collections.groups, isEmpty);
    expect(again.collections.counts[FeedCollections.imported], 2);
    expect(again.collections.counts[FeedCollections.personal], isNull);
  });

  test('pinning persists without changing the order of matching entries',
      () async {
    await storage.importCollection(staged, digest);
    final host = storage.active.last.url.host;
    await storage.pinSite(host, true);
    final next = Subscriptions(root);
    await next.load();
    final catalog = CatalogIndex(
        next.active, (_) => const ReadReport(Evidence.draft),
        pinned: next.collections.pinned);
    expect(catalog.view(FeedFilter.all, '', {}).groups.first.host, host);
    expect(
        catalog.view(FeedFilter.all, 'personal', {}).visible, {url.toString()});
  });
}
