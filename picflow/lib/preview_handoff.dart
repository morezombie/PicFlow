part of 'pages.dart';

/// Lives only inside the editor's save action. The final program may have
/// gained siblings or a parent since the first sample was chosen.
class PreviewDraft {
  final RouteBranch branch;
  final Map<int, Source> _sources;
  PreviewDraft._(this.branch, this._sources);

  static PreviewDraft? landing(Source source, ReadPlan plan) {
    if (!source.reusable || source.nodes.length > 12000 || !plan.root) {
      return null;
    }
    return PreviewDraft._(plan.paths[plan.branch], {0: source});
  }

  static PreviewDraft? capture(Journey route, ReadPlan plan) {
    if (!route.finished) return null;
    final selected = <int, Source>{};
    var remaining = 12000;
    for (final (depth, hop) in route.hops.indexed) {
      final source = hop.page.source;
      if (!hop.page.cacheable ||
          !source.reusable ||
          source.nodes.length > remaining) continue;
      selected[depth] = source;
      remaining -= source.nodes.length;
    }
    return selected.isEmpty ? null : PreviewDraft._(plan.paths.first, selected);
  }

  /// Resolve the actual saved program. Never relabel entries produced by
  /// one lesson as the complete output of a different branch.
  Future<EditorPreview?> resolve(ReadPlan saved, Cancellation signal) async {
    final offset = saved.cursor;
    var match = saved.branch;
    if (offset == 0) {
      match = saved.paths.indexWhere((path) => path.same(branch));
      if (match < 0) return null;
    }
    final base = saved.prefer(match);
    if (base.levels.length != offset + branch.levels.length) return null;
    final task = _PreviewProjection(saved, base, _sources);
    try {
      signal.check();
      final small =
          _sources.values.fold<int>(0, (n, s) => n + s.nodes.length) < 120;
      final pages = small
          ? task.execute()
          : await runPageTask(_sources.values.first.url, Priority.preview, task,
              label: '整理订阅预览', cancel: signal);
      signal.check();
      return pages.isEmpty ? null : EditorPreview._(pages);
    } on Exception {
      // A transient handoff must never determine whether a rule is saved.
      return null;
    }
  }
}

typedef _PreviewRow = ({AlbumPage page, DateTime until});

class _PreviewProjection implements PageTask<Map<PageKey, _PreviewRow>> {
  final ReadPlan requested, taught;
  final Map<int, Source> sources;
  const _PreviewProjection(this.requested, this.taught, this.sources);

  @override
  Map<PageKey, _PreviewRow> execute() {
    final data = <PageKey, _PreviewRow>{};
    final expires = DateTime.now().add(const Duration(minutes: 2));
    var budget = 6000;
    for (final row in sources.entries) {
      final source = row.value;
      final depth = taught.cursor + row.key;
      final value = row.key == 0 ? requested : taught.at(depth);
      final key = (url: source.url, plan: value);
      if (!source.reusable) continue;
      try {
        final page = buildPage(key, source);
        final cost = page.cost;
        if (cost > budget) continue;
        final limit = source.expires;
        data[key] = (
          page: page,
          until: limit != null && limit.isBefore(expires) ? limit : expires
        );
        budget -= cost;
      } on PageMismatch {
        // A sibling (or the original HTTP response) may still be useful.
      }
    }
    return data;
  }
}

/// Output only. No markup, selection markers or competing DOM groups.
class EditorPreview {
  final Map<PageKey, _PreviewRow> _pages;
  EditorPreview._(this._pages);

  AlbumPage? lookup(PageKey key) {
    final row = _pages[key];
    if (row == null) return null;
    if (DateTime.now().isBefore(row.until)) return row.page;
    _pages.remove(key);
    return null;
  }
}

/// The next tap on the new subscription and the snackbar share one handoff.
/// A different revision, app suspension or a cache clear invalidates it.
class PreviewSlot {
  String? _revision, _address;
  Timer? _expiry;
  Cancellation? _work;
  Future<EditorPreview?>? _value;
  int? _epoch;

  void start(Uri url, String revision, ReadPlan plan, PreviewDraft draft) {
    clear();
    _address = url.toString();
    _revision = revision;
    _epoch = pages._epoch;
    _expiry = Timer(const Duration(seconds: 75), clear);
    _value = draft.resolve(plan, _work = Cancellation());
  }

  Future<EditorPreview?> take(String key, String revision) async {
    if (_address != key) return null;
    if (_revision != revision || pages._epoch != _epoch) {
      clear();
      return null;
    }
    final work = _work;
    final value = _value;
    if (work == null || value == null) return null;
    _value = null;
    try {
      // A slow projection must not hold the navigation gesture.
      final preview = await value.timeout(const Duration(milliseconds: 180),
          onTimeout: () => null);
      return !work.cancelled && _epoch == pages._epoch ? preview : null;
    } finally {
      if (_work == work) clear();
    }
  }

  void clear() {
    _work?.cancel();
    _work = null;
    _value = null;
    _address = null;
    _revision = null;
    _expiry?.cancel();
    _expiry = null;
    _epoch = null;
  }
}
