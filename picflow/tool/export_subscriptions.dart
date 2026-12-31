// Offline companion to replay_samples.dart. Output contains private URLs.
// dart tool/export_subscriptions.dart snapshot-dir > build/subscriptions.json
import 'dart:convert';
import 'dart:io';
import 'package:picflow/parser.dart';
import 'replay_samples.dart' as replay;

Set<int> passing(Map? result) {
  final samples = result?['samples'] as List? ?? [];
  return {
    for (final (i, s) in samples.indexed)
      if (s['ordered'] == true && s['expect'] == s['count']) i
  };
}

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Usage: dart tool/export_subscriptions.dart snapshot-dir');
    exitCode = 64;
    return;
  }
  replay.dir = args.single;
  replay.listingLimit = 6;
  replay.init();
  final output = <Map>[];
  final seen = <String>{};
  for (final (i, row) in replay.data.indexed) {
    final plans = <String, ReadPlan>{};
    final result = <String, dynamic>{};
    replay.cache.clear();
    replay.missing.clear();
    await replay.run(i, result, plans: plans);
    final auto = passing(result['auto']), guided = passing(result['guided']);
    final all = auto.union(guided);
    // An incomplete example set cannot establish a reusable collection.
    if (all.isEmpty || all.length != (row['samples'] as List).length) continue;
    if (!guided.containsAll(all) && !auto.containsAll(all)) {
      throw StateError('No single plan covers group ${i + 1}');
    }
    final mode = guided.containsAll(all) ? 'guided' : 'auto';
    final program = plans[mode]!.toJson();
    ReadPlan.decode(jsonDecode(jsonEncode(program)));
    final url = Uri.parse(row['url']);
    if (!seen.add(pageIdentity(url))) {
      throw StateError('Duplicate group ${i + 1}');
    }
    output.add({
      'url': url.toString(),
      'title': row['name'],
      'program': program,
      if (row['tags'] != null) 'tags': row['tags'],
    });
    stderr.writeln(jsonEncode([i + 1, mode, all.toList()..sort()]));
  }
  if (output.isEmpty) {
    stderr.writeln('No collection matched every supplied example.');
    exitCode = 1;
    return;
  }
  stdout.writeln(jsonEncode(output));
}
