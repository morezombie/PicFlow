import 'media_fields.dart';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'addresses.dart';
import 'http_links.dart';
import 'scheduling.dart';

typedef Validators = ({String? etag, String? modified});

enum Resource {
  page(8388608, '网页超过 8 MB，请在原网页中选取'),
  photo(16000000, '图片超过 16 MB'),
  metadata(0, '');

  final int maxBytes;
  final String sizeError;
  const Resource(this.maxBytes, this.sizeError);
}

class CacheHint {
  final Validators? validators;
  final Duration? freshness;
  final Duration whileUpdating;
  final bool noStore, allowStale;
  const CacheHint(
      {this.validators,
      this.freshness,
      this.whileUpdating = Duration.zero,
      this.noStore = false,
      this.allowStale = true});

  /// A redirect chain is only as reusable as its most restrictive hop.
  /// Never send an entity tag to a different resource.
  CacheHint restrict(CacheHint other, {bool redirected = false}) {
    if (noStore || other.noStore) {
      return const CacheHint(noStore: true, allowStale: false);
    }
    final a = freshness, b = other.freshness;
    final life = b == null || a != null && a < b ? a : b;
    return CacheHint(
      freshness: life,
      whileUpdating: whileUpdating < other.whileUpdating
          ? whileUpdating
          : other.whileUpdating,
      allowStale: allowStale && other.allowStale && life != Duration.zero,
      validators: redirected ? null : validators ?? other.validators,
    );
  }

  static final _background =
      RegExp(r'(?:^|,)\s*stale-while-revalidate\s*=\s*"?(\d+)"?\s*(?:,|$)');
  static final _age = RegExp(r'(?:^|[,\s])max-age\s*=\s*"?(\d+)');
  factory CacheHint.headers(HttpHeaders headers,
      {Validators? previous, bool redirected = false}) {
    final rules =
        headers[HttpHeaders.cacheControlHeader]?.join(',').toLowerCase() ?? '';
    final forbid = rules.contains('no-store') ||
        headers['vary']
                ?.expand((s) => s.split(','))
                .any((s) => s.trim() == '*') ==
            true;
    if (forbid) return const CacheHint(noStore: true, allowStale: false);
    final revalidate = rules.contains('no-cache') ||
        rules.isEmpty &&
            headers['pragma']
                    ?.any((s) => s.toLowerCase().contains('no-cache')) ==
                true;
    final seconds = int.tryParse(_age.firstMatch(rules)?[1] ?? '');
    final age = int.tryParse(headers['age']?.firstOrNull ?? '') ?? 0;
    Duration? freshness;
    if (revalidate) {
      freshness = Duration.zero;
    } else if (seconds != null) {
      freshness = Duration(
          seconds: (seconds - (age < 0 ? 0 : age)).clamp(0, 86400).toInt());
    } else if (headers['expires']?.firstOrNull case final expires?) {
      try {
        final expiry = HttpDate.parse(expires);
        freshness = Duration(
            seconds: expiry
                .difference(DateTime.now())
                .inSeconds
                .clamp(0, 86400)
                .toInt());
      } on Exception {
        freshness = Duration.zero;
      }
    }
    final background = int.tryParse(_background.firstMatch(rules)?[1] ?? '');
    // With no explicit lifetime the app assigns a short memory-only TTL.
    // An explicit server lifetime needs its own stale-while-revalidate grant.
    final grace = background ?? (freshness == null ? 60 : 0);
    final tag = headers['etag']?.firstOrNull ?? previous?.etag;
    final modified =
        headers['last-modified']?.firstOrNull ?? previous?.modified;
    return CacheHint(
      validators: redirected || tag == null && modified == null
          ? null
          : (etag: tag, modified: modified),
      freshness: freshness,
      whileUpdating: Duration(seconds: grace.clamp(0, 120).toInt()),
      allowStale: !revalidate &&
          !rules.contains('must-revalidate') &&
          freshness != Duration.zero,
    );
  }
}

/// Cross-site redirects end the current document job, releasing its
/// queue slots while the user decides whether to open a different site.
class SiteHandoff implements Exception {
  final Uri from, target;
  final CacheHint cache;
  const SiteHandoff(this.from, this.target, this.cache);
  @override
  String toString() => '页面跳转到 ${target.authority}，请从该站重新添加。';
}

