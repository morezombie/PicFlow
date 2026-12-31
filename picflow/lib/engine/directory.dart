import 'location_labels.dart';
import 'content_evidence.dart';
import 'list_search.dart';
import 'addresses.dart';
import 'model.dart';
import 'induction.dart';
import 'intent.dart';
import 'workers.dart';
import 'scheduling.dart';
import 'transport.dart';
import 'execution.dart';
import 'plan.dart';
import 'template.dart';

part 'directory_ranges.dart';
part 'directory_bundle.dart';
part 'directory_course.dart';

enum DirectoryFilter {
  sections('推荐栏目'),
  links('全部链接'),
  works('作品'),
  chapters('章节'),
  comics('漫画'),
  pictures('图片'),
  videos('视频'),
  chosen('已勾选');

  final String title;
  const DirectoryFilter(this.title);
}

class DirectoryItem {
  final Uri url;
  final String title;
  final bool chapter;
  final bool suggested;
  final bool work;
  final WorkTopic? topic;
  final int? observation;
  final Entry? preview;
  final Uri? ref;
  final Area area;
  DirectoryItem(this.url, this.title,
      {this.chapter = false,
      this.suggested = false,
      this.area = Area.unknown,
      this.work = false,
      this.topic,
      this.observation,
      this.preview,
      this.ref});
  late final String address = pageIdentity(url);
  late final String identity = sequenceIdentity(url);
  late final String search = '$title ${locationLabel(url)}'.toLowerCase();
  bool fits(ReadingGoal goal) {
    if (topic != null) return topic == goal.topic;
    if (chapter) return goal == ReadingGoal.comics;
    return goal.describes(search);
  }

  bool get photo => fits(ReadingGoal.pictures);
  bool get movie => fits(ReadingGoal.films);
  bool get comic => fits(ReadingGoal.comics);
}

/// Retain a lightweight directory on the back stack. DOM and observation
/// indices are needed only when the current location is previewed.
class DirectoryFrame {
  final Uri url;
  final String title;
  final List<DirectoryItem> links;
  final List<DirectoryRange> ranges;
  final bool rendered;
  final chapters = <DirectoryItem>[], works = <DirectoryItem>[];
  final _examples = <String, ({int sheet, int node})>{};
  final _sheets = <_DirectorySlice>[];
  int withArt = 0;
  final suggested = <DirectoryItem>[],
      comics = <DirectoryItem>[],
      photos = <DirectoryItem>[],
      videos = <DirectoryItem>[];
  final _seen = <String>{};
  final _locations = <String>{};
  int pages = 1;
  Uri? _next;
  Uri? get next => _next;
  bool moreInBrowser = false;
  bool exhausted = false;
  void _add(DirectoryItem item) {
    if (!_seen.add(item.identity)) return;
    links.add(item);
    if (item.suggested) suggested.add(item);
    if (item.chapter) chapters.add(item);
    if (item.work) works.add(item);
    if (item.preview != null) withArt++;
    if ((item.work || item.chapter) &&
        item.ref == _sheets.last.url &&
        item.observation != null) {
      _examples[item.address] =
          (sheet: _sheets.length - 1, node: item.observation!);
    }
    if (item.comic) comics.add(item);
    if (item.photo) photos.add(item);
    if (item.movie) videos.add(item);
  }

  /// The first URL remains the subscription entry point. Appending another
  /// grid must not add its "current page" as a second subscription.
  int _append(DirectoryFrame after, Uri requested) {
    if (_next != requested || !pageAllowed(after.url, from: url)) {
      throw const FormatException('这个栏目已变化，请重新选择下一页。');
    }
    if (_locations.contains(sequenceIdentity(after.url))) {
      exhausted = true;
      _next = null;
      return 0;
    }
    _locations
        .addAll([sequenceIdentity(after.url), sequenceIdentity(requested)]);
    _sheets.add(_DirectorySlice(after.url, requested));
    final before = links.length;
    for (final item in after.links.skip(1)) {
      if (_locations.contains(item.identity)) continue;
      _add(item);
    }
    pages++;
    final forward = after.next;
    exhausted =
        forward != null && _locations.contains(sequenceIdentity(forward));
    _next = exhausted ? null : forward;
    moreInBrowser = after.moreInBrowser;
    return links.length - before;
  }

