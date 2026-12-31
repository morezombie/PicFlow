import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:picflow/engine/document_input.dart';
import 'package:picflow/home.dart';
import 'package:picflow/main.dart';
import 'package:picflow/parser.dart';
import 'package:picflow/subscriptions.dart';

const path = MethodChannel('plugins.flutter.io/path_provider');

Future<void> waitFor(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 100 && target.evaluate().isEmpty; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump(const Duration(milliseconds: 80));
  }
  expect(target, findsWidgets);
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> tap(WidgetTester tester, Finder target) async {
  await waitFor(tester, target);
  await tester.ensureVisible(target.first);
  await tester.pump(const Duration(milliseconds: 180));
  await tester.tap(target.first);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<Directory> launch(WidgetTester tester,
    {int count = 0,
    bool imported = false,
    double width = 390,
    double scale = 1,
    Future<Source> Function(Uri)? read}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 810);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final root = (await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('picflow-test-');
    final db = Subscriptions(dir);
    await db.load();
    if (count > 0) {
      await db.put([
        for (var i = 0; i < count; i++)
          Feed(Uri.https('gallery.example', '/gallery/$i'), 'Album $i',
              original: true)
      ]);
    }
    if (imported) {
      final page = StudyPage.infer(indexDocument(
          Uri.https('archive.example', '/street'),
          '<article><img src="/a.jpg"><img src="/b.jpg"><img src="/c.jpg"></article>'));
      final file = File('${dir.path}/input.json');
      final plan = Journey(page).select(page.groups.first).compile();
      await file.writeAsString(jsonEncode([
        {
          'url': page.source.url.toString(),
          'program': plan.toJson(),
          'title': 'Street',
          'tags': ['Photography and travel']
        }
      ]));
      await db.importCollection(
          file, sha256.convert(await file.readAsBytes()).toString());
    }
    return dir;
  }))!;
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(path, (call) async => root.path);
  addTearDown(() async {
    messenger.setMockMethodCallHandler(path, null);
    await root.delete(recursive: true);
  });
  await tester.pumpWidget(Builder(builder: (context) {
    final theme = (const PicFlow().build(context) as MaterialApp).theme;
    return MaterialApp(
        theme: theme,
        home: Home(
            read: read ??
                (url) async {
                  throw StateError(
                      'Opening the library should not request a site');
                }));
  }));
  await waitFor(
      tester, find.text(count == 0 && !imported ? '添加第一个订阅' : '我的订阅'));
  return root;
}

void main() {
  testWidgets(
      'large catalogs start collapsed and search can find a hidden item',
      (tester) async {
    await launch(tester, count: 195);
    expect(find.text('Album 194'), findsNothing);
    await tap(tester, find.byTooltip('搜索订阅'));
    await tester.enterText(find.byType(TextField), 'album 194');
    await waitFor(tester, find.text('Album 194'));
    expect(find.text('Album 0'), findsNothing);
    await tap(tester, find.byTooltip('关闭搜索'));
    expect(find.text('Album 194'), findsNothing);
  });

  testWidgets('removing filtered subscriptions keeps other entries on disk',
      (tester) async {
    final root = await launch(tester, count: 24);
    await tap(tester, find.byTooltip('批量管理'));
    await tester.enterText(find.byType(TextField), 'Album 2');
    await tester.pumpAndSettle();
    await tap(tester, find.text('全选当前结果'));
    await tap(tester, find.text('移除 5 项'));
    await tap(tester, find.text('确认移除'));
    await waitFor(tester, find.text('已移除 5 个订阅'));
    await tester.runAsync(() async {
      final db = Subscriptions(root);
      await db.load();
      expect(db.active, hasLength(19));
      expect(db.archived, hasLength(5));
      expect(db.active.any((row) => row.title == 'Album 1'), isTrue);
    });
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('group selection fits a small phone with larger text',
      (tester) async {
    await launch(tester, count: 195, imported: true, width: 320, scale: 1.5);
    await tap(tester, find.text(FeedCollections.all));
    await tap(
        tester, find.widgetWithText(ChoiceChip, 'Photography and travel  1'));
    expect(find.byTooltip('清除分组'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed link can be recovered without making a second request',
      (tester) async {
    final attempts = <Uri>[];
    const address = 'https://gallery.example/exhibits?year=2026';
    const message = 'The sample page could not be loaded';
    await launch(tester, read: (uri) async {
      attempts.add(uri);
      throw const FormatException(message);
    });
    final input = find.byType(TextField);
    String current() => tester.widget<TextField>(input.last).controller!.text;
    await tap(tester, find.text('添加网站'));
    await tester.enterText(input.last, address);
    await tester.pumpAndSettle();
    await tap(tester, find.text('下一步'));
    await waitFor(tester, find.textContaining(message));
    expect(current(), address);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, find.text('添加网站'));
    await tap(tester, find.text('恢复上次未完成的链接'));
    expect(current(), address);
    expect(attempts, [Uri.parse(address)]);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 11));
    await tap(tester, find.text('添加网站'));
    expect(find.text('恢复上次未完成的链接'), findsNothing);
    expect(current(), isEmpty);
    expect(attempts, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a guided example creates a reusable two-level subscription',
      (tester) async {
    final root = await launch(tester, read: (uri) async {
      if (uri.path.startsWith('/work/')) {
        return indexDocument(
            uri,
            '<title>Lake</title><main><article>'
            '${List.generate(8, (i) => '<img src="/art/$i.png" width="480" height="610">').join()}'
            '</article></main>');
      }
      return indexDocument(
          uri,
          '<title>Travel</title><main>'
          '${List.generate(6, (i) => '<article><a href="/work/$i"><h2>Lake $i</h2></a></article>').join()}'
          '</main>');
    });
    await tap(tester, find.text('添加网站'));
    await tester.enterText(
        find.byType(TextField).last, 'https://gallery.example/travel/');
    await tester.pumpAndSettle();
    await tap(tester, find.text('我来选内容'));
    await tap(tester,
        find.byKey(ValueKey(Uri.parse('https://gallery.example/work/0'))));
    await tap(tester,
        find.byKey(ValueKey(Uri.parse('https://gallery.example/art/0.png'))));
    await waitFor(tester, find.textContaining('8 张'));
    await tap(tester, find.text('订阅'));
    await waitFor(tester, find.textContaining('已订阅'));
    await tester.runAsync(() async {
      final db = Subscriptions(root);
      await db.load();
      expect(db.active.single.url.path, '/travel/');
      expect(db.active.single.plan!.levels, hasLength(2));
      expect(db.active.single.plan!.levels.last.stage, Stage.pictures);
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });
}
