part of 'scheduling.dart';

enum ReadStep { waiting, connecting, receiving, indexing }

typedef ReadUpdate = ({ReadStep step, int bytes});

/// A transient, address-free view of one operation. Observers may join a
/// download partway through. Throttle by bytes and elapsed time, not chunks.
class ReadActivity {
  Set<void Function(ReadUpdate)>? _observers;
  Set<void Function(ReadUpdate)> get _listeners => _observers ??= {};
  ReadUpdate? _last;
  DateTime? _sent;
  void Function() listen(void Function(ReadUpdate) listener) {
    _listeners.add(listener);
    final last = _last;
    if (last != null) listener(last);
    return () => _observers?.remove(listener);
  }

  void enter(ReadStep step) => update((step: step, bytes: 0));
  void received(int total) {
    if (total - (_last?.bytes ?? 0) < 4096) return;
    final sent = _sent;
    if (sent != null && DateTime.now().difference(sent).inMilliseconds < 250) {
      return;
    }
    update((step: ReadStep.receiving, bytes: total));
  }

  void update(ReadUpdate event) {
    if (_last == event) return;
    _last = event;
    _sent = DateTime.now();
    final listeners = _observers;
    if (listeners == null || listeners.isEmpty) return;
    for (final listener in listeners.toList()) {
      listener(event);
    }
  }
}
