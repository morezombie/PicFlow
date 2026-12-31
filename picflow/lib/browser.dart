import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'parser.dart';
import 'library.dart';

part 'browser_capture.dart';

const _channel = MethodChannel('local.picflow/browser');
bool get browserAvailable =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Acquire before installing platform handlers. Otherwise an overlapping
/// operation can replace a live callback even when Android declines to open.
bool _browserActive = false;
Future<T> _exclusive<T>(Future<T> Function() work) async {
  if (_browserActive) throw const FormatException('请先完成当前网页操作。');
  _browserActive = true;
  try {
    return await work();
  } finally {
    _browserActive = false;
  }
}

Future<void> clearSiteData() => _exclusive(() async {
      try {
        await _channel.invokeMethod<void>('clearSiteData');
      } on PlatformException catch (e) {
        throw FormatException(e.message ?? '系统暂时无法清理网页数据');
      } on MissingPluginException {
        throw const FormatException('此平台无法清理网页数据');
      }
    });

/// Browse the subscription as published, without requesting a DOM snapshot.
Future<void> openOriginal(Uri requested) => _exclusive(() async {
      if (!valid(requested)) throw const FormatException('仅支持 HTTPS 页面');
      try {
        await _channel.invokeMethod<void>('original', requested.toString());
      } on PlatformException catch (e) {
        throw FormatException(e.message ?? '系统浏览器不可用');
      } on MissingPluginException {
        throw const FormatException('当前平台暂不支持内置浏览器');
      }
    });

/// A dismissed browser leaves the current list and its cache untouched.
Future<Source?> openBrowser(Uri requested, {bool sections = false}) =>
    _exclusive(() async {
      if (!valid(requested)) throw const FormatException('仅支持 HTTPS 页面');
      try {
        final snapshot = await _channel.invokeMapMethod<String, String>(
            sections ? 'sections' : 'open', requested.toString());
        if (snapshot == null) return null;
        final actual = webLocation(snapshot['url'] ?? '');
        if (actual == null ||
            !valid(actual) ||
            actual.origin != requested.origin) {
          throw const FormatException('页面已离开原站点，请单独添加新地址。');
        }
        final html = snapshot['html'] ?? '';
        if (html.isEmpty || html.length > 5000000) {
          throw const FormatException('页面为空或超过 5 MB');
        }
        return parseSource(actual, html);
      } on PlatformException catch (e) {
        throw FormatException(e.message ?? '系统浏览器不可用');
      } on MissingPluginException {
        throw const FormatException('当前平台暂不支持内置浏览器');
      }
    });

/// Read the available categories only when adding a site.
Future<Source> readSections(Uri url) async {
  if (!valid(url) || subscriptionAction(url) || directVideo(url)) {
    throw const FormatException('此地址不适合订阅');
  }
  final page = await openBrowser(url, sections: true);
  if (page == null) throw const FormatException('已取消网页读取');
  if (subscriptionAction(page.url)) throw const FormatException('请先确认原站访问权限');
  return page;
}

Future<bool> playNative(Entry film, Uri ref) async {
  final options = film.availableStreams;
  if (options.isEmpty || !valid(ref)) {
    throw const FormatException('未找到可播放的视频地址');
  }
  return await _channel.invokeMethod<bool>('play', {
        'streams': [for (final stream in options) '${stream.url}'],
        'types': [for (final stream in options) stream.mime ?? ''],
        'labels': [for (final stream in options) stream.label],
        'ref': '$ref',
        'title': film.label,
      }) ??
      false;
}

Uri checkedSiteLink(Uri start, String value) {
  final uri = webLocation(value);
  if (uri == null ||
      !valid(uri) ||
      uri.origin != start.origin ||
      subscriptionAction(uri) ||
      directVideo(uri)) {
    throw const FormatException('请打开本站的栏目或作品页');
  }
  return uri;
}

/// These callbacks originate in the native toolbar, never in page JavaScript.
Future<MapEntry<String, String>?> browseSite(Uri start,
        {bool picking = false, bool allowSubscription = true, Uri? target}) =>
    _exclusive(() async {
      checkedSiteLink(start, '$start');
      if (target != null) checkedSiteLink(start, '$target');
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'siteMark') throw MissingPluginException();
        final args = call.arguments as Map;
        final url = checkedSiteLink(start, args['url'] as String);
        final action = args['action'] as String;
        if (action != 'state') {
          final title = (args['title'] as String? ?? '').trim();
          final item =
              Entry(url, url, title.isEmpty ? url.host : title, Kind.album);
          library.toggle(Mark.values.byName(action),
              Saved(item, start, null, original: true));
          await library.flushed;
          if (library.error != null) throw PlatformException(code: 'save');
        }
        return {
          for (final mark in Mark.values) mark.name: library.has(mark, url)
        };
      });
      try {
        final result = await _channel.invokeMapMethod<String, String>(
            picking
                ? 'pickSite'
                : allowSubscription
                    ? 'readSite'
                    : 'bookmark',
            !allowSubscription
                ? {
                    'url': '$start',
                    if (target != null && start != target) 'target': '$target'
                  }
                : '$start');
        if (result == null) return null;
        final url = checkedSiteLink(start, result['url'] ?? '');
        final title = result['title']?.trim() ?? '';
        return MapEntry('$url', title.isEmpty ? url.host : title);
      } on PlatformException catch (e) {
        throw FormatException(e.message ?? '原站打开失败');
      } on MissingPluginException {
        throw const FormatException('当前平台不支持内置浏览器');
      } finally {
        _channel.setMethodCallHandler(null);
      }
    });
