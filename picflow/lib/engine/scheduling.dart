import 'dart:async';
import 'dart:io';

part 'admission.dart';
part 'activity.dart';
part 'in_flight.dart';

enum Priority { opened, preview, visible, batch, speculative }

class Abandoned implements Exception {
  const Abandoned();
  @override
  String toString() => '已取消';
}

class Cancellation {
  final activity = ReadActivity();
  final _listeners = <void Function()>{};
  final _boosts = <void Function(Priority)>{};
  Priority _highest = Priority.speculative;
  void raise(Priority priority) {
    if (_cancelled || priority.index >= _highest.index) return;
    _highest = priority;
    for (final listener in _boosts.toList()) {
      listener(priority);
    }
  }

  void Function() onPromote(void Function(Priority) listener) {
    if (_cancelled) return () {};
    _boosts.add(listener);
    listener(_highest);
    return () => _boosts.remove(listener);
  }

  bool _cancelled = false;
  bool get cancelled => _cancelled;
  void check() {
    if (cancelled) throw const Abandoned();
  }

  void Function() listen(void Function() callback) {
    if (cancelled) {
      callback();
      return () {};
    }
    _listeners.add(callback);
    return () => _listeners.remove(callback);
  }

  /// End the wait immediately on cancellation, handling late errors and
  /// releasing resources that were still being opened.
  Future<T> bind<T>(Future<T> pending, {void Function(T)? release}) {
    final result = Completer<T>();
    final detach = listen(() {
      if (!result.isCompleted) result.completeError(const Abandoned());
    });
    pending.then<void>((value) {
      detach();
      if (result.isCompleted) {
        release?.call(value);
      } else {
        result.complete(value);
      }
    }, onError: (Object error, StackTrace stack) {
      detach();
      if (!result.isCompleted) result.completeError(error, stack);
    });
    return result.future;
  }

  void cancel() {
    if (cancelled) return;
    _cancelled = true;
    final pending = _listeners.toList();
    _listeners.clear();
    _boosts.clear();
    activity._listeners.clear();
    for (final callback in pending) {
      callback();
    }
  }
}

/// A server-requested cooldown belongs to one origin. No sensitive URL,
/// request headers or response body are retained in diagnostics.
class SiteCooldown implements Exception {
  final int status;
  final DateTime until;
  const SiteCooldown(this.status, this.until);
  bool get active => until.isAfter(DateTime.now());

  String get message {
    final wait =
        (until.difference(DateTime.now()).inMilliseconds / 1000).ceil();
    if (wait <= 0) return '网站暂停访问（$status），可重新尝试。';
    final text = wait < 60
        ? '$wait 秒'
        : wait < 3600
            ? '${(wait / 60).ceil()} 分钟'
            : '${(wait / 3600).ceil()} 小时';
    return '网站要求暂停请求（$status），约 $text 后再试。';
  }

  @override
  String toString() => message;
}

class _Job {
  final String origin;
  Priority priority;
  final Future<void> Function() execute;
  final void Function(Object error) fail;
  final DateTime created = DateTime.now();
  void Function()? detach;
  _Job(this.origin, this.priority, this.execute, this.fail);
}

// Admission lasts until decoding and projection finish. A cover grid
// cannot leave an unbounded backlog of downloaded HTML waiting for CPU.
final documentQueue = TaskQueue(limit: 4, perOrigin: 3);
final networkQueue =
    TaskQueue(limit: 8, perOrigin: 4, reserveFrom: Priority.visible);
final computeQueue = TaskQueue(limit: 2, perOrigin: 2);
