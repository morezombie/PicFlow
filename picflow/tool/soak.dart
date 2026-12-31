// Offline exercise for admission, cancellation, indexing and page order.
// dart tool/soak.dart [number-of-rounds] [first-seed]
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:picflow/pages.dart';
import 'package:picflow/parser.dart';

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

Future<int> exercise(int seed) async {
  final random = Random(seed);
  final queue =
      TaskQueue(limit: 5, perOrigin: 2, reserveFrom: Priority.visible);
  final active = <String, int>{};
  final jobs = <Future<void>>[];
  var total = 0;
  final count = 24 + random.nextInt(48);
  final origins = 2 + random.nextInt(5);
  for (var i = 0; i < count; i++) {
    final uri = Uri.https('site${random.nextInt(origins)}.example', '/item/$i');
    final signal = Cancellation();
    final priority = Priority.values[random.nextInt(Priority.values.length)];
    final latency = Duration(milliseconds: 12 + random.nextInt(125));
    final action = random.nextInt(6);
    jobs.add(queue.run(uri, priority, () async {
      total++;
      active.update(uri.origin, (v) => v + 1, ifAbsent: () => 1);
      try {
        check(total <= queue.limit, 'Exceeded global limit');
        check(active[uri.origin]! <= queue.perOrigin, 'Exceeded origin limit');
        await Future<void>.delayed(latency);
        signal.check();
      } finally {
        total--;
        active.update(uri.origin, (v) => v - 1);
      }
    }, cancel: signal).onError<Abandoned>((_, __) {
      check(signal.cancelled, 'Cancelled without signal');
    }));
    if (action == 0) {
      signal.cancel();
    } else if (action == 1) {
      Timer(const Duration(milliseconds: 20), signal.cancel);
    } else if (action == 2) {
      signal.raise(Priority.opened);
    }
  }
  await Future.wait(jobs).timeout(const Duration(seconds: 30));
  check(total == 0 && active.values.every((n) => n == 0), 'Leaked slot');

  final root = Uri.https('gallery.example', '/exhibits/$seed');
  final size = 5 + random.nextInt(100);
  final pages = 2 + random.nextInt(7);
  final sequence = FeedSequence();
  final expected = <Uri>{};
  ReadPlan? plan;
  for (var i = 0; i < pages; i++) {
    final url = root.replace(queryParameters: {'page': '${i + 1}'});
    final start = i * (size - 2);
    final items = List.generate(size, (index) => '/media/${index + start}.jpg');
    final source = await parseSource(url,
        '<main><article>${items.map((src) => '<img src="$src">').join()}</article></main>');
    if (plan == null) {
      final page = StudyPage.infer(source);
      final learned = Journey(page).select(page.groups.first).compile();
      plan = ReadPlan.decode(jsonDecode(jsonEncode(learned.toJson())));
    }
    final result = buildPage((url: url, plan: plan), source);
    sequence.append(url, result, (entries) => entries);
    expected.addAll(items.map(url.resolve));
  }
  check(sequence.entries.map((e) => e.url).join('\n') == expected.join('\n'),
      'Order changed or a page was lost');
  return count;
}

Future<void> main(List<String> args) async {
  final rounds = args.isEmpty ? 5 : int.parse(args.first);
  final first = args.length < 2 ? 1 : int.parse(args[1]);
  if (rounds < 1 || args.length > 2) {
    throw ArgumentError('Usage: dart tool/soak.dart [rounds] [first-seed]');
  }
  var jobs = 0;
  final elapsed = Stopwatch()..start();
  for (var n = 0; n < rounds; n++) {
    final seed = first + n;
    try {
      jobs += await exercise(seed);
    } catch (_) {
      stderr.writeln('Reproduce with dart tool/soak.dart 1 $seed');
      rethrow;
    }
    if (n == 0 || (n + 1) % 20 == 0 || n + 1 == rounds) {
      stdout.writeln('round=${n + 1} seed=$seed jobs=$jobs '
          'elapsed=${elapsed.elapsed.inSeconds}s rss=${ProcessInfo.currentRss ~/ 1048576}MiB');
    }
  }
}
