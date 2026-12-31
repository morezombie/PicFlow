import 'addresses.dart';
import 'directory.dart';
import 'model.dart';
import 'origin_queue.dart';
import 'outcome.dart';
import 'scheduling.dart';
import 'transport.dart';
import 'workers.dart';

/// Only text and actual navigation destinations leave the worker. No
/// posters, selectors, markup or candidate media are needed in this list.
class MenuItem {
  final Uri url;
  final String title;
  final bool entrance;
  MenuItem(this.url, this.title, {this.entrance = false});
  late final String key = pageIdentity(url);
  late final String search = '${url.host} $title'.toLowerCase();
  int get cost => key.length + title.length + 100;
}

class MenuSummary {
  final List<MenuItem> links;
  final bool partial, interactive;
  const MenuSummary(this.links,
      {this.partial = false, this.interactive = false});
}

MenuSummary _project(Source source) {
  final result = <MenuItem>[];
  var used = 0;
  for (final row in DirectoryFrame.menus(source)) {
    final title = row.title.trim();
    final item = MenuItem(row.url, title.isEmpty ? row.url.host : title,
        entrance: row.url == source.url);
    used += item.cost;
    if (used > 256 * 1024) return MenuSummary(result, partial: true);
    result.add(item);
  }
  return MenuSummary(result,
      partial: source.truncated, interactive: source.interactive);
}

class _ProjectMenu implements PageTask<MenuSummary> {
  final Source page;
  const _ProjectMenu(this.page);
  @override
  MenuSummary execute() => _project(page);
}

/// A request exists only for the exact entrance checked by the person using
/// this screen. Joining several menus never starts requests for their links.
class MenuSurvey {
  final ReadSource? read;
  final List<Uri> entries;
  final void Function() changed;
  final _queue = OriginQueue(concurrency: 3);
  final _pending = <String>{};
  final _active = <String>{};
  final _done = <String, MenuSummary>{};
  final _failed = <String, Evidence>{};
  final _cooldown = <String, SiteCooldown>{};
  final rows = <MenuItem>[];
  final _unique = <String>{};
  int _remaining = 2 * 1024 * 1024;
  Cancellation? _current;
  MenuSurvey(Iterable<Uri> addresses, this.changed, {this.read})
      : entries = List.unmodifiable(addresses) {
    _pending.addAll(entries.map((url) => url.toString()));
  }

  int get processed => _done.length + _failed.length;
  bool get running => _current != null;
  bool get complete => _pending.isEmpty;
  bool get full => _remaining <= 0;
  bool busy(Uri url) => _active.contains(url.toString());
  MenuSummary? menu(Uri url) => _done[url.toString()];
  Evidence? issue(Uri url) => _failed[url.toString()];
  bool retryable(Uri url) =>
      issue(url)?.transient == true && _cooldown[url.origin]?.active != true;
  bool get canRetry => entries.any(retryable);
  bool get hasProblems =>
      _failed.isNotEmpty ||
      full ||
      _done.values.any((item) => item.partial || item.interactive);
  int get failures => _failed.length;
  String description(Uri url) {
    final reason = issue(url);
    if (reason != null) return _cooldown[url.origin]?.message ?? reason.title;
    final item = menu(url);
    if (item == null) return busy(url) ? '正在读取' : '未读取';
    return [
      '找到 ${item.links.length} 个新入口',
      if (item.partial) '页面过大，仅列出部分入口',
      if (item.interactive) '可能有动态栏目',
    ].join(' · ');
  }

  Future<MenuSummary> _load(Uri url, Cancellation cancel) async {
    if (!pageAllowed(url) || clientRoute(url)) {
      throw const AccessNotice(Evidence.browser);
    }
    final custom = read;
    if (custom == null) {
      final response = await documents.transform(url, _project,
          priority: Priority.batch, cancel: cancel);
      return response.value;
    }
    final source = await cancel.bind(custom(url));
    if (!pageAllowed(source.url, from: url)) {
      throw const AccessNotice(Evidence.redirected);
    }
    return runPageTask(url, Priority.batch, _ProjectMenu(source),
        label: '收集栏目名称', cancel: cancel);
  }

  void _add(String address, MenuSummary menu) {
    final links = <MenuItem>[];
    for (final item in menu.links) {
      if (_unique.contains(item.key)) continue;
      if (_remaining < item.cost) {
        _remaining = 0;
        break;
      }
      _remaining -= item.cost;
      _unique.add(item.key);
      links.add(item);
    }
    rows.addAll(links);
    _done[address] = MenuSummary(links,
        interactive: menu.interactive, partial: full || menu.partial);
  }

  Future<void> start({bool retry = false}) async {
    if (running || full) return;
    if (retry) {
      for (final url in entries.where(retryable)) {
        _queue.paused.remove(url.origin);
        _failed.remove(url.toString());
        _pending.add(url.toString());
      }
    }
    if (complete) return;
    final token = _current = Cancellation();
    bool stopped() => token.cancelled || full || !identical(_current, token);
    changed();
    try {
      await _queue.drain(_pending.toList(), stopped: stopped, defer: (key) {
        if (stopped()) return;
        _failed[key] = Evidence.deferred;
        _pending.remove(key);
      }, process: (key) async {
        final url = Uri.parse(key);
        _active.add(key);
        changed();
        try {
          final menu = await _load(url, token);
          if (stopped()) return false;
          _add(key, menu);
          _pending.remove(key);
          return false;
        } catch (e) {
          if (stopped()) return false;
          if (e is SiteCooldown) _cooldown[url.origin] = e;
          final failure = Evidence.of(e);
          _failed[key] = failure;
          _pending.remove(key);
          return failure.pause;
        } finally {
          if (identical(_current, token)) {
            _active.remove(key);
            changed();
          }
        }
      });
    } finally {
      if (identical(_current, token)) {
        _current = null;
        changed();
      }
    }
  }

  void stop() {
    final token = _current;
    _current = null;
    token?.cancel();
    _active.clear();
  }
}
