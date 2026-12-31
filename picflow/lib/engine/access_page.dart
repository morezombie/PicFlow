import 'package:html/dom.dart';

import 'layout.dart';
import 'page_metadata.dart';
import 'model.dart';
import 'outcome.dart';

/// Interpret only top-level publication signals. A sign-in link in the
/// toolbar or a comment form cannot by itself invalidate a public document.
class AccessPage {
  static final _login = RegExp(
      r'^(?:(?:请先|需要|请)?(?:登录|登入|登錄|登陆)(?:后|後|以|才|账号|會員|会员|查看|访问|繼續|继续|$)|'
      r'(?:log\s*in|sign\s*in|login required|authentication required|members only)(?:\b|$))',
      caseSensitive: false);
  static final _check = RegExp(
      r'^(?:安全验证|安全驗證|人机验证|人機驗證|验证码|验证您|验证你|'
      r'verify (?:that )?you|are you (?:a )?(?:robot|human)|security check|'
      r'checking your browser|human verification|just a moment(?:\.{1,3}|…)?$)',
      caseSensitive: false);
  static final _gone = RegExp(
      r'^(?:(?:404|410)(?:\s|[-–|:]|$)|(?:page|content|post) not found\b|'
      r'(?:该|此)?(?:页面|作品|文章)(?:已删除|不存在|找不到))',
      caseSensitive: false);
  static final _denied = RegExp(
      r'^(?:403(?:\s|$)|access denied\b|forbidden(?:\s|$)|禁止访问|访问被拒绝|没有访问权限)',
      caseSensitive: false);

  static void inspect(Document doc, Source source, PageMetadata metadata) {
    final heading = metadata.heading;
    final signs = [
      if (heading != null) elementLabel(heading),
      if (metadata.title != null) source.title.trim(),
    ];
    final login = signs.any(_login.hasMatch);
    final check = signs.any(_check.hasMatch);
    final missing = signs.any(_gone.hasMatch);
    final denied = signs.any(_denied.hasMatch);
    if (!login && !check && !missing && !denied) return;
    // Avoid treating a post with a status-like title as an access notice.
    if (source.nodes.any((n) =>
        (n.area == Area.article || n.area == Area.main) &&
        (n.entry.kind == Kind.video ||
            n.has('hint:original') ||
            n.has('hint:chapter') ||
            n.has('hint:primary-entity') ||
            n.has('hint:standalone') && n.has('hint:large')))) return;
    final corroborated = signs.length == 2;
    if (check &&
        (source.nodes.isEmpty ||
            corroborated && signs.every(_check.hasMatch) ||
            doc.querySelector(
                    'form[id*="challenge"],[class*="captcha"],[id*="captcha"]') !=
                null)) {
      throw const AccessNotice(Evidence.challenge);
    }
    if (login &&
        (doc.querySelector('form input[type="password"]') != null ||
            corroborated && signs.every(_login.hasMatch))) {
      throw const AccessNotice(Evidence.denied);
    }
    if (missing &&
        (source.nodes.isEmpty || corroborated && signs.every(_gone.hasMatch))) {
      throw const AccessNotice(Evidence.missing);
    }
    if (denied &&
        (source.nodes.isEmpty ||
            corroborated && signs.every(_denied.hasMatch))) {
      throw const AccessNotice(Evidence.denied);
    }
  }
}
