import 'dart:math' as math;
import 'dart:typed_data';

/// A layout hint from a small prefix of the *existing* image transfer.
/// Only the codec can establish actual dimensions and a successful display.
class PhotoExtent {
  static const _limit = 32768;
  Uint8List? _prefix;
  int _used = 0, _threshold = 32;
  bool _done = false;
  final void Function(double) publish;
  PhotoExtent(this.publish);

  void add(List<int> bytes) {
    if (_done) return;
    final buf = _prefix ??= Uint8List(_limit);
    final end = math.min(_limit, _used + bytes.length);
    buf.setRange(_used, end, bytes);
    _used = end;
    if (_used < _threshold) return;
    // A stream of tiny network packets cannot trigger a scan per packet.
    _threshold = math.min(_limit, _used * 2);
    final data = ByteData.sublistView(buf, 0, end);
    final hint = _read(data);
    if (hint != null || end == _limit) {
      _done = true;
      _prefix = null;
      if (hint != null && hint > 0) publish(hint);
    }
  }

  static double _ratio(int width, int height) {
    if (width < 8 || height < 8 || width > 100000 || height > 100000) return 0;
    return (width / height).clamp(.025, 8.0).toDouble();
  }

  // null needs more bytes. Zero asks the caller to defer to the codec.
  static double? _read(ByteData data) {
    final magic = data.getUint32(0);
    if (magic == 0x89504e47 && data.getUint32(12) == 0x49484452) {
      return _ratio(data.getUint32(16), data.getUint32(20));
    }
    if (magic == 0x47494638) {
      return _ratio(
          data.getUint16(6, Endian.little), data.getUint16(8, Endian.little));
    }
    if (magic == 0x52494646 && data.getUint32(8) == 0x57454250) {
      switch (data.getUint32(12)) {
        case 0x56503858: // VP8X
          int size(int offset) =>
              1 + (data.getUint32(offset, Endian.little) & 0xffffff);
          return _ratio(size(24), size(27));
        case 0x56503820: // VP8
          return _ratio(data.getUint16(26, Endian.little) & 0x3fff,
              data.getUint16(28, Endian.little) & 0x3fff);
        case 0x5650384c: // VP8L
          final bits = data.getUint32(21, Endian.little);
          return _ratio((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1);
      }
    }
    if (magic >> 16 != 0xffd8) return 0;
    var start = 2;
    var swap = false;
    while (start + 4 <= data.lengthInBytes) {
      if (data.getUint8(start) != 0xff) return 0;
      final tag = data.getUint8(start + 1);
      if (tag == 0xff) {
        start++;
        continue;
      }
      if (tag == 0xda || tag == 0xd9) return 0;
      final length = data.getUint16(start + 2);
      if (length < 2) return 0;
      final end = start + 2 + length;
      if (end > data.lengthInBytes) return null;
      if (tag == 0xe1 &&
          length >= 16 &&
          data.getUint32(start + 4) == 0x45786966) {
        swap = _rotated(data, start + 10, end);
      }
      if (tag >= 0xc0 && tag <= 0xc3 && length >= 8) {
        final w = data.getUint16(start + 7), h = data.getUint16(start + 5);
        return swap ? _ratio(h, w) : _ratio(w, h);
      }
      start = end;
    }
    return null;
  }

  static bool _rotated(ByteData data, int base, int end) {
    final order = data.getUint16(base) == 0x4949 ? Endian.little : Endian.big;
    if (data.getUint16(base + 2, order) != 42) return false;
    final at = base + data.getUint32(base + 4, order);
    if (at + 2 > end) return false;
    final count = math.min(data.getUint16(at, order), 128);
    for (var i = 0; i < count; i++) {
      final key = at + 2 + i * 12;
      if (key + 12 > end) break;
      if (data.getUint16(key, order) != 0x112 ||
          data.getUint16(key + 2, order) != 3 ||
          data.getUint32(key + 4, order) != 1) continue;
      final orientation = data.getUint16(key + 8, order);
      return orientation >= 5 && orientation <= 8;
    }
    return false;
  }
}