class Transfer {
  final Uri url;
  final Uint8List bytes;
  final int status, length;
  final String? mime, charset;
  final bool direct;
  final List<DocumentRelation> relations;
  final CacheHint cache;
  final Uri? redirect;
  bool get unchanged => status == 304;
  Transfer(this.url,
      {Uint8List? bytes,
      this.status = 200,
      this.length = -1,
      this.mime,
      this.charset,
      this.direct = false,
      this.relations = const [],
      this.cache = const CacheHint(),
      this.redirect})
      : bytes = bytes ?? Uint8List(0);
}

/// Network admission is per hop. A redirect releases its old origin's slot
/// before requesting another, preventing origin starvation and lock cycles.
class Gateway {
  final TaskQueue queue;
  final _client = HttpClient()
    ..idleTimeout = const Duration(seconds: 25)
    ..maxConnectionsPerHost = 5
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = 'PicFlow/2.0';
  Gateway(this.queue);

  Future<Transfer> get(Uri start, Resource resource,
      {required Priority priority,
      Cancellation? cancel,
      Uri? ref,
      void Function(List<int>)? onImageChunk,
      Validators? previous}) async {
    cancel?.check();
    if (!pageAllowed(start) || ref != null && !valid(ref)) {
      throw const FormatException('地址无效');
    }
    final signal = Cancellation()..raise(priority);
    final detach = cancel?.listen(signal.cancel);
    final unbind = cancel?.onPromote(signal.raise);
    final forward = resource == Resource.page && cancel != null
        ? signal.activity.listen(cancel.activity.update)
        : null;
    final limit = Timer(
        Duration(seconds: resource == Resource.metadata ? 15 : 35),
        signal.cancel);
    var target = start;
    final seen = <Uri>{};
    CacheHint? redirects;
    try {
      for (var i = 0; i <= 5; i++) {
        signal.check();
        if (!pageAllowed(target) || !seen.add(target)) {
          throw const FormatException('已停止操作或重复跳转');
        }
        if (resource == Resource.page && target.origin != start.origin) {
          throw SiteHandoff(start, target, redirects ?? const CacheHint());
        }
        if (resource == Resource.page &&
            (directVideo(target) || directPicture(target))) {
          return Transfer(target,
              direct: true, cache: redirects ?? const CacheHint());
        }
        final here = target;
        if (resource == Resource.page) signal.activity.enter(ReadStep.waiting);
        final result = await queue.run(
            here,
            priority,
            () => _hop(here, resource, signal,
                ref: ref,
                onImageChunk: onImageChunk,
                previous: i == 0 ? previous : null,
                redirected: i > 0,
                redirects: redirects),
            cancel: signal);
        signal.check();
        final next = result.redirect;
        if (next == null) return result;
        redirects = result.cache;
        target = next;
      }
      throw const FormatException('跳转次数过多');
    } catch (e) {
      cancel?.check();
      if (!limit.isActive) throw TimeoutException('获取内容超时');
      rethrow;
    } finally {
      limit.cancel();
      detach?.call();
      unbind?.call();
      forward?.call();
      signal.cancel();
    }
  }

  static void _discardRequest(HttpClientRequest request) {
    // A pending connection can finish after its reader has left. Drain the
    // abort error even if no one reached close() to await the response.
    request.done.ignore();
    request.abort(const Abandoned());
  }

