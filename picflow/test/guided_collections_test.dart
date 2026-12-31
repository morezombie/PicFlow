import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:picflow/engine/document_input.dart';
import 'package:picflow/engine/point_selection.dart';
import 'package:picflow/pages.dart';
import 'package:picflow/parser.dart';

void main() {
  final base = Uri.parse('https://example.org/gallery/');
  PointSelection pick(String html, {bool inside = false}) => PointSelection(
      StudyPage.infer(indexDocument(base, html)), ReadingGoal.automatic,
      inside: inside);
  test(
      'a dated title and cover can identify a secondary post despite noisy CSS',
      () {
    String card(String link, {String rel = '', String? other}) => '''
   <li class="post-box"><div><div class="post-img">
   <a class="for-ads" href="$link" rel="$rel"><img src="/photo.jpg"></a></div>
   <div class="post-title"><a class="for-ads" href="${other ?? link}" rel="$rel">Sample title</a></div>
   <time>Jan 1</time></div></li>''';
    final p = pick(
        '<aside><ul>${card("/work/1")}${card("/work/2", rel: "sponsored nofollow")}${card("https://ad.example/work")}${card("/other", other: "/different")}</ul></aside>');
    expect(p.rows[Kind.album]?.map((r) => r.entry.url.path), ['/work/1']);
  });
  test(
      'a published thumbnail URL selects the original but never a sibling file',
      () {
    final p = pick(
        '<article><a href="/full.jpg"><img src="/small.jpg" width="320" height="400"></a><img src="/two.jpg"></article>',
        inside: true);
    expect(
        p
            .search(Kind.image, 'https://example.org/small.jpg')
            .single
            .entry
            .url
            .path,
        '/full.jpg');
    expect(p.search(Kind.image, 'https://example.org/unknown.jpg'), isEmpty);
  });
  test(
      'the GIF preference is opt-in, survives serialization and keeps image order',
      () {
    PointSelection album(int count) => pick('''<main><article>
      ${List.generate(count, (i) => '<img width="1080" height="1200" src="/$i.jpg">').join()}
      <img src="/extra.GIF?ref=1" width="960" height="540"></article></main>''',
        inside: true);
    final first = album(4);
    expect(first.gifs, 1);
    final group = first.match(first.rows[Kind.image]!.first)!;
    expect(group.items.length, 5);
    final omitted = group.withoutGifs(first.page.source);
    final plan = Journey(first.page).select(omitted).compile();
    final restored = ReadPlan.decode(jsonDecode(jsonEncode(plan.toJson())));
    final next = album(7).page.source;
    final entries = buildPage((url: base, plan: restored), next).entries;
    expect(entries.map((e) => e.url.path), List.generate(7, (i) => '/$i.jpg'));
  });

  test('pasted URLs only change tabs for identified destinations', () {
    final p = pick(
        '<article><a href="/post">Read more here</a><img src="/one.jpg"><img src="/two.jpg"></article>');
    expect(p.tabForLink(Kind.album, 'https://example.org/two.jpg'), Kind.image);
    expect(p.tabForLink(Kind.album, 'https://elsewhere.example/two.jpg'),
        Kind.album);
    expect(p.tabForLink(Kind.album, 'two.jpg'), Kind.album);
  });
}
