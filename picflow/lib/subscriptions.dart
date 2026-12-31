import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'parser.dart';
import 'storage/domain_vault.dart';
import 'storage/read_reports.dart';

part 'storage/subscription_snapshot.dart';
part 'storage/collection_import.dart';

class Feed {
  static int _sequence = 0;
  final String revision;
  final Uri url;
  final String title;
  final ReadPlan? plan;
  // A single previous choice from this library at this exact URL. No
  // location, title, sample, validation result or older history travels with it.
  final ReadPlan? prior;
  final bool original;
  final ReadReport? status;
  String get key => url.toString();
  late final String search =
      '$title $key ${key.contains("%") ? readable(key) : ""}'.toLowerCase();

  Feed(this.url, String title,
      {this.plan,
      this.prior,
      this.original = false,
      this.status,
      String? revision})
      : revision = revision ??
            '${DateTime.now().microsecondsSinceEpoch}-${_sequence++}',
        title = title.trim().isEmpty ? url.host : title.trim() {
    if (!valid(url) ||
        subscriptionAction(url) ||
        url.hasFragment && !clientRoute(url)) {
      throw const FormatException('请使用可浏览的 HTTPS 网址');
    }
  }

  Feed withStatus(ReadReport value) => Feed(url, title,
      plan: plan,
      prior: prior,
      original: original,
      status: value,
      revision: revision);

  Feed _after(Feed previous) {
    if (url != previous.url || plan == null) return this;
    final old = plan == previous.plan ? previous.prior : previous.plan;
    if (old == null) return this;
    return Feed(url, title,
        plan: plan,
        prior: old,
        original: original,
        status: status,
        revision: revision);
  }

  Map<String, Object> toJson() => {
        'revision': revision,
        'url': key,
        'title': title,
        'original': original,
        if (plan != null) 'program': plan!.toJson(),
        if (prior != null) 'prior': prior!.toJson(),
        if (status != null) 'status': status!.toJson()
      };

  factory Feed.fromJson(Map data) =>
      Feed(Uri.parse(data['url'] as String), data['title'] as String,
          revision: data['revision'] as String?,
          plan: ReadPlan.tryDecode(data['program']),
          prior: ReadPlan.tryDecode(data['prior']),
          original: data['original'] == true,
          status: ReadReport.decode(data['status']));
}

/// Mutations operate on the latest durable snapshot. Publish only after rename,
/// so a failed write cannot undo someone else's newer change.
class Subscriptions {
  final File file;
  final DomainVault domains;
  final ReportStore _observations;
  Subscriptions(Directory root)
      : file = File('${root.path}/subscriptions-v2.json'),
        _observations = ReportStore(root),
        domains = DomainVault(Directory('${root.path}/domains'));

  _Shelf _data = _Shelf.empty();
  int get unreadable => _data.isolated.length;
  DomainList get recovered => _data.recovered;
  Iterable<Feed> get active => _data.active.values;
  Feed? lookup(String key) {
    final feed = _data.active[key];
    if (feed == null) return null;
    final report = status(key);
    return report == null || report == feed.status
        ? feed
        : feed.withStatus(report);
  }

  Map<String, String> get sites => _data.sites;
  Map<String, String> get archived => _data.archived;
  Map<String, ReadPlan> get plans => _data.plans;
  bool inSite(String key) => _data.active[key]?.original ?? false;
  String? revision(String key) => _data.active[key]?.revision;
  ReadReport? status(String key) {
    final feed = _data.active[key] ?? _data.removed[key];
    if (feed == null) return null;
    final report = _observations[feed.revision];
    return report != null && report.supersedes(feed.status)
        ? report
        : feed.status;
  }

  bool _opened = false;
  bool get opened => _opened;
  DomainList get current => _opened ? _data.domains : domains.latest;

  bool _folderError = false;
  bool get backupPending => _folderError || domains.issues.isNotEmpty;
  Future<void> backupPrevious() => _serialize(_syncBackups);
  Future<void> _syncBackups() async {
    try {
      await domains.open(
          oldDatabase: File('${file.parent.path}/subscriptions.json'));
      if (_opened) await domains.sync(_data.domains);
      _folderError = false;
    } catch (_) {
      // A corrupt legacy file must not lock the new library. Preserve it and
      // leave the retry visible instead of writing an empty backup.
      _folderError = true;
    }
  }

