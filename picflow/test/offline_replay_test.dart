import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:picflow/parser.dart';

import '../tool/replay_samples.dart' as replay;

void main() {
  test('an offline example supports both guided and automatic selection',
      () async {
    final root = await Directory.systemTemp.createTemp('picflow-snapshots-');
    addTearDown(() => root.delete(recursive: true));
    final pages = await Directory('${root.path}/html').create();
    final index = <List>[];
    final album = Uri.https('gallery.example', '/albums/');
    final samples = <Map>[];
    Future<void> save(Uri address, String html) async {
      final file = '${index.length}.html';
      index.add([address.toString(), file, 200, address.toString(), true]);
      await File('${pages.path}/$file').writeAsString(html);
    }

    final cards = StringBuffer();
    for (var i = 0; i < 6; i++) {
      final entry = album.resolve('/work/$i');
      cards.write(
          '<article><a href="/work/$i"><img src="/covers/$i.png"><h2>Trip $i</h2></a></article>');
      final images = [
        for (var j = 0; j < 6; j++)
          {'url': album.resolve('/photos/$i/$j.jpg').toString()}
      ];
      samples.add({
        'url': entry.toString(),
        'images': images,
        'image_links': images.length
      });
      await save(
          entry,
          '<title>Trip $i</title><main><article>'
          '${images.map((e) => '<img src="${e['url']}" width="1024" height="768">').join()}'
          '</article></main>');
    }
    await save(album, '<title>Travel</title><main>$cards</main>');
    await File('${root.path}/samples.json').writeAsString(jsonEncode([
      {'url': album.toString(), 'name': 'Travel', 'samples': samples}
    ]));
    await File('${root.path}/fixed.jsonl')
        .writeAsString(index.map(jsonEncode).join('\n'));
    replay.dir = root.path;
    replay.listingLimit = 6;
    replay.init();
    final result = <String, dynamic>{};
    final plans = <String, ReadPlan>{};
    await replay.run(0, result, plans: plans);
    for (final mode in ['auto', 'guided']) {
      expect(plans[mode]?.levels, hasLength(2), reason: '$mode: $result');
      final rows = result[mode]['samples'] as List;
      expect(rows, hasLength(samples.length));
      for (final sample in rows) {
        expect(sample['ordered'], isTrue);
        expect(sample['count'], sample['expect']);
      }
    }
    expect(replay.missing, isEmpty);
  });

  test('snapshot records only accept local regular files', () async {
    final root = await Directory.systemTemp.createTemp('picflow-snapshots-');
    addTearDown(() => root.delete(recursive: true));
    for (final name in [
      '',
      '..',
      '../page.html',
      '/page.html',
      r'a\b.html',
      'missing'
    ]) {
      expect(() => replay.snapshotFile(root, name), throwsFormatException);
    }
    final item = await File('${root.path}/page.html').create();
    expect(replay.snapshotFile(root, 'page.html').path, item.path);
    if (!Platform.isWindows) {
      await Link('${root.path}/copy.html').create(item.path);
      expect(
          () => replay.snapshotFile(root, 'copy.html'), throwsFormatException);
    }
  });
}