  DirectoryFilter filter;
  String search = '';
  double offset = 0;
  DirectoryFrame._(this.url, this.title, Iterable<DirectoryItem> rows,
      this.rendered, Source source)
      : ranges = DirectoryRange.collect(source),
        filter = DirectoryFilter.sections,
        links = [] {
    _sheets.add(_DirectorySlice(url, url));
    _locations.add(sequenceIdentity(url));
    for (final row in rows) {
      _add(row);
    }
    final notes = <Advisory>{};
    _next = const Interpreter()
        .continuation(source, const Turn.auto(), notes, directory: true);
    moreInBrowser = source.interactive || notes.isNotEmpty;
    if (links.length > 1 && suggested.length < 2) {
      filter = DirectoryFilter.links;
    }
  }
  factory DirectoryFrame.from(Source source) => DirectoryFrame._(source.url,
      source.title, _rows(source), source.surface == Surface.rendered, source);

  /// A survey only needs public entry links. Avoid calculating named
  /// ranges, media equivalence, continuation candidates or full-text search
  /// fields across every work in each directory.
  static Iterable<DirectoryItem> menus(Source source) =>
      _rows(source, menusOnly: true).where((item) => item.suggested);

  static Iterable<DirectoryItem> _rows(Source source,
      {bool menusOnly = false}) {
    final all = <String, DirectoryItem>{};
    final head = DirectoryItem(source.url, source.title, suggested: true);
    all[head.address] = head;
    for (final pair in source.sections.entries) {
      final target = Uri.tryParse(pair.key);
      if (target == null ||
          !pageAllowed(target, from: source.url) ||
          !documentLink(target) &&
              !target.path.toLowerCase().endsWith('.xml')) {
        continue;
      }
      final row =
          DirectoryItem(target, pair.value, suggested: true, area: Area.menu);
      all.putIfAbsent(row.address, () => row);
    }
    final notMenus = menusOnly ? <String>{} : null;
    for (final node in source.nodes) {
      final item = node.entry;
      if (item.kind != Kind.album ||
          node.area == Area.footer ||
          !pageAllowed(item.url, from: source.url) ||
          !documentLink(item.url)) continue;
      final key = pageIdentity(item.url);
      if (key == head.address) continue;
      final previous = all[key];
      if (notMenus != null) {
        if (node.has('hint:chapter') || item.chapter) {
          notMenus.add(key);
          all.remove(key);
          continue;
        }
        if (notMenus.contains(key) ||
            previous == null &&
                !node.has('hint:section') &&
                node.area != Area.menu) continue;
      }
      final chapter =
          node.has('hint:chapter') || item.chapter || previous?.chapter == true;
      final suggested = !chapter &&
          !item.readerLink &&
          (previous?.suggested == true ||
              node.has('hint:section') ||
              node.area == Area.menu);
      final work = !chapter &&
          !suggested &&
          !node.has('hint:auxiliary') &&
          !item.readerLink &&
          !const {Area.sidebar, Area.related, Area.footer, Area.menu}
              .contains(node.area) &&
          (previous?.work == true ||
              !item.needsCover ||
              node.has('hint:card') ||
              node.has('hint:repeat') ||
              node.has('hint:structured'));
      final picked = previous?.observation;
      final replace = picked == null ||
          source.nodes[picked].quality < node.quality ||
          chapter && previous?.chapter != true;
      final art = item.needsCover || !replace && previous?.preview != null
          ? previous?.preview
          : item;
      final name = previous == null || previous.title == '作品'
          ? item.label
          : previous.title;
      if (previous != null &&
          !replace &&
          previous.preview == art &&
          previous.work == work &&
          previous.chapter == chapter &&
          (item.topic == null || previous.topic == item.topic) &&
          previous.suggested == suggested &&
          previous.title == name) continue;
      all[key] = DirectoryItem(item.url, name,
          chapter: chapter,
          suggested: suggested,
          area: node.area,
          work: work,
          topic: item.topic ?? previous?.topic,
          observation: replace ? node.id : picked,
          preview: art,
          ref: source.url);
    }
    return all.values;
  }

  final _search = ListSearch<DirectoryItem>(allWords: true);
  List<DirectoryItem> _items(
          DirectoryFilter group, List<DirectoryItem> checked) =>
      switch (group) {
        DirectoryFilter.sections => suggested,
        DirectoryFilter.links => links,
        DirectoryFilter.works => works,
        DirectoryFilter.chapters => chapters,
        DirectoryFilter.comics => comics,
        DirectoryFilter.pictures => photos,
        DirectoryFilter.videos => videos,
        DirectoryFilter.chosen => checked,
      };
  int count(DirectoryFilter group) => _items(group, const []).length;

