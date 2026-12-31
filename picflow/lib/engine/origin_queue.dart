import 'dart:collection';

/// One in-flight item per publisher. A long list from a single site waits
/// its turn behind other origins after each item. Waiting is local; a pause
/// never reserves a network slot or delays work for another site.
class OriginQueue {
  final int concurrency;
  final Set<String> paused;
  OriginQueue({required this.concurrency, Set<String>? paused})
      : assert(concurrency > 0),
        paused = paused ?? <String>{};

  Future<void> drain(
    Iterable<String> keys, {
    required Future<bool> Function(String key) process,
    required void Function(String key) defer,
    required bool Function() stopped,
  }) async {
    final groups = <String, Queue<String>>{};
    for (final key in keys) {
      (groups[Uri.parse(key).origin] ??= Queue<String>()).addLast(key);
    }
    final ready = Queue.of(groups.keys);
    Future<void> worker() async {
      while (!stopped() && ready.isNotEmpty) {
        final origin = ready.removeFirst();
        final group = groups[origin]!;
        if (!paused.contains(origin)) {
          final key = group.removeFirst();
          if (await process(key)) paused.add(origin);
        }
        if (stopped()) return;
        if (paused.contains(origin)) {
          while (group.isNotEmpty && !stopped()) {
            defer(group.removeFirst());
          }
        } else if (group.isNotEmpty) {
          ready.addLast(origin);
        }
      }
    }

    await Future.wait(List.generate(concurrency, (_) => worker()));
  }
}