  Future<void> load() async {
    await Future.wait([_syncBackups(), _observations.load()]);
    if (await file.exists()) {
      _data = await _readSubscriptions(file.path);
    } else if (domains.latest.hosts.isNotEmpty) {
      // Preserve the last independent list before publishing an empty library.
      await domains.add(domains.latest.text);
    }
    _opened = true;
    await domains.sync(_data.domains);
  }

  Future<void> _pending = Future.value();
  Future<T> _serialize<T>(Future<T> Function() change) {
    final write = _pending.then((_) async {
      if (!_opened) throw const FormatException('订阅库尚未打开');
      return change();
    });
    _pending = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  Future<int> importDomains(String text) => _serialize(() => domains.add(text));
  Future<int> removeImported(Set<String> names) =>
      _serialize(() => domains.removeImported(names));

  Future<T> _commit<T>(T Function(_Shelf) change) => _serialize<T>(() async {
        final next = _data.copy();
        final result = change(next);
        if (next.isolated.isNotEmpty ||
            next.active.length + next.removed.length >= 40) {
          await _storeSubscriptions(file.path, next);
        } else {
          await replacePrivateText(file, next.encode());
        }
        _data = next;
        await domains.sync(next.domains);
        return result;
      });

  Future<int> put(Iterable<Feed> entries,
      {String? replacing, String? expected}) {
    final incoming = entries.toList(growable: false);
    return _commit((next) {
      if (incoming.any((row) => !row.original && row.plan == null)) {
        throw const FormatException('请先选择读取内容');
      }
      if (replacing != null) {
        final previous = next.active[replacing];
        if (previous == null || incoming.length != 1) {
          throw const FormatException('原订阅已移除');
        }
        if (previous.revision != expected) {
          throw const FormatException('订阅已更新，请重新打开。');
        }
        if (replacing == incoming.single.key) {
          next.active[replacing] = incoming.single._after(previous);
          return 1;
        }
        next.active.remove(replacing);
        next.labels.remove(replacing);
      }
      final existing = {
        for (final item in next.active.values) pageIdentity(item.url)
      };
      final hidden = {
        for (final item in next.removed.values) pageIdentity(item.url): item.key
      };
      final added = <String, Feed>{};
      for (final item in incoming) {
        final id = pageIdentity(item.url);
        if (!existing.add(id)) {
          if (replacing != null) throw const FormatException('此地址已有订阅');
          continue;
        }
        added[item.key] = item;
        final removed = hidden[id];
        if (removed != null) next.removed.remove(removed);
      }
      final old = {...next.active};
      next.active
        ..clear()
        ..addAll(added)
        ..addAll(old);
      return added.length;
    });
  }

  Future<void> updateReports(
          Map<String, ({String revision, ReadReport status})> reports) =>
      _serialize<void>(() async {
        final updates = <String, ReadReport>{};
        for (final row in reports.entries) {
          final current = _data.active[row.key];
          if (current == null ||
              current.original ||
              current.revision != row.value.revision ||
              !row.value.status.supersedes(status(row.key))) continue;
          updates[current.revision] = row.value.status;
        }
        await _observations.save(updates, [
          for (final row in _data.active.values) row.revision,
          for (final row in _data.removed.values) row.revision,
        ]);
      });

  Future<Set<String>> setArchived(Iterable<String> urls,
      {required bool value, List<String>? undoOrder}) {
    final requested = urls.toSet();
    return _commit((next) {
      final source = value ? next.active : next.removed;
      final target = value ? next.removed : next.active;
      final moved = {
        for (final entry in source.entries)
          if (requested.contains(entry.key)) entry.key: entry.value
      };
      source.removeWhere((key, _) => moved.containsKey(key));
      final previous = {...target};
      target.clear();
      for (final key in undoOrder ?? const <String>[]) {
        final row = previous[key] ?? moved[key];
        if (row != null) target[key] = row;
      }
      target
        ..addAll(moved)
        ..addAll(previous);
      return moved.keys.toSet();
    });
  }
}