  void prefer(ReadingGoal goal) {
    final target = switch (goal) {
      ReadingGoal.pictures => DirectoryFilter.pictures,
      ReadingGoal.comics => DirectoryFilter.comics,
      ReadingGoal.films => DirectoryFilter.videos,
      _ => null,
    };
    if (target == null) return;
    final candidates = _items(target, const []);
    if (candidates.isNotEmpty &&
        (candidates.length > 1 || candidates.first.url != url)) {
      filter = target;
    }
  }

  List<DirectoryItem> matches(List<DirectoryItem> checked) {
    return _search.filter(
        _items(filter, checked), search, (item) => item.search);
  }
}

/// The search result is stable across checkbox changes. Track membership
/// separately so one tap doesn't trigger another full scan.
class DirectoryView {
  final DirectoryFrame page;
  final DirectoryFilter filter;
  final String query;
  final List<DirectoryItem> visible, available;
  final Set<String> _keys;
  int _selected;
  bool get all => available.isNotEmpty && available.length == _selected;
  DirectoryView._(this.page, this.filter, this.query, this.visible,
      this.available, this._selected, this._keys);

  factory DirectoryView(DirectoryFrame frame, Set<String> existing,
      Map<String, DirectoryItem> chosen) {
    final visible = frame.matches(frame.filter == DirectoryFilter.chosen
        ? chosen.values.toList(growable: false)
        : const []);
    final available = <DirectoryItem>[];
    final keys = <String>{};
    var selected = 0;
    for (final item in visible) {
      if (existing.contains(item.address)) continue;
      available.add(item);
      keys.add(item.address);
      if (chosen.containsKey(item.address)) selected++;
    }
    return DirectoryView._(
        frame, frame.filter, frame.search, visible, available, selected, keys);
  }
  bool applies(DirectoryFrame frame) =>
      identical(frame, page) && filter == frame.filter && query == frame.search;
  void _update(String address, bool checked) {
    if (_keys.contains(address)) _selected += checked ? 1 : -1;
  }
}

class _PrepareDirectory implements PageTask<DirectoryPage> {
  final Source snapshot;
  const _PrepareDirectory(this.snapshot);
  @override
  DirectoryPage execute() => DirectoryPage.from(snapshot);
}

/// A directory is a separate projection. Materialize search terms and
/// filters in the parser worker, before the first interactive frame.
class DirectoryPage {
  final Source source;
  final DirectoryFrame frame;
  const DirectoryPage._(this.source, this.frame);
  DirectoryPage withLifetime(Source timed) => DirectoryPage._(timed, frame);

  factory DirectoryPage.from(Source source) {
    final frame = DirectoryFrame.from(source);

    return DirectoryPage._(source, frame);
  }

  static Future<DirectoryPage> read(Uri target,
      {required Cancellation cancel}) async {
    final result =
        await documents.transform(target, DirectoryPage.from, cancel: cancel);
    final life = result.cache.noStore ? Duration.zero : result.cache.freshness;
    final page = result.value;
    return life == null
        ? page
        : DirectoryPage._(page.source.withExpiry(life), page.frame);
  }

  static Future<DirectoryPage> index(Source page, Cancellation cancel) {
    cancel.check();
    if (page.nodes.length < 160) return Future.value(DirectoryPage.from(page));
    return runPageTask(page.url, Priority.opened, _PrepareDirectory(page),
        label: '栏目目录', cancel: cancel);
  }
}

class DirectoryTrail {
  final Set<String> existing;
  final chosen = <String, DirectoryItem>{};
  DirectoryView? _view;
  DirectoryView view(DirectoryFrame frame) {
    final cached = _view;
    if (cached != null && cached.applies(frame)) return cached;
    return _view = DirectoryView(frame, existing, chosen);
  }

  final _levels = <DirectoryFrame>[];
  final _recent = <_DirectorySlice, Source>{};
  int _weight = 0;
  Iterable<DirectoryFrame> get levels => _levels;
  Map<String, Source> snapshots(Iterable<String> urls) {
    final output = <String, Source>{};
    final selected = urls.toSet();
    for (final source in _recent.values) {
      final key = source.url.toString();
      if (selected.contains(key) && source.reusable) output[key] = source;
    }
    return Map.unmodifiable(output);
  }

