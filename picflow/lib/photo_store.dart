import 'dart:typed_data';
import 'package:flutter/widgets.dart';
import 'parser.dart';
import 'engine/photo_extent.dart';

typedef _AssetKey = ({Uri url, String origin});
typedef _StoredPhoto = ({Uint8List bytes, DateTime expires, CacheHint policy});

// Keep compressed originals briefly so opening a preview avoids a second request.
class PhotoStore with WidgetsBindingObserver {
  final _intrinsic = Expando<Size>();
  Size? dimensions(Uint8List bytes) => _intrinsic[bytes];
  void measured(Uint8List bytes, Size size) => _intrinsic[bytes] = size;
  final _cache = <_AssetKey, _StoredPhoto>{};
  int _epoch = 0;
  final _listeners = <_AssetKey, Set<ValueChanged<double>>>{};
  void listenForExtent(
      Uri url, Uri ref, Cancellation life, ValueChanged<double> report) {
    final key = _key(url, ref);
    (_listeners[key] ??= {}).add(report);
    life.listen(() {
      final current = _listeners[key];
      current?.remove(report);
      if (current?.isEmpty == true) _listeners.remove(key);
    });
  }

  _AssetKey _key(Uri url, Uri ref) => (url: url, origin: ref.origin);
  final _active = InFlight<({Uri url, String origin}), Uint8List>();
  int _size = 0;
  bool _watching = false;

  // Subscribe once for the shared store, not once per visible grid cell.
  void _watchMemory() {
    if (_watching) return;
    WidgetsBinding.instance.addObserver(this);
    _watching = true;
  }

  @override
  void didHaveMemoryPressure() => clear();
  void clear() {
    _epoch++;
    _active.detach();
    _cache.clear();
    _size = 0;
  }

  Size? cachedSize(Uri url, Uri ref) {
    final bytes = _lookup(url, ref, promote: false);
    return bytes == null ? null : _intrinsic[bytes];
  }

  Uint8List? peek(Uri url, Uri ref) => _lookup(url, ref, promote: true);

  Uint8List? _lookup(Uri url, Uri ref, {required bool promote}) {
    if (_cache.isEmpty || !valid(ref)) return null;
    final key = _key(url, ref);
    final hit = _cache[key];
    if (hit == null) return null;
    if (!DateTime.now().isBefore(hit.expires)) {
      if (hit.policy.validators == null) evict(url, ref);
      return null;
    }
    if (promote) {
      _cache.remove(key);
      _cache[key] = hit;
    }
    return hit.bytes;
  }

  // Use actual decoded dimensions when available. Both axes must cover
  // the tile after cropping. Inspecting a candidate must not renew its LRU.
  Uri? suitable(Entry item, Uri ref, int width, int height) {
    if (_cache.isEmpty || width <= 0 || height <= 0) return null;
    Uri? best;
    var pixels = double.infinity;
    for (final uri in _variants(item)) {
      final size = cachedSize(uri, ref);
      if (size == null || size.width < width || size.height < height) continue;
      final cost = size.width * size.height;
      if (cost >= pixels) continue;
      pixels = cost;
      best = uri;
    }
    return best;
  }

  Iterable<Uri> _variants(Entry item) => {
        item.cover,
        if (item.original != null) item.original!,
        if (item.kind == Kind.image) item.url,
        if (item.linkedThumbnail != null) item.linkedThumbnail!,
        ...item.renditions.choices.map((r) => r.url)
      };

  Uint8List? previous(Entry item, Uri ref) {
    if (_cache.isEmpty) return null;
    Uri? best;
    double area = -1;
    for (final uri in _variants(item)) {
      final bytes = _lookup(uri, ref, promote: false);
      if (bytes == null) continue;
      final size = _intrinsic[bytes];
      final cost = size == null ? 0.0 : size.width * size.height;
      if (cost <= area) continue;
      area = cost;
      best = uri;
    }
    return best == null ? null : peek(best, ref);
  }

  Future<Uint8List> fetch(Uri url, Uri ref,
      {Priority priority = Priority.visible, Cancellation? cancel}) {
    cancel?.check();
    _watchMemory();
    final hit = peek(url, ref);
    if (hit != null) return Future.value(hit);
    if (!valid(url) || !valid(ref)) {
      return Future.error(const FormatException('无效图片地址'));
    }
    return _active.join((url: url, origin: ref.origin), priority,
        (control) => _download(url, ref, control, priority),
        cancel: cancel);
  }

  Future<Uint8List> _download(
      Uri url, Uri ref, Cancellation cancel, Priority priority) async {
    final epoch = _epoch;
    final asset = _key(url, ref);
    final hints = _listeners.containsKey(asset)
        ? PhotoExtent((ratio) {
            if (cancel.cancelled || epoch != _epoch) return;
            final active = _listeners[asset]?.toList();
            if (active != null) {
              for (final callback in active) {
                callback(ratio);
              }
            }
          })
        : null;
    // Stale bytes stay inaccessible to previews and readers until the origin
    // confirms the exact representation, scoped by the referring origin.
    final stale = _cache[asset];
    final response = await gateway.get(url, Resource.photo,
        previous: stale?.policy.validators,
        priority: priority,
        ref: ref,
        cancel: cancel,
        onImageChunk: hints?.add);
    cancel.check();
    final data = response.unchanged ? stale!.bytes : response.bytes;
    if (epoch == _epoch) evict(url, ref);
    final first = data.take(64).firstWhere(
        (b) => b != 9 && b != 10 && b != 13 && b != 32,
        orElse: () => 0);
    if (first == 0x3c || first == 0x7b) {
      throw const FormatException('原站未返回可显示的图片');
    }
    final policy = response.unchanged
        ? response.cache.restrict(stale!.policy)
        : response.cache;
    if (epoch == _epoch &&
        !policy.noStore &&
        (policy.freshness != Duration.zero || policy.validators != null)) {
      _size += data.length;
      final seconds = policy.freshness?.inSeconds ?? 900;
      _cache[asset] = (
        policy: policy,
        bytes: data,
        expires:
            DateTime.now().add(Duration(seconds: seconds.clamp(0, 900).toInt()))
      );
      while (_size > 36000000 || _cache.length > 600) {
        _size -= _cache.remove(_cache.keys.first)!.bytes.length;
      }
    }
    return data;
  }

  void evict(Uri url, Uri ref, {Uint8List? ifCurrent}) {
    final key = _key(url, ref);
    if (ifCurrent != null && !identical(_cache[key]?.bytes, ifCurrent)) return;
    _size -= _cache.remove(key)?.bytes.length ?? 0;
  }
}

final photos = PhotoStore();
