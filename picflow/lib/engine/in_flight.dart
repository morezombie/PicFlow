part of 'scheduling.dart';

/// One transport and one completion callback per distinct resource. Only
/// live subscribers stay registered, even when a user scrolls back and
/// forth through a list while a single slow transfer is still in progress.
class InFlight<K, V> {
  final _open = <K, _Shared<V>>{};

  /// Begin a new cache generation without cancelling visible readers.
  /// An earlier task can still complete for its own subscribers, but new
  /// lookups cannot subscribe to that task or lose their replacement.
  void detach() => _open.clear();

  Future<V> join(
      K key, Priority priority, Future<V> Function(Cancellation) start,
      {Cancellation? cancel}) {
    if (cancel?.cancelled == true) return Future.error(const Abandoned());
    final current = _open[key];
    if (current != null) return current.watch(priority, cancel);

    late final _Shared<V> task;
    task = _Shared<V>(() {
      if (identical(_open[key], task)) _open.remove(key);
    });
    _open[key] = task;
    final result = task.watch(priority, cancel);
    unawaited(task.run(start));
    return result;
  }
}

class _Subscriber<T> {
  final result = Completer<T>();
  void Function()? detach, unbind, unwatch;
  void release() {
    detach?.call();
    unbind?.call();
    unwatch?.call();
    unwatch = null;
    detach = null;
    unbind = null;
  }
}

class _Shared<T> {
  final void Function() close;
  final control = Cancellation();
  final listeners = <_Subscriber<T>>{};
  _Shared(this.close);

  Future<T> watch(Priority priority, Cancellation? cancel) {
    final user = _Subscriber<T>();
    listeners.add(user);
    user.detach = cancel?.listen(() {
      if (!listeners.remove(user)) return;
      user.release();
      user.result.completeError(const Abandoned());
      if (listeners.isEmpty) {
        // A replacement consumer may arrive during cancellation.
        close();
        control.cancel();
      }
    });
    if (cancel != null) {
      user.unwatch = control.activity.listen(cancel.activity.update);
      user.unbind = cancel.onPromote(control.raise);
    }
    control.raise(priority);
    return user.result.future;
  }

  Future<void> run(Future<T> Function(Cancellation) start) async {
    try {
      control.check();
      final value = await start(control);
      close();
      for (final user in listeners) {
        user.release();
        user.result.complete(value);
      }
    } catch (error, stack) {
      close();
      for (final user in listeners) {
        user.release();
        if (!user.result.isCompleted) user.result.completeError(error, stack);
      }
    } finally {
      listeners.clear();
    }
  }
}