  String? get teachingHint {
    final page = current;
    if (page == null ||
        page.pages == 1 ||
        chosen.isEmpty ||
        existing.contains(pageIdentity(page.url))) return null;
    if (!identical(_eligibilityFor, page)) _indexSelection(page);
    if (_unknown > 0) return '整组举例需使用本层仍可读取的作品或章节。也可以分别添加。';
    if (_chapterExamples > 0 && _chapterExamples != chosen.length) {
      return '请分开选择作品和章节，或分别添加。';
    }
    if (!canLearn) return '部分页面已过期或需要原网页。请从本层首页举例，或分别添加。';
    return null;
  }

  bool get canLearn {
    final page = current;
    if (page == null ||
        chosen.isEmpty ||
        existing.contains(pageIdentity(page.url))) return false;
    if (!identical(_eligibilityFor, page)) _indexSelection(page);
    if (_unknown != 0 ||
        _chapterExamples != 0 && _chapterExamples != chosen.length) {
      return false;
    }
    final requested = examplePages;
    for (var i = 0; i < requested; i++) {
      final source = _recent[page._sheets[i]];
      if (source == null || !source.reusable) return false;
      if (requested > 1 &&
          (source.surface == Surface.rendered || source.truncated)) {
        return false;
      }
    }
    return true;
  }

  final _perSheet = <int, int>{};
  int get examplePages =>
      _perSheet.keys.fold<int>(1, (n, i) => i >= n ? i + 1 : n);

  DirectoryFrame? _eligibilityFor;
  int _chapterExamples = 0, _unknown = 0;
  void _indexSelection(DirectoryFrame page) {
    _chapterExamples = _unknown = 0;
    _eligibilityFor = page;
    _perSheet.clear();
    for (final key in chosen.keys) {
      _adjust(page, key, 1);
    }
  }

  void _adjust(DirectoryFrame page, String key, int delta) {
    final sample = page._examples[key];
    final source = sample == null ? null : _recent[page._sheets[sample.sheet]];
    if (source == null ||
        sample == null ||
        sample.node >= source.nodes.length) {
      _unknown += delta;
      return;
    }
    final node = source.nodes[sample.node];
    if (node.entry.chapter || node.has('hint:chapter')) {
      _chapterExamples += delta;
    }
    final count = (_perSheet[sample.sheet] ?? 0) + delta;
    if (count == 0) {
      _perSheet.remove(sample.sheet);
    } else {
      _perSheet[sample.sheet] = count;
    }
  }

  bool get hasRanges {
    final frame = current;
    return frame != null &&
        frame.ranges.isNotEmpty &&
        _recent[frame._sheets.first]?.reusable == true;
  }

  DirectorySeed? range(DirectoryRange item) {
    final frame = current;
    if (frame == null || !frame.ranges.contains(item)) return null;
    final source = _recent[frame._sheets.first];
    return source == null || !source.reusable
        ? null
        : DirectorySeed.named(source, item);
  }

  DirectorySeed? examples() {
    final frame = current;
    if (frame == null || !canLearn) return null;
    final count = examplePages;
    final snapshots = [
      for (final sheet in frame._sheets.take(count)) _recent[sheet]!,
    ];
    final ids = List.generate(count, (_) => <int>{});
    for (final address in chosen.keys) {
      final sample = frame._examples[address]!;
      final source = snapshots[sample.sheet];
      final entry = source.nodes[sample.node].entry;
      if (pageIdentity(entry.url) != address) return null;
      ids[sample.sheet].add(sample.node);
    }
    final first = Lesson(snapshots.first, wanted: ids.first);
    if (count == 1) return DirectorySeed.learn(first);
    return DirectorySeed._paged(
        first,
        [
          for (var i = 1; i < count; i++)
            (
              requested: frame._sheets[i].requested,
              lesson: Lesson(snapshots[i], wanted: ids[i])
            ),
        ],
        _chapterExamples > 0 ? Stage.chapters : Stage.works);
  }

  static const _maxSnapshots = 5, _maxNodes = 10000;
  void _keep(_DirectorySlice key, Source page) {
    _eligibilityFor = null;
    _weight -= _recent.remove(key)?.nodes.length ?? 0;
    if (!page.reusable) return;
    _recent[key] = page;
    _weight += page.nodes.length;
    while (_recent.length > 1 &&
        (_recent.length > _maxSnapshots || _weight > _maxNodes)) {
      final dropped = _recent.keys.firstWhere(
          (k) =>
              k != key &&
              !chosen.containsKey(pageIdentity(_recent[k]!.url)) &&
              _recent[k]!.surface != Surface.rendered,
          orElse: () => _recent.keys.first);
      _weight -= _recent.remove(dropped)!.nodes.length;
    }
  }

