import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:picflow/engine/document_input.dart';
import 'package:picflow/parser.dart';
import 'package:picflow/reader.dart';

void main() {
  final page = Uri.parse('https://example.org/chapter/5');
  test('a status badge does not replace the title on a cover', () {
    final source = indexDocument(page, '''
    <main><article><a href="/comic/detail/123"><img src="/cover.jpg"
      alt="River" width="240" height="320"><span>已完结</span></a></article></main>''');
    expect(
        source.nodes
            .firstWhere((n) => n.entry.url.path == '/comic/detail/123')
            .entry
            .label,
        'River');
  });

  testWidgets('failed chapter images stay in the native reader for retry',
      (t) async {
    const browser = MethodChannel('local.picflow/browser');
    final calls = <MethodCall>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(browser,
        (call) async {
      calls.add(call);
      return null;
    });
    final items = List.generate(3, (i) {
      final url = Uri.parse('/media/$i.jpg');
      return Entry(url, url, 'Page $i', Kind.image);
    });
    var reads = 0;
    await t.pumpWidget(MaterialApp(
        home: Reader(items, 0, page,
            startAsStrip: true, onRead: (_) => reads++)));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('无效图片地址'), findsAtLeastNWidgets(2));
    expect(find.text('在网页中阅读'), findsNothing);
    expect(find.byType(Reader), findsOneWidget);
    expect(calls, isEmpty);
    expect(reads, 0);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 36));
  });
}
