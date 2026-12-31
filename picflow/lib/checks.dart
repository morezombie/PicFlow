import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'parser.dart';
import 'engine/origin_queue.dart';
import 'pages.dart';
import 'photo_store.dart';

String serverIssue(String message) => '网站服务器出错（$message），请稍后重试，无需修改解析规则。';

String subscriptionIssue(Object error, String stage) => switch (error) {
      PageMismatch() || SiteHandoff() => error.toString(),
      AccessNotice(:final message) => message,
      FormatException(:final message) => message,
      SiteCooldown(:final message) => message,
      HttpException(message: '网站验证') => '$stage需要网站验证',
      HttpException(message: 'HTTP 401') => '读取$stage需要原站授权。',
      HttpException(message: 'HTTP 403') => '网站拒绝读取$stage（403），无需修改规则。',
      HttpException(message: 'HTTP 429') => '网站限制访问频率，请稍后再试（429）',
      HttpException(message: 'HTTP 404') => '找不到$stage（404），请检查网址。',
      HttpException(:final message) when message.startsWith('HTTP 5') =>
        serverIssue(message),
      HttpException(:final message)
          when RegExp(r'^HTTP \d{3}$').hasMatch(message) =>
        '$stage读取失败 · $message',
      HttpException() => '$stage连接中断，可稍后重试。',
      TimeoutException() => '$stage读取超时，请稍后重试。',
      HandshakeException() => '$stage安全连接失败',
      SocketException() => '$stage连接失败，请检查网络。',
      _ => '$stage读取失败，请稍后重试。'
    };

Future<bool> _decodes(Uri url, Uri ref, {Cancellation? cancel}) async {
  final bytes =
      await photos.fetch(url, ref, cancel: cancel, priority: Priority.batch);
  final codec = await ui.instantiateImageCodec(bytes,
      targetWidth: 160, allowUpscaling: false);
  try {
    final frame = await codec.getNextFrame();
    try {
      return frame.image.width > 24 && frame.image.height > 24;
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

// Probe metadata only. Successful HTTP responses can still be HTML error
// pages. A valid media type does not guarantee codec support or playback.
Future<bool?> videoResponse(Uri url, Uri ref, {Cancellation? cancel}) async {
  final response = await gateway.get(url, Resource.metadata,
      priority: Priority.batch, ref: ref, cancel: cancel);
  final status = response.status;
  if (status == 405 || status == 501 || status == 403) return null;
  if (status != 200 && status != 206) throw HttpException('HTTP $status');
  final mime = response.mime;
  if (mime == null || mime == 'application/octet-stream') return null;
  if (response.length == 0) return false;
  return videoMime(mime);
}

Future<Evidence> checkSample(Entry item, Uri ref,
    {Cancellation? cancel}) async {
  if (item.kind == Kind.video) {
    return switch (await videoResponse(item.url, ref, cancel: cancel)) {
      true => Evidence.address,
      false => Evidence.unavailable,
      null => Evidence.uncertain,
    };
  }
  return await _decodes(item.url, ref, cancel: cancel)
      ? Evidence.sampled
      : Evidence.unavailable;
}

/// Invoked only by the explicit subscription-health action. Neither a
/// playlist URL nor a successful HEAD request establishes actual playback.
Future<ReadReport> checkFeed(Uri url, ReadPlan plan,
    {Cancellation? cancel}) async {
  final visited = <Uri>{};
  var target = url;
  var level = plan;
  final started = DateTime.now().millisecondsSinceEpoch;
  ReadReport report(Evidence state) =>
      ReadReport(state, depth: state.usable ? null : level.cursor, at: started);
  try {
    while (visited.add(target)) {
      cancel?.check();
      if (level.needsVisiblePage) return report(Evidence.browser);
      final doc = await pages.load((url: target, plan: level),
          cancel: cancel, refresh: true, priority: Priority.batch);
      if (doc.stale) return report(Evidence.stale);
      level = doc.resolved ?? level;
      if (level.needsVisiblePage) return report(Evidence.browser);
      final item = doc.entries.first;
      if (level.terminal) {
        final result = await checkSample(item, doc.url, cancel: cancel);
        cancel?.check();
        return report(result);
      }
      target = item.url;
      level = level.child;
    }
    return report(Evidence.circle);
  } on PageMismatch catch (error) {
    return report(error.needsBrowser ? Evidence.browser : Evidence.changed);
  } catch (e) {
    return report(Evidence.of(e));
  }
}

Future<void> checkFeeds(
    Map<String, ReadPlan> feeds, void Function(String, ReadReport) report,
    {bool Function()? stopped,
    Future<ReadReport> Function(Uri, ReadPlan)? check}) async {
  await OriginQueue(concurrency: 3).drain(feeds.keys,
      stopped: () => stopped?.call() == true,
      defer: (url) => report(url, ReadReport.now(Evidence.deferred)),
      process: (url) async {
        final result = await (check ?? checkFeed)(Uri.parse(url), feeds[url]!);
        if (stopped?.call() != true) report(url, result);
        return result.evidence.pause;
      });
}