  /// Keep the current teaching chain and selected examples. Older levels
  /// retain their link lists and scroll offsets, without unused sources.
  void trim() {
    final active = current;
    final pinned = <_DirectorySlice>{
      if (active != null) ...active._sheets.take(_maxSnapshots),
      for (final level in _levels)
        if (level._examples.keys.any(chosen.containsKey))
          ...level._sheets.take(_maxSnapshots)
    };
    for (final frame in _levels) {
      if (frame != active) frame._search.clear();
    }
    _recent.removeWhere((sheet, source) {
      if (pinned.contains(sheet) && source.reusable) return false;
      _weight -= source.nodes.length;
      return true;
    });
    _eligibilityFor = null;
    if (_view?.page != active) _view = null;
  }

  void jump(DirectoryFrame frame) {
    final i = _levels.indexOf(frame);
    if (i >= 0) _levels.removeRange(i + 1, _levels.length);
  }

  final ReadingGoal goal;
  DirectoryTrail(Iterable<String> active, {this.goal = ReadingGoal.automatic})
      : existing = active.map((key) => pageIdentity(Uri.parse(key))).toSet();
  DirectoryFrame? get current => _levels.lastOrNull;
  int get depth => _levels.length;
  Uri? get root => _levels.firstOrNull?.url;
  Map<String, String> get selected =>
      {for (final item in chosen.values) '${item.url}': item.title};

  /// Membership was already established in this view. Bulk changes don't
  /// need a second search or a per-row view mutation.
  void toggleResults(DirectoryView view) {
    if (!identical(view, _view) ||
        !identical(view.page, current) ||
        !view.applies(view.page)) return;
    final select = !view.all;
    final indexed = identical(current, _eligibilityFor);
    for (final row in view.available) {
      if (select) {
        if (chosen.containsKey(row.address)) continue;
        chosen[row.address] = row;
      } else if (chosen.remove(row.address) == null) {
        continue;
      }
      if (indexed) _adjust(view.page, row.address, select ? 1 : -1);
    }
    if (!indexed) _eligibilityFor = null;
    view._selected = select ? view.available.length : 0;
    if (view.filter == DirectoryFilter.chosen) _view = null;
  }

  void toggle(DirectoryItem row, bool select) {
    if (existing.contains(row.address) ||
        chosen.containsKey(row.address) == select) return;
    if (_view?.filter == DirectoryFilter.chosen) {
      _view = null;
    } else {
      _view?._update(row.address, select);
    }
    if (current != null && identical(current, _eligibilityFor)) {
      _adjust(current!, row.address, select ? 1 : -1);
    } else {
      _eligibilityFor = null;
    }
    if (select) {
      chosen[row.address] = row;
    } else {
      chosen.remove(row.address);
    }
  }

  int append(DirectoryPage result, Uri requested) {
    final page = current;
    if (page == null) throw const FormatException('请先选择栏目');
    final before = page.pages;
    final added = page._append(result.frame, requested);
    // An example must be reachable through the entire retained prefix.
    // Once the window fills, keep the root available for learning and
    // continue appending the lightweight links without a display cutoff.
    if (page.pages != before &&
        page.pages <= _maxSnapshots &&
        page._sheets.take(before).every(_recent.containsKey) &&
        result.source.nodes.length + _weight <= _maxNodes) {
      _keep(page._sheets.last, result.source);
    }
    _eligibilityFor = null;
    _view = null;
    return added;
  }

  void accept(DirectoryPage result, {bool replace = false}) {
    final page = result.source;
    if (!pageAllowed(page.url, from: root) ||
        !documentLink(page.url) && page.surface != Surface.structured) {
      throw const FormatException('请打开同一网站的栏目页面');
    }
    final frame = result.frame;
    frame.prefer(goal);
    final found = _levels
        .indexWhere((e) => pageIdentity(e.url) == pageIdentity(page.url));
    if (found >= 0) {
      final old = _levels[found];
      if (old.filter == DirectoryFilter.chosen || frame.count(old.filter) > 0) {
        frame.filter = old.filter;
      }
      frame.search = old.search;
      frame.offset = old.offset;
      _levels.removeRange(found, _levels.length);
    } else if (replace && _levels.isNotEmpty) {
      _levels.removeLast();
    }
    if (_levels.length >= 24) throw const FormatException('目录较深，可从当前页重新添加。');
    _levels.add(frame);
    _keep(frame._sheets.first, page);
  }

  bool back() {
    if (_levels.length <= 1) return false;
    _levels.removeLast();

    return true;
  }
}
