import 'dart:async';
import 'dart:io';
import 'scheduling.dart';
import 'gateway.dart' show SiteHandoff;

enum Evidence {
  draft('已选择 · 待读取'),
  original('原站直读'),
  browser('需从原网页读取'),
  displayed('正文图片已显示'),
  sampled('抽查首图可显示'),
  address('视频地址有响应 · 待播放'),
  uncertain('需要实际播放'),
  played('视频已播放'),
  stale('暂时离线 · 上次内容'),
  changed('内容范围需重选'),
  unavailable('媒体暂不可用'),
  denied('原站限制访问'),
  challenge('原站要求验证'),
  throttled('原站限流 · 请稍后再试'),
  missing('页面已失效'),
  server('原站服务异常'),
  connection('连接失败'),
  timeout('读取超时'),
  deferred('同站暂停 · 未读取'),
  cancelled('已停止'),
  circle('出现循环链接'),
  redirected('网页跳转到其他站点'),
  failed('暂时无法读取');

  final String title;
  const Evidence(this.title);
  bool get usable => this == displayed || this == played || this == sampled;
  bool get needsAttention =>
      const {changed, unavailable, missing, circle, redirected}.contains(this);
  bool get pause => this == throttled || this == challenge || this == denied;
  bool get transient =>
      const {connection, timeout, server, throttled}.contains(this);

  static Evidence of(Object error) => switch (error) {
        AccessNotice(:final evidence) => evidence,
        Abandoned() => cancelled,
        SiteHandoff() => redirected,
        SiteCooldown() => throttled,
        TimeoutException() => timeout,
        SocketException() || HandshakeException() => connection,
        HttpException(message: '网站验证') => challenge,
        HttpException(message: 'HTTP 401' || 'HTTP 403') => denied,
        HttpException(message: 'HTTP 404' || 'HTTP 410') => missing,
        HttpException(message: 'HTTP 429') => throttled,
        HttpException(:final message) when message.startsWith('HTTP 5') =>
          server,
        _ => failed
      };
}

/// A web document may itself be a notice even on HTTP success.
/// Retain only a category, never its response body or error page title.
class AccessNotice implements Exception {
  final Evidence evidence;
  const AccessNotice(this.evidence);
  String get message => switch (evidence) {
        Evidence.challenge => '网站返回验证页。请打开原网页查看，修改内容范围无法解决。',
        Evidence.denied => '原站限制访问或需要登录。可打开原网页查看。',
        Evidence.missing => '网站提示内容不存在。请核对页面或从上一级重新选择。',
        _ => evidence.title,
      };
  @override
  String toString() => message;
}

/// Only categorical results are persistent. Never serialize the URL of a
/// failed redirect, platform exception text, a response body or credentials.
class ReadReport {
  final Evidence evidence;
  final int? depth;
  final int at;
  const ReadReport(this.evidence, {this.depth, this.at = 0});
  factory ReadReport.now(Evidence evidence, {int? depth}) =>
      ReadReport(evidence,
          depth: depth, at: DateTime.now().millisecondsSinceEpoch);
  String get label =>
      depth == null ? evidence.title : '第 ${depth! + 1} 层 · ${evidence.title}';
  bool get usable => evidence.usable;
  Map<String, Object> toJson() => {
        'code': evidence.name,
        if (depth != null) 'level': depth!,
        if (at > 0) 'at': at
      };

  static ReadReport? decode(Object? data) {
    if (data is! Map) return null;
    final value =
        Evidence.values.where((e) => e.name == data['code']).firstOrNull;
    if (value == null) return null;
    final depth = data['level'], time = data['at'];
    return ReadReport(value,
        depth: depth is int && depth >= 0 && depth < 32 ? depth : null,
        at: time is int ? time : 0);
  }

  /// A skipped job or an HTTP header alone cannot negate an observation
  /// made when the user opened the actual media.
  bool supersedes(ReadReport? previous) {
    if (evidence == Evidence.cancelled) return false;
    if (previous == null) return true;
    if (previous.at > at) return false;
    if (evidence == Evidence.deferred && previous.evidence != Evidence.draft) {
      return false;
    }
    if (previous.usable &&
        const {Evidence.address, Evidence.uncertain}.contains(evidence)) {
      return false;
    }
    return true;
  }
}
