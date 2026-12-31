import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:picflow/brand.dart';

void main() {
  testWidgets('logo shows the installed version and closes on a small screen',
      (tester) async {
    PackageInfo.setMockInitialValues(
        appName: '图流',
        packageName: 'local.picflow',
        version: '9.8.7',
        buildNumber: '123',
        buildSignature: '');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(appBar: AppBar(title: const BrandButton()))));
    await tester.tap(find.byTooltip('查看版本号'));
    await tester.pumpAndSettle();
    expect(find.textContaining('9.8.7'), findsOneWidget);
    expect(find.textContaining('构建 123'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.textContaining('9.8.7'), findsNothing);
  });
}
