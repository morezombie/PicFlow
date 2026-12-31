part of 'browser.dart';

/// Each toolbar has one slot. A new request, navigation or dismissal
/// releases everything not yet acknowledged by the visible browser.
class _CaptureBridge {
  static const channel = MethodChannel('local.picflow/segments');
  final Uri start;
  final CaptureSegment? stage;
  final WebWalk? walk;
  _CaptureBridge(this.start, {this.stage, this.walk});

  Cancellation? _current;
  CaptureStep? _pending;
  int _ticket = 0;

  void _discard() {
    _current?.cancel();
    _current = null;
    _pending = null;
  }

  Future<dynamic> handle(MethodCall call) async {
    if (call.method == 'discard') {
      _discard();
      return null;
    }
    if (call.method == 'commit') {
      final step = _pending;
      _pending = null;
      if (step == null || call.arguments != _ticket) {
        throw PlatformException(code: 'location', message: '网页已变化，请重新读取。');
      }
      try {
        return step.accept();
      } on Abandoned {
        throw PlatformException(code: 'closed', message: '读取已取消，请关闭后重试。');
      } finally {
        _discard();
      }
    }
    _discard();
    final ticket = ++_ticket;
    final request = _current = Cancellation();
    try {
      final pending = await _prepare(call, request);
      request.check();
      _pending = pending;
      return ticket;
    } on Abandoned {
      throw PlatformException(code: 'changed', message: '页面已切换，请重新读取。');
    } on FormatException catch (e) {
      throw PlatformException(code: 'selection', message: e.message);
    } catch (_) {
      throw PlatformException(
          code: 'selection', message: '暂未找到已选内容，请等待加载或重选范围。');
    }
  }

  Future<CaptureStep> _prepare(MethodCall call, Cancellation request) async {
    if (call.method == 'undo' && walk != null) return walk!.undo();
    final args = call.arguments;
    if (args is! Map) throw const FormatException('网页内容不完整。');
    final uri = webLocation(args['url'] as String? ?? '');
    final html = args['html'];
    if (uri == null || !pageAllowed(uri, from: start)) {
      throw const FormatException('请返回原站点再读取。');
    }
    if (html is! String || html.isEmpty || html.length > 5000000) {
      throw const FormatException('这段内容为空或过大。');
    }
    if (stage != null && call.method == 'stage') {
      if (pageIdentity(uri) != pageIdentity(start)) {
        throw const FormatException('请返回原页面。分段读取只收集同一页的内容。');
      }
      return stage!(uri, html, request);
    }
    if (walk != null &&
        (call.method == 'directory' || call.method == 'finish')) {
      return walk!.capture(uri, html,
          finish: call.method == 'finish', request: request);
    }
    throw const FormatException('当前模式不支持此操作。');
  }

  Future<bool> open() async {
    if (!pageAllowed(start)) throw const FormatException('无法打开这个地址。');
    channel.setMethodCallHandler(handle);
    try {
      final result = await _channel.invokeMapMethod<String, String>(
          walk == null ? 'collect' : 'teach', '$start');
      return result?['accepted'] == 'yes';
    } on PlatformException catch (e) {
      throw FormatException(e.message ?? '原网页暂时不可用');
    } on MissingPluginException {
      throw const FormatException('当前平台不支持网页选取。');
    } finally {
      channel.setMethodCallHandler(null);
      _discard();
    }
  }
}

Future<bool> collectVisible(Uri page, CaptureSegment stage) =>
    _exclusive(() => _CaptureBridge(page, stage: stage).open());

Future<Journey?> guideInBrowser(Uri start, {required int available}) =>
    _exclusive(() async {
      final walk = WebWalk(start, available: available);
      try {
        final saved = await _CaptureBridge(start, walk: walk).open();
        return saved ? walk.result : null;
      } finally {
        walk.dispose();
      }
    });
