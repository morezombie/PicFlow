import 'dart:typed_data';
import 'streams.dart';
import 'renditions.dart';
import 'addresses.dart';

part 'targets.dart';
part 'postings.dart';
part 'inventory.dart';
part 'work_topic.dart';

enum Kind { album, image, video }

/// A publisher may put several chapters or albums in one document.
/// Identity is local to that list. No synthetic URL or chapter number
/// is required to jump to a section.
class MediaSection {
  final String title;
  final bool chapter;
  MediaSection(this.title, {this.chapter = false});
}

class Entry {
  final Uri url, cover;
  final Kind kind;
  final String label;
  final MediaSection? section;
  final Uri? original, linkedThumbnail;
  final bool chapter;
  final bool readerLink;
  final WorkTopic? topic;
  final Renditions renditions;
  final List<MovieSource> streams;
  List<MovieSource> get availableStreams {
    if (kind != Kind.video) return const [];
    if (streams.isNotEmpty) return streams;
    final only = MovieSource.parse(url);
    return only == null ? const [] : [only];
  }

  bool get needsCover => kind == Kind.album && cover == url;

  /// Shared by discovery, reader, history and merge operations. This key
  /// is only for comparison. The resource URL itself is always preserved.
  late final String identity = sequenceIdentity(url);
  late final String searchTitle = label.toLowerCase();
  Entry(this.url, this.cover, this.label, this.kind,
      {this.original,
      this.section,
      this.streams = const [],
      this.linkedThumbnail,
      this.chapter = false,
      this.readerLink = false,
      this.topic,
      this.renditions = const Renditions.empty()});
  Entry withLabel(String name) => _copy(name, section);
  Entry inSection(MediaSection? value) =>
      value == null || kind == Kind.album ? this : _copy(label, value);
  Entry _copy(String name, MediaSection? group) => Entry(url, cover, name, kind,
      section: group,
      streams: streams,
      original: original,
      linkedThumbnail: linkedThumbnail,
      chapter: chapter,
      readerLink: readerLink,
      topic: topic,
      renditions: renditions);
  Entry asWork() => chapter ? _directory(false) : this;
  Entry asChapter() => chapter ? this : _directory(true);
  Entry _directory(bool isChapter) => Entry(url, cover, label, kind,
      streams: streams,
      section: section,
      topic: topic,
      original: original,
      linkedThumbnail: linkedThumbnail,
      readerLink: readerLink,
      chapter: isChapter,
      renditions: renditions);
}

/// Ordered page links. A page may contain one or several images.
class PanelLink extends Entry {
  PanelLink(Entry entry)
      : super(entry.url, entry.cover, entry.label, Kind.album,
            original: entry.original, renditions: entry.renditions);
}

enum Surface { html, rendered, direct, structured }

/// The shape of the actual payload. A fragment wrapped in JSON still
/// presents markup features, not the features of typed JSON records.
enum PageForm {
  document('普通网页'),
  fragment('网页片段'),
  records('数据列表'),
  feed('订阅文档'),
  visible('浏览器页面'),
  file('媒体文件');

  final String label;
  const PageForm(this.label);
}

enum Area { main, article, menu, related, sidebar, footer, unknown }

enum Landmark { next, previous, numbered, more }

/// Only meaningful within the source that supplied this link.
class PageRange {
  final int first, end;
  const PageRange(this.first, this.end);
  bool contains(int id) => id >= first && id < end;
}

class PageLink {
  final Uri url;
  final String label;
  final Landmark relation;
  final int confidence;
  final String? owner;
  final PageRange? range;
  final Set<String> features;
  const PageLink(
      this.url, this.label, this.relation, this.confidence, this.features,
      {this.owner, this.range});

  PageLink within(PageRange? value) => value == null
      ? this
      : PageLink(url, label, relation, confidence, features,
          owner: owner, range: value);
}

/// One occurrence. Repeated links to a work can play different roles in the
/// header, main list or footer. Deduplicate only *after* selecting a region.
class Occurrence {
  final int id;
  final Entry entry;
  final Area area;
  final int quality;
  final Set<String> features;
  final String? marker, heading;

