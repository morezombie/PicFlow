import 'package:flutter_test/flutter_test.dart';
import 'package:picflow/engine/document_input.dart';
import 'package:picflow/engine/point_selection.dart';
import 'package:picflow/parser.dart';

void main() {
  final url = Uri.parse('https://example.org/collection/');
  StudyPage read(String html) => StudyPage.infer(indexDocument(url, html));
  PointSelection pick(String html, {bool inside = false}) =>
      PointSelection(read(html), ReadingGoal.automatic, inside: inside);
  String repeat(String Function(int i) row) => List.generate(5, row).join();

  test('lightbox anchors expose full images in reading order', () {
    final picker = pick(
        '<main><ul>${repeat((i) => '<li><a data-src="http://example.org/full/$i.jpg"><div><img src="/thumb/$i.jpg" width="300" height="450"></div></a></li>')}</ul></main>',
        inside: true);
    expect(picker.rows[Kind.image]!.map((e) => e.entry.url),
        List.generate(5, (i) => url.resolve('/full/$i.jpg')));
  });

  test('lightbox data cannot replace work links or load third party HTTP', () {
    final front = pick(
        '<main>${repeat((i) => '<article><a href="/article/$i" data-src="/full/$i.jpg"><img src="/thumb/$i.jpg">Art $i</a></article>')}</main>');
    expect(front.rows[Kind.album]!.first.entry.url.path, '/article/0');
    final picker = pick(
        '<main>${repeat((i) => '<a data-src="http://cdn.example.org/full/$i.jpg"><img src="/thumb/$i.jpg"></a>')}</main>',
        inside: true);
    expect(picker.rows[Kind.image]!.every((e) => e.entry.url.host == url.host),
        isTrue);
  });

  test('pasted URL punctuation matches without changing the requested URL', () {
    final picker = pick(
        '<main><article><a href="/post/A,B(1)@x?q=1">A work</a></article></main>');
    final found = picker.search(
        Kind.album, 'https://example.org/post/A%2CB%281%29%40x?q=1');
    expect(found.single.entry.url.toString(),
        'https://example.org/post/A,B(1)@x?q=1');
    expect(picker.search(Kind.album, 'https://example.org/post%2FA,B(1)@x?q=1'),
        isEmpty);
    expect(picker.search(Kind.album, 'https://example.org/post/A%2CB(1)@x?q=2'),
        isEmpty);
  });

  test('a pasted address selects only the corresponding existing work', () {
    final picker = pick(
        '<main>${repeat((i) => '<article><a href="/work/Tree?id=$i"><img src="/$i.jpg">Blue River $i</a></article>')}</main>');
    expect(
        picker
            .search(Kind.album,
                'https://example.org/work/Tree?id=2&utm_source=test#top')
            .single
            .entry
            .url
            .query,
        'id=2');
    expect(picker.search(Kind.album, 'https://other.example/work/Tree?id=2'),
        isEmpty);
    expect(picker.search(Kind.album, 'river blue 3').single.entry.url.query,
        'id=3');
    expect(picker.search(Kind.album, ''), hasLength(5));
  });
  test('a numbered pager continues a volume, without accepting other IDs', () {
    final frames =
        repeat((i) => '<img src="/art/$i.jpg" width="950" height="700">');
    final page = indexDocument(url.resolve('/series-vol-02/'), '''
      <main><article>$frames</article>
      <ul class="pagination"><li class="active">1</li>
      <li><a href="?num=2">2</a></li><li><a href="?num=3">3</a></li></ul></main>''');
    expect(page.navigation.single.url.query, 'num=2');
    expect(read('<a href="?num=2">2</a>').source.navigation, isEmpty);
    expect(
        read('<nav class="pager"><a href="?num=3">2</a></nav>')
            .source
            .navigation,
        isEmpty);
  });
  test('an indexed photo track keeps its lazy images and ignores popup links',
      () {
    final p = pick('''<main><article><div class="slider-popup">
      ${repeat((i) => '<div data-item-index="$i"><a href="/off/$i">Visit</a><img data-lazy="/image/$i.jpg" src="/spacer.gif"></div>')}
      </div><div class="popup"><img src="/bad.png"></div></article></main>''',
        inside: true);
    expect(p.initial, Kind.image);
    expect(p.rows[Kind.image]!.map((n) => n.entry.url.path),
        List.generate(5, (i) => '/image/$i.jpg'));
    expect(p.rows[Kind.album], isNull);
  });
  test('main article attachment links prefer the full-sized gallery', () {
    final p =
        pick('''<main class="no-sidebar"><article><div itemprop="articleBody">
      ${repeat((i) => '<figure itemprop="associatedMedia"><a href="/attachment/$i"><img itemprop="contentURL" width="900" height="1200" src="/art/$i.jpg"></a></figure>')}
      </div></article></main>''', inside: true);
    expect(p.rows[Kind.image]!.first.area, Area.article);
    expect(p.initial, Kind.image);
  });
  test('illustrated volume labels do not turn separate posts into chapters',
      () {
    final p = pick(
        '<main>${repeat((i) => '<article><a href="/book-$i-vol-$i/"><img src="/art/$i.jpg">Collection Vol. $i</a></article>')}</main>');
    expect(p.match(p.rows[Kind.album]!.first)!.stage, Stage.works);
    final comic = pick(
        '<main class="chapter-list">${repeat((i) => '<a href="/chapter/$i"><img src="/art/$i.jpg">Vol. 2 Chapter $i</a>')}</main>');
    expect(comic.match(comic.rows[Kind.album]!.first)!.stage, Stage.chapters);
  });
  test('page builder navigation options do not make a grid into a menu', () {
    final content = read('''<div class="main layout_sidebar_none">
      <div class="widget-wrap"><div class="postblock pagination_nav_1">
      ${repeat((i) => '<article><a href="/work/$i"><img src="/$i.jpg">Issue $i</a></article>')}
      </div></div><aside><a href="/more">More</a></aside></div>''');
    final works = content.preferred(ReadingGoal.automatic)!;
    expect(works.stage, Stage.works);
    expect(works.items, hasLength(5));
    expect(works.result.hits.every((h) => h.area == Area.article), isTrue);
    expect(
        content.source.nodes
            .firstWhere((n) => n.entry.url.path == '/more')
            .area,
        Area.sidebar);
  });

  test(
      'paired cover and headline agree, sponsored and unrelated links stay out',
      () {
    final page =
        read('''<main><article itemtype="https://schema.org/BlogPosting">
    <a class="with-ads" href="/post"><img src="/art.jpg" alt="Field"></a>
    <header><h2 itemprop="headline"><a class="with-ads" href="/post">Field</a></h2></header>
    <a class="ad" href="/ad">Banner</a>
    <a rel="sponsored" href="/paid">Sponsored</a>
    </article></main>''');
    final urls = page.source.nodes
        .where((n) => n.entry.kind == Kind.album)
        .map((n) => n.entry.url.path)
        .toSet();
    expect(urls, {'/post'});
  });
  test('a sharing poster can precede landscape and portrait photos', () {
    final p =
        pick('''<head><meta property="og:image" content="/poster.jpg"></head>
    <main><article><div class="entry-content">
    <img src="/poster.jpg" width="600" height="900">
    <img src="/one.jpg" width="1600" height="1066">
    <img src="/two.jpg" width="1066" height="1600">
    <img src="/three.jpg" width="1066" height="1600">
    </div></article></main>''', inside: true);
    expect(
        p.rows[Kind.image]!
            .firstWhere((e) => e.entry.url.path == '/poster.jpg')
            .has('hint:front-cover'),
        isTrue);
  });

  test('a small sharing poster is skipped unless the reader selects it', () {
    final p = pick(
        '''<head><meta property="og:image" content="https://example.org/lead.jpg"></head>
    <main><article><div class="entry-content">
    <img src="/lead.jpg" width="600" height="900">
    ${repeat((i) => '<img src="/photos/$i.jpg" width="1066" height="1600">')}
    </div></article></main>''',
        inside: true);
    final rows = p.rows[Kind.image]!;
    final lead = rows.firstWhere((n) => n.entry.url.path == '/lead.jpg');
    final first = rows.firstWhere((n) => n.entry.url.path == '/photos/0.jpg');
    expect(lead.has('hint:front-cover'), isTrue);
    final selected = p.match(lead)!;
    expect(selected.items.first.url, lead.entry.url);
    final expected = List.generate(5, (i) => url.resolve('/photos/$i.jpg'));
    expect(p.match(first)!.items.map((item) => item.url), expected);
    expect(selected.withoutCover(p.page.source).items.map((item) => item.url),
        expected);
  });
}
