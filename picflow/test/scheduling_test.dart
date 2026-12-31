import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:picflow/engine/scheduling.dart';
import 'package:picflow/engine/transport.dart';

void main() {
  final a = Uri.https('gallery.example', '/a');
  final b = Uri.https('other.example', '/b');

  test('background work leaves capacity for a user opening the same site',
      () async {
    final queue =
        TaskQueue(limit: 3, perOrigin: 2, reserveFrom: Priority.visible);
    final held = Completer<void>();
    final started = <int>[];
    Future<void> submit(Uri site, int id, Priority priority) =>
        queue.run(site, priority, () async {
          started.add(id);
          await held.future;
        });
    final jobs = [
      submit(a, 1, Priority.batch),
      submit(a, 2, Priority.visible),
      submit(b, 3, Priority.speculative),
      submit(a, 4, Priority.opened)
    ];
    expect(started, [1, 3, 4]);
    held.complete();
    await Future.wait(jobs);
    expect(started, [1, 3, 4, 2]);
  });

  test('promotion reorders the queue and a cancelled waiter never runs',
      () async {
    final queue = TaskQueue(limit: 1, perOrigin: 1);
    final gate = Completer<void>();
    final active = queue.run(a, Priority.opened, () => gate.future);
    final cancelled = Cancellation();
    final raised = Cancellation();
    final order = <int>[];
    Future<void> submit(int id, Cancellation? signal) =>
        queue.run(a, Priority.batch, () async {
          order.add(id);
        }, cancel: signal);
    final first = submit(1, null);
    final dropped =
        expectLater(submit(2, cancelled), throwsA(isA<Abandoned>()));
    final last = submit(3, raised);
    cancelled.cancel();
    raised.raise(Priority.opened);
    gate.complete();
    await Future.wait([first, dropped, last, active]);
    expect(order, [3, 1]);
  });

  test('rate limits reject waiting jobs for just one origin', () async {
    final queue = TaskQueue(limit: 1, perOrigin: 1);
    final gate = Completer<void>();
    final active = queue.run(a, Priority.opened, () => gate.future);
    final waiting = expectLater(queue.run(a, Priority.preview, () async => 1),
        throwsA(isA<SiteCooldown>()));
    final other = queue.run(b, Priority.preview, () async => 2);
    final cooldown = queue.delay(a, 429, '60');
    expect(cooldown.active, isTrue);
    expect(queue.delay(a, 429, '1'), same(cooldown));
    await expectLater(
        queue.run(a, Priority.opened, () async => 3), throwsA(same(cooldown)));
    gate.complete();
    await active;
    await waiting;
    expect(await other, 2);
  });

  test('a failed job releases its slot and preserves the failure type',
      () async {
    final queue = TaskQueue(limit: 1, perOrigin: 1);
    await expectLater(
        queue.run<void>(a, Priority.opened, () async {
          throw const FormatException('unreadable');
        }),
        throwsFormatException);
    expect(await queue.run(a, Priority.batch, () async => 42), 42);
  });

  test('coalesced reads release only the subscriber that cancelled', () async {
    final group = InFlight<Uri, int>();
    final gate = Completer<int>();
    final one = Cancellation(), two = Cancellation();
    late Cancellation control;
    final priorities = <Priority>[];
    var starts = 0;
    Future<int> read(Cancellation worker) {
      control = worker;
      starts++;
      worker.onPromote(priorities.add);
      return gate.future;
    }

    final first = expectLater(
        group.join(a, Priority.speculative, read, cancel: one),
        throwsA(isA<Abandoned>()));
    final second = group.join(a, Priority.opened, read, cancel: two);
    one.cancel();
    await first;
    expect(control.cancelled, isFalse);
    expect(priorities.last, Priority.opened);
    gate.complete(42);
    expect(await second, 42);
    expect(starts, 1);
  });

  test(
      'the last departing subscriber cancels work and permits an immediate retry',
      () async {
    final group = InFlight<int, int>();
    final signal = Cancellation();
    final gate = Completer<int>();
    late Cancellation control;
    final gone = expectLater(
        group.join(1, Priority.opened, (worker) {
          control = worker;
          return gate.future;
        }, cancel: signal),
        throwsA(isA<Abandoned>()));
    signal.cancel();
    expect(control.cancelled, isTrue);
    expect(await group.join(1, Priority.opened, (_) async => 2), 2);
    gate.complete(1);
    await gone;
  });

  test('an older generation cannot remove a replacement shared request',
      () async {
    final group = InFlight<int, int>();
    final old = Completer<int>(), current = Completer<int>();
    final first = group.join(1, Priority.visible, (_) => old.future);
    group.detach();
    final second = group.join(1, Priority.visible, (_) => current.future);
    old.complete(1);
    expect(await first, 1);
    final third = group.join(1, Priority.opened, (_) async => 3);
    current.complete(2);
    expect(await Future.wait([second, third]), [2, 2]);
  });

  test('abandoned work cannot publish a stale index and retry can finish',
      () async {
    const markup = '<main><img src="/lake.jpg"></main>';
    final cancel = Cancellation();
    final work = parseSource(a, markup, cancel: cancel);
    final error = expectLater(work, throwsA(isA<Abandoned>()));
    cancel.cancel();
    await error;
    expect((await parseSource(a, markup)).url, a);
  });
}
