import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../engine/outcome.dart';
import 'domain_vault.dart';

/// Observations only. Nothing here can change the URLs, archive membership,
/// examples or programs of the subscription library.
class ReportStore {
  final File file;
  Map<String, ReadReport> _rows = const {};
  ReportStore(Directory folder)
      : file = File('${folder.path}/read-reports.json');
  ReadReport? operator [](String id) => _rows[id];
  Future<void> load() async {
    try {
      if (!await file.exists()) return;
      _rows = await _read(file.path);
    } on Object {
      // Missing optional observations leave the original draft status.
      _rows = const {};
    }
  }

  /// Caller serializes commits with subscription mutations. Publish after
  /// the atomic rename. Removed program IDs disappear on the next flush.
  Future<void> save(
      Map<String, ReadReport> updates, Iterable<String> ids) async {
    if (updates.isEmpty) return;
    final next = <String, ReadReport>{};
    for (final id in ids) {
      final report = updates[id] ?? _rows[id];
      if (report != null) next[id] = report;
    }
    await _write(file.path, next);
    _rows = next;
  }
}

Future<Map<String, ReadReport>> _read(String path) => Isolate.run(() async {
      final data = jsonDecode(await File(path).readAsString()) as Map;
      final rows = <String, ReadReport>{};
      for (final entry in data.entries) {
        final report = ReadReport.decode(entry.value);
        if (report != null && entry.key is String) {
          rows[entry.key as String] = report;
        }
      }
      return rows;
    }, debugName: '读取状态');

Future<void> _write(String path, Map<String, ReadReport> reports) =>
    Isolate.run(() => replacePrivateText(File(path), jsonEncode(reports)),
        debugName: '写入状态');