  Future<Transfer> _hop(Uri target, Resource resource, Cancellation signal,
      {Uri? ref,
      void Function(List<int>)? onImageChunk,
      Validators? previous,
      required bool redirected,
      required CacheHint? redirects}) async {
    signal.check();
    if (resource == Resource.page) signal.activity.enter(ReadStep.connecting);
    final opening = resource == Resource.metadata
        ? _client.headUrl(target)
        : _client.getUrl(target);
    final req = await signal.bind(opening, release: _discardRequest);
    req.followRedirects = false;
    final detach = signal.listen(() => _discardRequest(req));
    try {
      signal.check();
      if (previous?.etag case final etag?) {
        req.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
      }
      if (previous?.modified case final modified?) {
        req.headers.set(HttpHeaders.ifModifiedSinceHeader, modified);
      }
      if (ref != null) {
        req.headers.set(HttpHeaders.refererHeader, '${ref.origin}/');
      }
      req.headers.set(
          HttpHeaders.acceptHeader,
          switch (resource) {
            Resource.page =>
              'text/html,application/xhtml+xml;q=0.95,application/json;q=0.8,application/rss+xml;q=0.8,application/atom+xml;q=0.8,*/*;q=0.3',
            Resource.photo => 'image/webp,image/*,*/*;q=0.2',
            Resource.metadata => '*/*'
          });
      final response =
          await req.close().timeout(const Duration(seconds: 15), onTimeout: () {
        req.abort();
        throw TimeoutException('服务器响应超时');
      });
      final headers = response.headers;
      final status = response.statusCode;
      final hint = CacheHint.headers(headers,
          previous: status == 304 ? previous : null,
          redirected: redirected || response.isRedirect);
      final cache =
          redirects == null ? hint : hint.restrict(redirects, redirected: true);
      Future<void> discard() => response.listen(null).cancel();
      if (response.isRedirect) {
        final next = resolveWeb(
            target, headers[HttpHeaders.locationHeader]?.firstOrNull);
        await discard();
        if (next == null) throw const FormatException('跳转地址无效');
        return Transfer(target, status: status, redirect: next, cache: cache);
      }
      if (status == 429 || status == 503 && headers['retry-after'] != null) {
        final pause =
            queue.delay(target, status, headers['retry-after']?.firstOrNull);
        await discard();
        throw pause;
      }
      if (headers['cf-mitigated']?.contains('challenge') == true) {
        await discard();
        throw const HttpException('网站验证');
      }
      if (status == 304 && previous != null) {
        await discard();
        return Transfer(target, status: status, cache: cache);
      }
      final mime = headers[HttpHeaders.contentTypeHeader]
          ?.firstOrNull
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      if (resource == Resource.metadata) {
        await discard();
        return Transfer(target,
            status: status,
            mime: mime,
            length: response.contentLength,
            cache: cache);
      }
      if (status != 200) {
        await discard();
        throw HttpException('HTTP $status');
      }
      if (resource == Resource.page &&
          mime != null &&
          (imageMime(mime) || videoMime(mime))) {
        await discard();
        return Transfer(target, direct: true, mime: mime, cache: cache);
      }
      if (resource == Resource.photo &&
          mime != null &&
          (mime.startsWith('text/') ||
              videoMime(mime) ||
              mime == 'application/json' ||
              mime == 'image/svg+xml')) {
        await discard();
        throw const FormatException('原站未返回可显示的图片');
      }
      if (response.contentLength > resource.maxBytes) {
        await discard();
        throw FormatException(resource.sizeError);
      }
      String? charset;
      if (resource == Resource.page && mime != null) {
        try {
          charset = headers.contentType?.charset;
        } on Exception {/* Prefer an in-document charset. */}
      }
      if (resource == Resource.page) signal.activity.enter(ReadStep.receiving);
      final bytes = await _consume(response, resource, signal,
          resource == Resource.photo ? onImageChunk : null);
      return Transfer(target,
          bytes: bytes,
          length: bytes.length,
          mime: mime,
          charset: charset,
          relations: resource == Resource.page
              ? HttpLinks.parse(target, headers['link'])
              : const [],
          cache: cache);
    } finally {
      detach();
    }
  }

  Future<Uint8List> _consume(HttpClientResponse response, Resource resource,
      Cancellation signal, void Function(List<int>)? observe) async {
    final buffer = BytesBuilder(copy: false);
    final chunks =
        StreamIterator(response.timeout(const Duration(seconds: 12)));
    Future<void>? closing;
    Future<void> close() => closing ??= chunks.cancel();
    final detach = signal.listen(() => unawaited(close()));
    try {
      while (await chunks.moveNext()) {
        signal.check();
        final part = chunks.current;
        if (buffer.length + part.length > resource.maxBytes) {
          throw FormatException(resource.sizeError);
        }
        observe?.call(part);
        buffer.add(part);
        if (resource == Resource.page) signal.activity.received(buffer.length);
      }
      signal.check();
      if (buffer.isEmpty) {
        throw FormatException(resource == Resource.page ? '网页没有内容' : '空图片');
      }
      return buffer.takeBytes();
    } finally {
      detach();
      await close();
    }
  }
}

final gateway = Gateway(networkQueue);
