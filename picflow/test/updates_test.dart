import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:picflow/updates.dart';

void main() {
  final data = {
    'code': 41,
    'version': '0.13.0',
    'notes': 'Updated',
    'size': 3,
    'sha256': sha256.convert([1, 2, 3]).toString()
  };
  final release = Release.parse(jsonEncode(data));
  test('only a higher build number can be installed', () {
    expect(release.newerThan(40), isTrue);
    expect(release.newerThan(41), isFalse);
    expect(release.newerThan(42), isFalse);
  });
  test('invalid manifests are refused before downloading', () {
    for (final invalid in [
      {'size': 0},
      {'size': 300000000},
      {'code': -1},
      {'sha256': 'bad'},
      {'version': 'http://invalid.test/'}
    ]) {
      expect(() => Release.parse(jsonEncode({...data, ...invalid})),
          throwsFormatException);
    }
  });
  test('rejects a truncated or tampered download', () async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/package');
    for (final bytes in [
      [1, 2],
      [3, 2, 1],
      [1, 2, 3]
    ]) {
      await file.writeAsBytes(bytes);
      expect(await release.valid(file), bytes.first == 1 && bytes.length == 3);
    }
  });
  testWidgets('telemetry starts disabled and updates require a tap',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () => showUpdateSettings(context, release),
                child: const Text('Open')))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('安装更新'), findsOneWidget);
    expect(
        tester
            .widgetList<SwitchListTile>(find.byType(SwitchListTile))
            .last
            .value,
        isFalse);
    expect(Updates.enabled, isFalse);
  });
}
