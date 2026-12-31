import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:picflow/engine/document_input.dart';
import 'package:picflow/pages.dart';
import 'package:picflow/parser.dart';

void main() {
  final page = Uri.https('gallery.example', '/collection/');
  Source read(String markup) => indexDocument(page, markup);
  List<Entry> media(Source source, Kind kind) => source.nodes
      .map((node) => node.entry)
      .where((item) => item.kind == kind)
      .toList();

  group('Document input', () {
    test('a direct media URL is a terminal page without a document body', () {
      for (final (path, kind) in [
        ('/lake.jpg', Kind.image),
        ('/river.mp4', Kind.video),
        ('/trails.m3u8', Kind.video),
        ('/views.mpd', Kind.video)
      ]) {
        final url = page.resolve(path);
        final source = indexDocument(url, '');
        expect(media(source, kind).single.url, url);
      }
    });

    test('more than twenty images survive indexing, compilation and execution',
        () {
      final images = List.generate(73, (i) => '/photos/${1000 - i}.jpg');
      final source = read(
          '<main><article>${images.map((url) => '<img src="$url">').join()}</article></main>');
      final study = StudyPage.infer(source);
      final group = study.groups.firstWhere((g) => g.stage == Stage.pictures);
      final plan = Journey(study).select(group).compile();
      final restored = ReadPlan.decode(jsonDecode(jsonEncode(plan.toJson())));
      final result = buildPage((url: page, plan: restored), source);
      expect(result.entries.map((e) => e.url.path), images);
    });

    test('RSS enclosures keep publication order and a next link stays on site',
        () {
      final feed = read('''<rss version="2.0"><channel><title>Travel</title>
        <link rel="next" href="/feed/2"/>
        <link rel="next" href="https://unrelated.example/page/2"/>
        <item><title>West</title><enclosure type="image/jpeg" url="/west.jpg"/></item>
        <item><title>East</title><enclosure type="image/jpeg" url="/east.jpg"/></item>
        </channel></rss>''');
      expect(media(feed, Kind.image).map((e) => e.url.path),
          ['/west.jpg', '/east.jpg']);
      expect(feed.navigation.map((p) => p.url), [page.resolve('/feed/2')]);
    });

    test('Atom resolves an enclosure relative to its declared base', () {
      final feed = read('''<feed xml:base="/collections/"><title>Travel</title>
        <entry><title>River</title><link rel="enclosure" type="video/mp4" href="clip.mp4"/></entry>
        </feed>''');
      expect(media(feed, Kind.video).single.url.path, '/collections/clip.mp4');
    });

    test('an incomplete or restricted JSON response is not an empty album', () {
      expect(() => read('{"images":['), throwsFormatException);
      expect(
          () => read('{"requiresLogin":true}'),
          throwsA(isA<AccessNotice>()
              .having((e) => e.evidence, 'evidence', Evidence.denied)));
      expect(() => read('{"ok":false,"status":403}'),
          throwsA(isA<AccessNotice>()));
    });

    test('JSON media lists preserve the original order', () {
      final source = read(jsonEncode({
        'title': 'Travel',
        'images': [
          {'url': '/night.jpg', 'width': 900, 'height': 600},
          {'url': '/day.jpg', 'width': 850, 'height': 600}
        ]
      }));
      expect(media(source, Kind.image).map((e) => e.url.path),
          ['/night.jpg', '/day.jpg']);
    });
  });

  group('Video encodings', () {
    test('different video elements are not grouped as resolutions of one title',
        () {
      final source = read('''<article>
        <video poster="/cover.jpg"><source src="/river.mp4" type="video/mp4">
          <source src="/river.m3u8" type="application/vnd.apple.mpegurl"></video>
        <video controls src="/forest.webm"></video>
        </article>''');
      final films = media(source, Kind.video);
      expect(films, hasLength(2));
      expect(films.first.availableStreams.map((s) => s.url.path),
          containsAll(['/river.mp4', '/river.m3u8']));
      expect(films.last.availableStreams.single.url.path, '/forest.webm');
    });

    test(
        'adaptive and high resolution variants sort ahead of smaller duplicates',
        () {
      final stream = MovieSource.parse(page.resolve('/clip.m3u8'))!;
      final high = MovieSource.parse(page.resolve('/clip.mp4'), height: 1080)!;
      final low = MovieSource.parse(page.resolve('/small.mp4'), height: 360)!;
      final duplicate = MovieSource.parse(high.url, height: 480)!;
      expect(MovieSource.rank([low, duplicate, high, stream]),
          [stream, high, low]);
    });

    test('alternate query URLs are omitted when saving an extensionless stream',
        () {
      final main = MovieSource.parse(page.resolve('/live'),
          type: 'application/dash+xml')!;
      final other = MovieSource.parse(page.resolve('/other.mp4?expires=1'))!;
      final data = MovieSource.remember(main.url, [main, other]);
      final restored = MovieSource.restore(main.url, data);
      expect(restored.single.adaptive, isTrue);
      expect(restored.single.mime, main.mime);
      expect(jsonEncode(data), isNot(contains('expires')));
    });

    test('wrong content types and images are not playable streams', () {
      for (final type in [
        'text/html',
        'application/json',
        'image/webp',
        'audio/mpeg'
      ]) {
        expect(MovieSource.parse(page.resolve('/clip'), type: type), isNull);
      }
      expect(MovieSource.parse(page.resolve('/preview.jpg')), isNull);
    });
  });
}
