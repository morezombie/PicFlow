import 'dart:convert';

import 'addresses.dart';
import 'markup.dart';
import 'model.dart';
import 'outcome.dart';
import 'published_page.dart';
import 'structured.dart';
import 'syndication.dart';

/// Decode a response exactly once. User-submitted snapshots are always
/// treated as DOM. An HTML fragment in JSON can enter the markup reader
/// once, never recursively re-dispatch itself as a new transport packet.
Source indexDocument(Uri url, String input, {bool rendered = false}) {
  if (directVideo(url) || directPicture(url)) return Source.file(url);
  if (rendered) return indexMarkup(url, input, rendered: true);
  final syndicated = Syndication.document(url, input);
  if (syndicated != null) return syndicated;
  final text = input.trimLeft();
  if (!text.startsWith('{') && !text.startsWith('[')) {
    return indexMarkup(url, input);
  }
  final Object? data;
  try {
    data = jsonDecode(text);
  } on FormatException {
    // Raw braces before ordinary markup do not establish a structured feed.
    if (text.contains('<')) return indexMarkup(url, input);
    throw const FormatException('网页返回的数据不完整。');
  }
  if (data is Map) {
    _stopOnError(data);
    final chunk = _MarkupChunk.from(data);
    if (chunk != null) return chunk.read(url);
  }
  return StructuredReader.document(url, data);
}

void _stopOnError(Map data) {
  final denied =
      data['login_required'] == true || data['requiresLogin'] == true;
  if (denied) throw const AccessNotice(Evidence.denied);
  if (data['success'] != false &&
      data['ok'] != false &&
      data['error'] == null) {
    return;
  }
  final code = data['status'] ?? data['statusCode'] ?? data['code'];
  switch (code) {
    case 401 || 403 || '401' || '403':
      throw const AccessNotice(Evidence.denied);
    case 404 || 410 || '404' || '410':
      throw const AccessNotice(Evidence.missing);
    case 429 || '429':
      throw const AccessNotice(Evidence.throttled);
  }
  if (data['success'] == false || data['ok'] == false) {
    throw const FormatException('网站未返回本页内容，请在原网页中查看。');
  }
}

class _MarkupChunk {
  final String html;
  final Map envelope;
  final Map owner;
  const _MarkupChunk(this.html, this.envelope, this.owner);
  static final _markup = RegExp(
      r'<(?:a|article|li|img|picture|div|figure|video|source|tr|section)\b',
      caseSensitive: false);

  static _MarkupChunk? from(Map root) {
    final data = root['data'];
    for (final body in [root, if (data is Map) data]) {
      if (body['@type'] != null ||
          body['@graph'] != null ||
          body['items'] is List ||
          body['results'] is List) continue;
      final markup = body['html'] ??
          body['items_html'] ??
          body['list_html'] ??
          body['posts_html'] ??
          body['content_html'];
      if (markup is! String || !_markup.hasMatch(markup)) continue;
      if (!identical(body, root)) _stopOnError(body);
      return _MarkupChunk(markup, root, body);
    }
    return null;
  }

  Source read(Uri url) {
    final body = indexMarkup(url, html);
    final page = PublishedPage.of(owner, url,
        outer: identical(owner, envelope) ? null : envelope);
    final link = page.link;
    return Source(url,
        title: body.title,
        surface: Surface.structured,
        form: PageForm.fragment,
        nodes: body.nodes,
        poster: body.poster,
        parents: body.parents,
        truncated: body.truncated,
        sections: body.sections,
        interactive: body.interactive || page.unresolved,
        embeddedPlayer: body.embeddedPlayer,
        navigation: [
          ...body.navigation,
          if (link != null) link,
        ]);
  }
}
