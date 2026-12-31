import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:picflow/engine/document_input.dart';
import 'package:picflow/parser.dart';
import 'package:picflow/storage/domain_vault.dart';
import 'package:picflow/subscriptions.dart';

void main() {
  final base = Uri.parse('https://gallery.example/exhibits');
  final study = StudyPage.infer(indexDocument(base,
      '<main><article><img src="/1.jpg"><img src="/2.jpg"><img src="/3.jpg"></article></main>'));
  final plan = Journey(study).select(study.groups.first).compile();
  Feed create(String title, {int index = 1}) =>
      Feed(base.resolve('/exhibits/$index'), title, plan: plan);

  group('Navigation and domain backups', () {
    test('backups contain unique hosts only and omit credentials', () {
      final list = DomainList.addresses([
        'https://GALLERY.example/exhibit?a=1&b=2',
        'https://gallery.example:8443/another',
        'https://cdn.gallery.example/large.jpg#location',
        'https://reader@gallery.example/',
        'unsupported text'
      ]);
      expect(list.skipped, 2);
      expect(list.text, 'cdn.gallery.example\ngallery.example\n');
      expect(DomainList.text(list.text).hosts, list.hosts);
    });

    test('plain text import rejects a path, scheme, port or query', () {
      for (final invalid in [
        'example.org/foo',
        'https://example.org',
        'gallery.example:8443',
        'gallery.example?id=1'
      ]) {
        expect(() => DomainList.text('gallery.example\n$invalid'),
            throwsFormatException);
      }
    });

    test('an action or credential field cannot become a subscription', () {
      for (final location in [
        '/account/logout',
        '/?action=vote',
        '/?access_token=test',
        '/#/list?password=test',
        '/cart'
      ]) {
        final url = base.resolve(location);
        expect(pageAllowed(url), isFalse, reason: location);
        expect(() => Feed(url, 'Gallery', plan: plan), throwsFormatException);
      }
      expect(pageAllowed(Uri.https('unrelated.example', '/photo'), from: base),
          isFalse);
      expect(pageAllowed(base.resolve('/works'), from: base), isTrue);
    });

    test('tracking parameters do not change identity but ordered filters do',
        () {
      final a = base.resolve('?page=3&tag=a&tag=b&utm_source=reader');
      final b = base.resolve('?tag=a&tag=b&page=3');
      final c = base.resolve('?tag=b&tag=a&page=3');
      expect(sequenceIdentity(a), sequenceIdentity(b));
      expect(sequenceIdentity(b), isNot(sequenceIdentity(c)));
      expect(a.query, contains('utm_source=reader'));
      expect(locationPath(a), '/exhibits');
      expect(pageIdentity(base.resolve('#section')), base.toString());
      expect(pageIdentity(base.resolve('#/art')), isNot(base.toString()));
    });
  });

  group('Durable subscription changes', () {
    late Directory root;
    late Subscriptions db;
    setUp(() async {
      root = await Directory.systemTemp.createTemp('picflow-local-');
      db = Subscriptions(root);
      await db.load();
    });
    tearDown(() => root.delete(recursive: true));

    test(
        'writes are serialized and survive a cold start and an intervening failure',
        () async {
      final first = db.put([create('Lake')]);
      final failed =
          expectLater(db.put([Feed(base, 'No rule')]), throwsFormatException);
      final last = db.put([create('Forest', index: 2)]);
      expect(await first, 1);
      await failed;
      expect(await last, 1);
      final again = Subscriptions(root);
      await again.load();
      expect(again.active.map((row) => row.title), ['Forest', 'Lake']);
      expect(again.domains.latest.hosts, [base.host]);
    });

    test('failed writes preserve the published snapshot and allow retry',
        () async {
      final first = create('Lake');
      await db.put([first]);
      final blocked = Directory('${db.file.path}.writing');
      await blocked.create();
      await expectLater(db.put([create('Island', index: 2)]),
          throwsA(isA<FileSystemException>()));
      expect(db.active.single.key, first.key);
      final again = Subscriptions(root);
      await again.load();
      expect(again.active.single.key, first.key);
      await blocked.delete();
      expect(await db.put([create('Island', index: 2)]), 1);
    });

    test('a stale editor and report cannot overwrite a newer rule', () async {
      final first = create('Lake');
      await db.put([first]);
      final second = create('Mountain');
      await db.put([second], replacing: first.key, expected: first.revision);
      await expectLater(
          db.put([create('Old')],
              replacing: first.key, expected: first.revision),
          throwsFormatException);
      await db.updateReports({
        first.key: (
          revision: first.revision,
          status: const ReadReport(Evidence.changed, at: 42)
        )
      });
      expect(db.lookup(first.key)!.title, 'Mountain');
      expect(db.status(first.key), isNull);
    });

    test('large snapshots retain archive membership after restart', () async {
      final batch = [
        for (int i = 0; i < 120; i++) create('Photo $i', index: i)
      ];
      await db.put(batch);
      expect(await db.put(batch), 0);
      final hidden = batch.take(60).map((e) => e.key).toSet();
      await db.setArchived(hidden, value: true);
      final again = Subscriptions(root);
      await again.load();
      expect(again.archived.keys.toSet(), hidden);
      expect(again.active.length, 60);
      expect(await again.setArchived(hidden, value: false), hidden);
      expect(again.active.length, 120);
    });

    test('unknown records stay isolated across edits', () async {
      await db.put([create('Lake')]);
      final data = jsonDecode(await db.file.readAsString());
      (data['active'] as List)
          .add({'url': 'https://orphan.example/path', 'version': 99});
      await db.file.writeAsString(jsonEncode(data));
      final again = Subscriptions(root);
      await again.load();
      expect(again.unreadable, 1);
      expect(again.recovered.hosts, ['orphan.example']);
      await again.put([create('Forest', index: 2)]);
      final finalCopy = Subscriptions(root);
      await finalCopy.load();
      expect(finalCopy.unreadable, 1);
      expect(finalCopy.active, hasLength(2));
    });

    test('unrecognized file versions are never replaced by an empty library',
        () async {
      const saved = '{"format":999}';
      await db.file.writeAsString(saved);
      final again = Subscriptions(root);
      await expectLater(again.load(), throwsFormatException);
      await expectLater(again.put([create('New')]), throwsFormatException);
      expect(await db.file.readAsString(), saved);
    });
  });
}
