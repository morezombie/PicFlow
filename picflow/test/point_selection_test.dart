import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:picflow/editor.dart';
import 'package:picflow/engine/document_input.dart';
import 'package:picflow/engine/point_selection.dart';
import 'package:picflow/pages.dart';
import 'package:picflow/parser.dart';

void main() {
  final root = Uri.parse('https://example.org/gallery/');
  Source listing(String classes, int start) => indexDocument(root, '''
 <body class="$classes"><main>
 ${List.generate(4, (i) => '<article><a href="/work/${i + start}/"><img src="/thumb/${i + start}.jpg" width="320" height="240">Garden ${i + start}</a></article>').join()}
 </main></body>''');
  Source detail(Uri u, {int count = 6, bool cover = false}) =>
      indexDocument(u, '''
 <main><article><div class="entry-content">
 ${cover ? '<img src="/cover.jpg" width="800" height="600">' : ''}
 ${List.generate(count, (i) => '<button type="button" aria-haspopup="dialog"><img width="1200" height="800" src="/art/$i.jpg"></button>').join()}
 </div></article></main>''');
  test('site layout options do not turn a new page into a menu', () {
    final first = listing('no-sidebar sticky-menu', 1);
    final second = listing('sticky-menu no-sidebar', 5);
    final picker = PointSelection(StudyPage.infer(first), ReadingGoal.automatic,
        inside: false);
    final group = picker.match(picker.rows[Kind.album]!.first)!;
    expect(group.items.length, 4);
    expect(const Interpreter().follow(second, group.level).entries.length, 4);
  });
  test('zoom buttons preserve large galleries in document order', () {
    final source = detail(root, count: 31);
    final picker = PointSelection(
        StudyPage.infer(source), ReadingGoal.automatic,
        inside: true);
    final group = picker.match(picker.rows[Kind.image]![8])!;
    expect(group.items.map((v) => v.url),
        List.generate(31, (i) => root.resolve('/art/$i.jpg')));
  });
  test('regular form buttons do not add icons to a gallery', () {
    final source = indexDocument(root,
        '<main><form><button type="submit"><img src="/send.jpg"></button></form><img src="/art/photo.jpg" width="1200"></main>');
    expect(source.nodes.any((n) => n.entry.url.path == '/send.jpg'), isFalse);
  });
  test('a video example selects playable media instead of its poster', () {
    final source = indexDocument(root,
        '<article><video controls poster="/preview.jpg" src="/movie.mp4"></video></article>');
    final picker = PointSelection(StudyPage.infer(source), ReadingGoal.films,
        inside: true);
    expect(picker.initial, Kind.video);
    final group = picker.match(picker.rows[Kind.video]!.first)!;
    expect(group.stage, Stage.films);
    expect(group.items.single.url, root.resolve('/movie.mp4'));
  });
  test('the selected image is kept when the lead cover is separate', () {
    final page = StudyPage.infer(detail(root, cover: true));
    final picker = PointSelection(page, ReadingGoal.pictures, inside: true);
    final group = picker.match(picker.rows[Kind.image]!
        .firstWhere((node) => node.entry.url == root.resolve('/art/1.jpg')))!;
    expect(group.items.map((e) => e.url),
        List.generate(6, (i) => root.resolve('/art/$i.jpg')));
  });
  testWidgets(
      'two examples produce a preview and a reusable rule, with backtracking',
      (t) async {
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final calls = <Uri>[];
    RuleResult? saved;
    final page = StudyPage.infer(listing('no-sidebar', 1));
    final work = root.resolve('/work/2/');
    await t.pumpWidget(MaterialApp(
        home: RuleEditor(root, guided: true, prepared: page, read: (uri) async {
      calls.add(uri);
      return detail(uri);
    }, onSave: (result) async {
      saved = result;
      return true;
    })));
    await t.pumpAndSettle();
    expect(find.text('点一篇想看的作品'), findsOneWidget);
    expect(find.text('手选'), findsNothing);
    expect(calls, isEmpty);
    await t.tap(find.byKey(ValueKey(work)));
    await t.pumpAndSettle();
    expect(calls, [work]);
    expect(find.text('点一张正文图'), findsOneWidget);
    await t.tap(find.byKey(ValueKey(root.resolve('/art/2.jpg'))));
    await t.pumpAndSettle();
    expect(find.text('图集预览 · 6 张'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('点一张正文图'), findsOneWidget);
    await t.tap(find.byKey(ValueKey(root.resolve('/art/0.jpg'))));
    await t.pumpAndSettle();
    await t.tap(find.text('订阅'));
    await t.pumpAndSettle();
    expect(calls, [work]);
    final plan = ReadPlan.decode(saved!.plan.toJson());
    final other = root.resolve('/work/3/');
    expect(
        buildPage((url: other, plan: plan.child), detail(other, count: 25))
            .entries
            .length,
        25);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 36));
    pages.clear();
  });
}
