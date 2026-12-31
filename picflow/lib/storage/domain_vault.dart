import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

/// A domain backup never contains a path, a query, a title or a rule.
/// Keep www and other subdomains separate; the same publisher can delegate them.
class DomainList {
  final List<String> hosts;
  final int skipped;
  const DomainList.empty()
      : hosts = const [],
        skipped = 0;

  DomainList._(Set<String> values, {this.skipped = 0})
      : hosts = List.unmodifiable(values.toList()..sort());

  static final _labels = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  static String? _host(String value) {
    try {
      return _parseHost(value);
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  static String? _parseHost(String value) {
    if (value.isEmpty || value.length > 8192) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty ||
        uri.scheme != 'https' && uri.scheme != 'http') return null;
    var host = uri.host.toLowerCase();
    if (host.endsWith('.')) host = host.substring(0, host.length - 1);
    if (host.isEmpty ||
        host.length > 253 ||
        !host.split('.').every(_labels.hasMatch)) return null;
    return host;
  }

  factory DomainList.addresses(Iterable<String> addresses) {
    final hosts = <String>{};
    var skipped = 0;
    for (final address in addresses) {
      final name = address.trim();
      final raw = name.contains('://')
          ? name
          : name.contains('.') && !name.contains(RegExp(r'[/\\:?#@\s]'))
              ? 'https://$name'
              : '';
      final host = _host(raw);
      if (host == null) {
        skipped++;
      } else {
        hosts.add(host);
      }
    }
    return DomainList._(hosts, skipped: skipped);
  }

  factory DomainList.text(String text) {
    if (text.length > 1024 * 1024) throw const FormatException('域名清单超过 1 MB');
    final clean = <String>{};
    for (final (index, line) in const LineSplitter().convert(text).indexed) {
      final input = line.trim().replaceFirst('\ufeff', '');
      if (input.isEmpty) continue;
      final host = _host('https://$input');
      if (host == null || host != input.toLowerCase()) {
        throw FormatException('第 ${index + 1} 行无效，只填域名，请去掉前缀、路径和端口。');
      }
      clean.add(host);
    }
    if (clean.isEmpty) throw const FormatException('请先填写要导入的域名');
    return DomainList._(clean);
  }

  String get text => hosts.isEmpty ? '' : '${hosts.join('\n')}\n';
  DomainList merge(DomainList other) =>
      DomainList._({...hosts, ...other.hosts});
  DomainList subset(Set<String> selected) =>
      DomainList._(hosts.where(selected.contains).toSet());
  DomainList without(Set<String> discarded) =>
      DomainList._(hosts.where((s) => !discarded.contains(s)).toSet());
}

Future<void> replacePrivateText(File file, String text) async {
  final staging = File('${file.path}.writing');
  await staging.writeAsString(text, flush: true);
  await staging.rename(file.path);
}

Future<DomainList> _upgrade(String path) => Isolate.run(() async {
      final data = jsonDecode(await File(path).readAsString());
      if (data is! Map || data['sites'] is! Map) {
        throw const FormatException('无法读取升级前的站点');
      }
      final sites = data['sites'] as Map;
      final snapshot = DomainList.addresses(sites.keys.whereType<String>());
      return snapshot;
    }, debugName: '提取升级前的域名');

enum DomainIssue { upgrade, partial, imported, latest }

class DomainVault {
  final Directory folder;
  DomainVault(this.folder);

  File get _latest => File('${folder.path}/active-domains.txt');
  DomainList latest = const DomainList.empty();
  final issues = <DomainIssue>{};
  File get _partial => File('${folder.path}/previous-domains.partial.txt');
  File get _previous => File('${folder.path}/previous-domains.txt');
  File get _imported => File('${folder.path}/imported-domains.txt');
  DomainList previous = const DomainList.empty();
  DomainList imported = const DomainList.empty();

  /// On first upgrade, keep the old database untouched. Removed subscriptions
  /// and previously bundled defaults never become implicit active entries.
  Future<void> _independent(
      DomainIssue issue, Future<void> Function() run) async {
    try {
      await run();
      issues.remove(issue);
    } catch (_) {
      issues.add(issue);
    }
  }

  Future<void> open({required File oldDatabase}) async {
    await folder.create(recursive: true);
    await _independent(DomainIssue.upgrade, () async {
      if (await _previous.exists()) {
        previous = await _read(_previous);
        issues.remove(DomainIssue.partial);
        return;
      }
      // Do not commit a partial extraction under the completed file name.
      // An interrupted upgrade can reuse its partial list even if the old
      // database is no longer readable on the next launch.
      if (await _partial.exists()) {
        issues.add(DomainIssue.partial);
        previous = await _read(_partial);
      }
      if (!await oldDatabase.exists()) return;
      final snapshot = await _upgrade(oldDatabase.path);
      if (snapshot.skipped > 0) {
        issues.add(DomainIssue.partial);
        final recovered = previous.merge(snapshot);
        previous =
            DomainList._(recovered.hosts.toSet(), skipped: snapshot.skipped);
        if (previous.hosts.isNotEmpty) {
          await replacePrivateText(_partial, previous.text);
        }
        return;
      }
      final complete = previous.merge(snapshot);
      await replacePrivateText(_previous, complete.text);
      previous = complete;
      issues.remove(DomainIssue.partial);
    });
    await _independent(DomainIssue.imported, () async {
      imported = await _read(_imported);
    });
    await _independent(DomainIssue.latest, () async {
      latest = await _read(_latest);
    });
  }

  /// A separate, derived list can still be exported if the subscription
  /// database fails to open. A status-only change never writes this file.
  Future<void> sync(DomainList current) async {
    final text = current.text;
    if (!issues.contains(DomainIssue.latest) && latest.text == text) return;
    await _independent(DomainIssue.latest, () async {
      await folder.create(recursive: true);
      await replacePrivateText(_latest, text);
      latest = current;
    });
  }

  Future<DomainList> _read(File source) async {
    if (!await source.exists()) return const DomainList.empty();
    final text = await source.readAsString();
    return text.trim().isEmpty
        ? const DomainList.empty()
        : DomainList.text(text);
  }

  Future<int> add(String lines) async {
    if (issues.contains(DomainIssue.imported)) {
      throw const FormatException('导入清单未能读取。为保护原文件，请重试读取后再添加。');
    }
    final batch = lines.length > 16384
        ? await _parseLargeList(lines)
        : DomainList.text(lines);
    final next = imported.merge(batch);
    if (next.text.length > 1024 * 1024) {
      throw const FormatException('合并后的域名清单超过 1 MB。');
    }
    final added = next.hosts.length - imported.hosts.length;
    if (added == 0) return 0;
    await replacePrivateText(_imported, next.text);
    imported = next;
    return added;
  }

  /// Only user-supplied names can be discarded from this list. Keep the
  /// upgrade snapshot and the derived active set entirely independent.
  Future<int> removeImported(Set<String> names) async {
    if (issues.contains(DomainIssue.imported)) {
      throw const FormatException('请重试读取导入清单。');
    }
    final next = imported.without(names);
    final removed = imported.hosts.length - next.hosts.length;
    if (removed == 0) return 0;
    await replacePrivateText(_imported, next.text);
    imported = next;
    return removed;
  }
}

Future<DomainList> _parseLargeList(String text) =>
    Isolate.run(() => DomainList.text(text), debugName: '提取导入域名');
