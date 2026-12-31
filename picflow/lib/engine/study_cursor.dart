part of 'study.dart';

/// Proof that an entry came through the actual continuation of a particular
/// selection. Keep page-one membership and the compiled root unchanged.
final class FollowingSample extends Entry {
  final Projection _root;
  final int pageNumber;
  bool belongsTo(Proposal owner) => identical(_root, owner.result);
  final DateTime? expires;
  bool get reusable => expires == null || DateTime.now().isBefore(expires!);

  FollowingSample._(this._root, this.pageNumber, this.expires, Entry row)
      : super(row.url, row.cover, row.label, row.kind,
            chapter: row.chapter,
            readerLink: row.readerLink,
            section: row.section,
            original: row.original,
            linkedThumbnail: row.linkedThumbnail,
            topic: row.topic,
            streams: row.streams,
            renditions: row.renditions);
}

typedef StudyPortion = ({
  PageForm form,
  Uri requested,
  Uri url,
  Uri? next,
  List<Entry> entries,
  Set<Advisory> notes,
  DateTime? expires,
  Source? mismatch,
});

class _NextStudy implements PageTask<StudyPortion> {
  final Source source;
  final Level level;
  final Uri request;
  _NextStudy(this.source, this.level, this.request);
  @override
  StudyPortion execute() {
    if (!pageAllowed(source.url, from: request)) {
      throw const FormatException('后续页已跳转到其他网站。');
    }
    final result = const Interpreter().follow(source, level);
    return (
      form: source.form,
      mismatch:
          result.entries.isEmpty && source.nodes.length <= 4200 ? source : null,
      requested: request,
      url: source.url,
      next: result.next,
      entries: result.entries,
      notes: result.notes,
      expires:
          source.surface == Surface.rendered ? DateTime.now() : source.expires,
    );
  }
}

StudyPortion Function(Source) _nextSelection(Level level, Uri request) =>
    (page) => _NextStudy(page, level, request).execute();

/// Issued by a cursor only for a real continuation URL. Changing selection
/// or advancing the cursor while the editor is open invalidates the ticket.
class FollowingRequest {
  final Proposal owner;
  final Uri url;
  final int number;
  final Map<PageForm, int> prior;
  final Template _first;
  FollowingRequest._(
      this._first, this.owner, this.url, this.number, Map<PageForm, int> prior)
      : prior = Map.unmodifiable(prior);
}

class FollowingChoice {
  final FollowingRequest request;
  final Proposal result;
  final StudyPortion _page;
  const FollowingChoice._(this.request, this.result, this._page);

  static Future<FollowingChoice> create(FollowingRequest request,
      StudyPage page, Proposal? choice, Turn turn, Cancellation signal) async {
    final owner = request.owner;
    final layout = choice == null
        ? null
        : PageLesson.forStage(owner.stage, page, choice, turn);
    final updated = owner.level.forForm(page.source.form, layout);
    final effective = updated.revise(template: request._first);
    final task = _NextStudy(page.source, effective, request.url);
    final part = page.source.nodes.length < 120
        ? task.execute()
        : await runPageTask(request.url, Priority.opened, task,
            label: '整理后续页', cancel: signal);
    signal.check();
    if (part.entries.isEmpty) throw const FormatException('这个范围没有可读项目，请换一组。');
    return FollowingChoice._(request,
        Proposal(updated, owner.result, owner.score, owner.reason), part);
  }
}

/// A continuation is a sibling of the first page. It never increases the
/// plan depth. This cursor only accepts the last published next link.
class StudyCursor {
  Proposal _owner;
  final _forms = <PageForm, int>{};
  final Uri _origin;
  final ReadSource? reader;
  final Template _first;
  late Level _level = _owner.level.revise(template: _first);
  Uri? _next;
  int _number = 1;
  Source? _capture;
  Timer? _release;
  Source? get mismatch => _capture?.reusable == true ? _capture : null;
  void forget() {
    _release?.cancel();
    _release = null;
    _capture = null;
  }

  FollowingRequest? request({bool restart = false}) {
    final target = restart ? _owner.result.next : _next;
    return target == null
        ? null
        : FollowingRequest._(_first, _owner, target, restart ? 2 : _number + 1,
            restart ? const {} : _forms);
  }

  StudyPortion adopt(FollowingChoice selection) {
    final ticket = selection.request;
    if (!identical(_owner, ticket.owner) ||
        ticket.url != _next ||
        _number + 1 != ticket.number) {
      throw const FormatException('当前范围已变化。');
    }
    forget();
    _owner = selection.result;
    _level = _owner.level.revise(template: _first);
    return _append(selection._page, selection._page.expires);
  }

  StudyCursor(Journey journey, {this.reader})
      : _first = Template.learn(journey.choice!.result.hits,
            source: journey.page.source),
        _owner = journey.choice!,
        _origin = journey.page.source.url,
        _next = journey.choice!.result.next;

  Future<StudyPortion> advance(Uri request, Cancellation cancel,
      {Source? snapshot}) async {
    cancel.check();
    if (request != _next ||
        !pageAllowed(request, from: _origin) ||
        clientRoute(request) ||
        _level.visibleLater) {
      throw const FormatException('请在原网页继续选择。');
    }
    forget();
    final StudyPortion page;
    DateTime? expiry;
    if (snapshot != null || reader != null) {
      final Source source =
          snapshot ?? await cancel.bind<Source>(reader!(request));
      cancel.check();
      if (snapshot != null && !source.reusable) {
        throw const FormatException('之前读取的目录已过期。请重新加载。');
      }
      cancel.activity.enter(ReadStep.indexing);
      page = await runPageTask(
          request, Priority.opened, _NextStudy(source, _level, request),
          label: '目录后续页', cancel: cancel);
    } else {
      final response = await documents.transform(
          request, _nextSelection(_level, request),
          priority: Priority.opened, cancel: cancel);
      page = response.value;
      final life =
          response.cache.noStore ? Duration.zero : response.cache.freshness;
      if (life != null) expiry = DateTime.now().add(life);
    }
    cancel.check();
    if (request != _next) throw const Abandoned();
    final end = expiry ?? page.expires;
    if (page.entries.isEmpty) {
      final sample = page.mismatch;
      if (sample != null &&
          sample.reusable &&
          (end == null || end.isAfter(DateTime.now()))) {
        const cap = Duration(seconds: 75);
        final ttl = end?.difference(DateTime.now());
        final duration = ttl == null || ttl > cap ? cap : ttl;
        _capture = sample.withExpiry(duration);
        _release = Timer(duration, forget);
      }
      throw const FormatException('这一页的排版与首页不同，可重选后续页。');
    }
    return _append(page, end);
  }

  StudyPortion _append(StudyPortion page, DateTime? expiry) {
    _next = page.next;
    _number++;
    _forms.putIfAbsent(page.form, () => _number);
    return (
      form: page.form,
      requested: page.requested,
      url: page.url,
      next: page.next,
      notes: page.notes,
      expires: expiry,
      mismatch: null,
      entries: _owner.branches
          ? [
              for (final item in page.entries)
                FollowingSample._(_owner.result, _number, expiry, item),
            ]
          : page.entries
    );
  }
}