  /// A local association from a cover to the link that owns it. Never
  /// emitted as a selector or followed unless also present as a real item.
  final Uri? destination;
  const Occurrence(this.id, this.entry, this.area, this.quality, this.features,
      {this.marker, this.heading, this.destination});
  bool has(String feature) => features.contains(feature);
}

enum ParentRelation {
  up('上一级'),
  breadcrumb('所在路径'),
  contents('目录'),
  category('分类');

  final String label;
  const ParentRelation(this.label);
}

class ParentLink {
  final Uri url;
  final String title;
  final ParentRelation relation;
  const ParentLink(this.url, this.title, this.relation);
}

class Source {
  final List<ParentLink> parents;
  final Uri url;
  final String title;
  final Surface surface;
  final PageForm form;
  final Entry? poster;
  final _SourceNodes _table;
  List<Occurrence> get nodes => _table.nodes;
  final List<PageLink> navigation;
  final Map<String, String> sections;
  final bool embeddedPlayer;
  final bool interactive;
  final bool truncated;
  final DateTime? expires;
  bool get reusable => expires == null || DateTime.now().isBefore(expires!);
  final String? note;
  Source(this.url,
      {required this.title,
      required this.surface,
      PageForm? form,
      this.poster,
      required Iterable<Occurrence> nodes,
      Iterable<PageLink> navigation = const [],
      Iterable<ParentLink> parents = const [],
      Map<String, String> sections = const {},
      this.embeddedPlayer = false,
      this.interactive = false,
      this.truncated = false,
      this.expires,
      this.note})
      : form = form ??
            switch (surface) {
              Surface.html => PageForm.document,
              Surface.rendered => PageForm.visible,
              Surface.direct => PageForm.file,
              Surface.structured => PageForm.records,
            },
        _table = _SourceNodes(nodes),
        navigation = List.unmodifiable(navigation),
        parents = List.unmodifiable(parents),
        sections = Map.unmodifiable(sections);

  // Changing the cache lifetime must not clone a large directory or
  // discard the indices that were just built in the worker.
  Source._view(Source page,
      {Duration? life,
      List<PageLink>? pages,
      List<ParentLink>? up,
      Map<String, String>? directories})
      : url = page.url,
        title = page.title,
        surface = page.surface,
        form = page.form,
        poster = page.poster,
        _table = page._table,
        navigation = pages ?? page.navigation,
        parents = up ?? page.parents,
        sections = directories ?? page.sections,
        embeddedPlayer = page.embeddedPlayer,
        interactive = page.interactive,
        truncated = page.truncated,
        note = page.note,
        expires = life == null ? page.expires : DateTime.now().add(life);

  Source withExpiry(Duration life) => Source._view(this, life: life);
  Source withRelations(List<PageLink> links, Iterable<ParentLink> ancestors,
          Map<String, String> menus) =>
      Source._view(this,
          pages: List.unmodifiable(links),
          up: List.unmodifiable(ancestors),
          directories: Map.unmodifiable(menus));

  factory Source.file(Uri url, {bool? video, String? mime}) {
    video ??= directVideo(url);
    final label = video ? '视频直链' : '图片直链';
    final stream = video ? MovieSource.parse(url, type: mime) : null;
    final entry = Entry(url, url, label, video ? Kind.video : Kind.image,
        streams: stream == null ? const [] : [stream]);
    return Source(url, title: label, surface: Surface.direct, nodes: [
      Occurrence(0, entry, Area.main, 100, const {'origin:file'})
    ]);
  }

  late final inventory = Inventory.of(this);
  TargetIndex get targets => _table.targets;
  Map<Kind, Map<String, List<int>>> get postings => _table.postings;
}

/// Posting lists keep document order and share their entire immutable
/// graph between the study session and its cache lifetime view.
class _SourceNodes {
  final List<Occurrence> nodes;
  _SourceNodes(Iterable<Occurrence> rows) : nodes = List.unmodifiable(rows);
  late final targets = TargetIndex(nodes);
  late final postings = _buildPostings(nodes);
}

typedef ReadSource = Future<Source> Function(Uri);
