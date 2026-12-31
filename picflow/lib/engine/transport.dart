import 'media_fields.dart';
import 'dart:async';
import 'document_text.dart';
import 'workers.dart';
import 'dart:typed_data';

import 'addresses.dart';
import 'gateway.dart';
import 'http_links.dart';
import 'http_relations.dart';
import 'document_input.dart';
import 'model.dart';
import 'scheduling.dart';

typedef Downloaded<T> = ({T value, CacheHint cache});
final _maxDocument = Resource.page.maxBytes;

typedef CharsetReader = Future<String?> Function(
    Uint8List bytes, String charset);

class _DocumentTask<T> implements PageTask<T> {
  final Uri url;
  final Uint8List? bytes;
  final String? text;
  final String charset;
  final bool rendered;
  final List<DocumentRelation> relations;
  final T Function(Source) project;
  const _DocumentTask(this.url, this.project,
      {this.text,
      this.bytes,
      this.relations = const [],
      this.rendered = false,
      this.charset = 'utf-8'});

  @override
  T execute() {
    final html = text ?? DocumentText.decode(bytes!, charset);
    return project(HttpRelations.apply(
        indexDocument(url, html, rendered: rendered), relations));
  }
}

Future<Source> parseSource(Uri url, String html,
    {bool rendered = true, Cancellation? cancel}) {
  if (!pageAllowed(url) || html.isEmpty || html.length > _maxDocument) {
    return Future.error(const FormatException('无法读取该页面'));
  }
  return runPageTask(url, Priority.opened,
      _DocumentTask(url, _asSource, text: html, rendered: rendered),
      label: '网页内容索引', cancel: cancel);
}

typedef _Request = ({Uri url, Validators? previous});
Source _asSource(Source page) => page;

class Documents {
  final _bodies = InFlight<_Request, Transfer>();
  final _snapshots = InFlight<_Request, Source>();
  CharsetReader? decodeLegacy;
  void detach() {
    _bodies.detach();
    _snapshots.detach();
  }

  Future<Transfer> _fetch(
          _Request request, Priority priority, Cancellation? cancel) =>
      _bodies.join(
          request,
          priority,
          (control) => gateway.get(request.url, Resource.page,
              cancel: control, priority: priority, previous: request.previous),
          cancel: cancel);

  /// build must be a top-level function or a pure closure over serializable data.
  Future<Downloaded<T>> transform<T>(Uri url, T Function(Source) build,
      {Priority priority = Priority.opened,
      Cancellation? cancel,
      CacheHint? previous,
      T? fallback}) async {
    cancel?.check();
    if (!pageAllowed(url)) throw const FormatException('只能打开可浏览的 HTTPS 地址');
    if (clientRoute(url)) throw const FormatException('此目录需要在原网页中读取。');
    final key = (url: url.removeFragment(), previous: previous?.validators);
    cancel?.activity.enter(ReadStep.waiting);
    return documentQueue.run(url, priority,
        () => _project(key, build, priority, cancel, previous, fallback),
        cancel: cancel);
  }

  Future<Downloaded<T>> _project<T>(
      _Request key,
      T Function(Source) build,
      Priority priority,
      Cancellation? cancel,
      CacheHint? previous,
      T? fallback) async {
    final body = await _fetch(key, priority, cancel);
    cancel?.check();
    cancel?.activity.enter(ReadStep.indexing);
    final T output;
    if (body.unchanged) {
      if (fallback == null) throw const FormatException('页面缓存已过期，请刷新');
      output = fallback;
    } else if (body.direct) {
      final mime = body.mime ?? '';
      output = build(Source.file(body.url,
          video: directVideo(body.url) || videoMime(mime), mime: mime));
    } else {
      final charset = DocumentText.encoding(body.bytes,
          mime: body.mime, declaration: body.charset);
      String? text;
      if (!DocumentText.portable(charset)) {
        final decode = decodeLegacy;
        if (decode != null) {
          final conversion =
              decode(body.bytes, charset).timeout(const Duration(seconds: 8));
          text = await (cancel?.bind(conversion) ?? conversion);
        }
        if (text == null) throw const FormatException('此网页采用特殊字符编码，请从原网页读取。');
      }
      cancel?.check();
      output = await runPageTask(
          body.url,
          priority,
          _DocumentTask(body.url, build,
              relations: body.relations,
              text: text,
              bytes: text == null ? body.bytes : null,
              charset: charset),
          label: '网页索引与提取',
          cancel: cancel);
    }
    final policy = body.unchanged && previous != null
        ? body.cache.restrict(previous)
        : body.cache;
    return (value: output, cache: policy);
  }

  Future<Source> read(Uri url,
      {Priority priority = Priority.opened, Cancellation? cancel}) {
    if (clientRoute(url)) throw const FormatException('此目录需要在原网页中读取。');
    final key = (url: url.removeFragment(), previous: null);
    return _snapshots.join(key, priority, (signal) async {
      final response =
          await transform(url, _asSource, priority: priority, cancel: signal);
      final ttl =
          response.cache.noStore ? Duration.zero : response.cache.freshness;
      return ttl == null ? response.value : response.value.withExpiry(ttl);
    }, cancel: cancel);
  }
}

final documents = Documents();
Future<Source> readPage(Uri url) => documents.read(url);
Future<Source> readLinked(Uri url) => documents.read(url);

Future<T> projectRendered<T>(Uri url, String html, T Function(Source) build,
    {Cancellation? cancel}) {
  if (!pageAllowed(url) || html.isEmpty || html.length > _maxDocument) {
    return Future.error(const FormatException('无法读取这段内容'));
  }
  return runPageTask(url, Priority.opened,
      _DocumentTask(url, build, text: html, rendered: true),
      label: '原网页分段读取', cancel: cancel);
}
