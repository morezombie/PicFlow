import 'dart:convert';
import 'dart:typed_data';

/// Encoding selection is independent of the HTTP client. Sniff at most the
/// document preamble on the caller isolate. Decode the body in the page job.
class DocumentText {
  static final _charsetHint = RegExp(
      r'''<meta\s+[^>]{0,400}?\bcharset\s*=\s*["']?\s*([\w.-]{2,36})''',
      caseSensitive: false);
  static final _xmlHint = RegExp(
      r'''^\s*<\?xml\s+[^>]{0,200}encoding\s*=\s*["']([\w.-]{2,36})["']''',
      caseSensitive: false);
  static final _data = RegExp(r'^(?:application|text)/(?:[\w.-]+\+)?json$');
  static const aliases = <String, String>{
    'unicode-1-1-utf-8': 'utf-8',
    'utf8': 'utf-8',
    'utf16': 'utf-16',
    'utf16le': 'utf-16le',
    'utf16be': 'utf-16be',
    'cp1252': 'windows-1252',
    'latin1': 'windows-1252',
    'latin-1': 'windows-1252',
    'iso8859-1': 'windows-1252',
    'iso_8859-1': 'windows-1252',
    'iso-8859-1': 'windows-1252',
    'us-ascii': 'utf-8',
    'ascii': 'utf-8'
  };
  static const _supported = {
    'utf-16',
    'utf-16le',
    'utf-16be',
    'utf-8',
    'windows-1252'
  };
  static bool portable(String encoding) => _supported.contains(encoding);

  static String encoding(Uint8List bytes, {String? declaration, String? mime}) {
    if (bytes.length >= 3 &&
        bytes[0] == 239 &&
        bytes[1] == 187 &&
        bytes[2] == 191) return 'utf-8';
    if (bytes.length >= 2) {
      if (bytes[0] == 0xff && bytes[1] == 0xfe) return 'utf-16le';
      if (bytes[0] == 0xfe && bytes[1] == 0xff) return 'utf-16be';
    }
    if (bytes.length >= 4) {
      if (bytes[0] == 0 && bytes[1] == 60 && bytes[2] == 0 && bytes[3] == 63) {
        return 'utf-16be';
      }
      if (bytes[0] == 60 && bytes[1] == 0 && bytes[2] == 63 && bytes[3] == 0) {
        return 'utf-16le';
      }
    }
    final value = declaration?.trim().toLowerCase() ?? '';
    final explicit = aliases[value] ?? value;
    if (explicit.isNotEmpty && explicit != 'windows-1252') return explicit;
    // A JSON field can itself contain HTML. Its meta tags describe the
    // field's contents, never the transport encoding of the outer JSON.
    if (_data.hasMatch(mime ?? '')) return 'utf-8';
    final prefix = latin1.decode(
        Uint8List.sublistView(bytes, 0, bytes.length.clamp(0, 4096).toInt()));
    final input = prefix.trimLeft();
    if (input.startsWith('{') || input.startsWith('[')) return 'utf-8';
    final xml = _xmlHint.firstMatch(prefix)?[1];
    final end = prefix.toLowerCase().indexOf('</head');
    final hint = xml ??
        _charsetHint
            .firstMatch(end < 0 ? prefix : prefix.substring(0, end))?[1];
    if (hint != null) {
      final name = hint.toLowerCase();
      if (name.startsWith('utf-16') && xml == null) return 'utf-8';
      return aliases[name] ?? name;
    }
    return explicit.isEmpty ? 'utf-8' : explicit;
  }

  static const _extension = [
    0x20ac,
    0x81,
    0x201a,
    0x192,
    0x201e,
    0x2026,
    0x2020,
    0x2021,
    0x2c6,
    0x2030,
    0x160,
    0x2039,
    0x152,
    0x8d,
    0x17d,
    0x8f,
    0x90,
    0x2018,
    0x2019,
    0x201c,
    0x201d,
    0x2022,
    0x2013,
    0x2014,
    0x2dc,
    0x2122,
    0x161,
    0x203a,
    0x153,
    0x9d,
    0x17e,
    0x178
  ];

  static String decode(Uint8List bytes, String encoding) {
    if (encoding == 'windows-1252') {
      final codes = Uint16List(bytes.length);
      for (var i = 0; i < bytes.length; i++) {
        final b = bytes[i];
        codes[i] = b >= 0x80 && b < 0xa0 ? _extension[b - 0x80] : b;
      }
      return String.fromCharCodes(codes);
    }
    if (encoding.startsWith('utf-16')) {
      if (bytes.length.isOdd) throw const FormatException('网页文字数据不完整。');
      final order = encoding == 'utf-16be' ? Endian.big : Endian.little;
      final data = ByteData.sublistView(bytes);
      final skip =
          bytes.length >= 2 && data.getUint16(0, order) == 0xfeff ? 1 : 0;
      if (order == Endian.host && bytes.offsetInBytes.isEven) {
        return String.fromCharCodes(Uint16List.sublistView(bytes), skip);
      }
      final units = Uint16List(bytes.length ~/ 2);
      for (var i = skip; i < units.length; i++) {
        units[i] = data.getUint16(i * 2, order);
      }
      return String.fromCharCodes(units, skip);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }
}
