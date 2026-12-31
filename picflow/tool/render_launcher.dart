// Run with ./flutterw test tool/render_launcher.dart after editing FlowMark.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:picflow/brand.dart';

Future<Uint8List> render(int size,
    {bool adaptive = false, bool rounded = true}) async {
  final recorder = PictureRecorder();
  FlowMark(adaptive: adaptive, rounded: rounded)
      .paint(Canvas(recorder), Size.square(size.toDouble()));
  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  try {
    final data = (await image.toByteData(format: ImageByteFormat.png))!;
    return Uint8List.sublistView(data);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

Future<void> appleCatalog(String platform) async {
  final root = '$platform/Runner/Assets.xcassets/AppIcon.appiconset';
  final manifest = jsonDecode(File('$root/Contents.json').readAsStringSync());
  final sizes = <String, int>{};
  for (final row in manifest['images']) {
    final scale = int.parse((row['scale'] as String).split('x').first);
    final points = double.parse((row['size'] as String).split('x').first);
    final filename = row['filename'] as String;
    if (!RegExp(r'^[\w.@-]+\.png$').hasMatch(filename)) {
      throw const FormatException('Invalid icon filename');
    }
    sizes[filename] = (points * scale).round();
  }
  for (final entry in sizes.entries) {
    final bytes = await render(entry.value, rounded: platform != 'ios');
    File('$root/${entry.key}').writeAsBytesSync(bytes);
  }
  if (platform == 'ios') {
    final result = Process.runSync('xcrun', [
      'swift',
      'tool/opaque_icons.swift',
      for (final name in sizes.keys) '$root/$name'
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
  }
}

// An ICO contains a directory followed by one PNG per supported size.
Future<void> windowsIcon() async {
  const sizes = [16, 24, 32, 48, 64, 128, 256];
  final table = ByteData(6 + sizes.length * 16)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, sizes.length, Endian.little);
  final images = BytesBuilder();
  for (final (i, size) in sizes.indexed) {
    final bytes = await render(size);
    final row = 6 + i * 16;
    final dimension = size == 256 ? 0 : size;
    table
      ..setUint8(row, dimension)
      ..setUint8(row + 1, dimension)
      ..setUint16(row + 4, 1, Endian.little)
      ..setUint16(row + 6, 32, Endian.little)
      ..setUint32(row + 8, bytes.length, Endian.little)
      ..setUint32(row + 12, table.lengthInBytes + images.length, Endian.little);
    images.add(bytes);
  }
  File('windows/runner/resources/app_icon.ico').writeAsBytesSync([
    ...Uint8List.sublistView(table),
    ...images.takeBytes(),
  ]);
}

void main() {
  test('export Android launcher icons', () async {
    const root = 'android/app/src/main/res';
    for (final density in {
      'mdpi': 1.0,
      'hdpi': 1.5,
      'xhdpi': 2.0,
      'xxhdpi': 3.0,
      'xxxhdpi': 4.0
    }.entries) {
      for (final adaptive in [false, true]) {
        final size = ((adaptive ? 108 : 48) * density.value).round();
        final name = adaptive ? 'flow_foreground' : 'ic_launcher';
        File('$root/mipmap-${density.key}/$name.png')
            .writeAsBytesSync(await render(size, adaptive: adaptive));
      }
    }
  });
  test('export Apple platform icons', () async {
    await appleCatalog('ios');
    await appleCatalog('macos');
  },
      skip: Platform.isMacOS
          ? false
          : 'Apple icons require the macOS Swift toolchain.');
  test('export Windows application icon', windowsIcon);
}
