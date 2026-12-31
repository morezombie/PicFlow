import 'package:html/dom.dart';
import 'model.dart';

/// Marks belong to a submitted browser snapshot. They are never read from
/// a normal HTTP page. A node may contribute both a card and its artwork.
class MarkBindings {
  final Map<Element, String> _pending = {};
  MarkBindings(Document doc) {
    for (final element in doc.querySelectorAll('[data-pf-mark]')) {
      final mark = element.attributes['data-pf-mark'];
      if (mark != 'include' && mark != 'exclude') continue;
      _pending[element] = mark!;
    }
  }

  String? take(Element element, Kind kind) {
    if (!_pending.containsKey(element)) return null;
    final role = element.attributes['data-pf-role'];
    if (role == 'link' && kind != Kind.album ||
        role == 'image' && kind != Kind.image ||
        role == 'video' && kind != Kind.video ||
        role == 'media' && kind == Kind.album) return null;
    return _pending.remove(element);
  }

  void complete() {
    if (_pending.isEmpty) return;
    final invalid = _pending.keys.first;
    final issue = switch (invalid.attributes['data-pf-role']) {
      'link' => '这个位置不是可进入的本站作品链接，可试着点作品标题。',
      'video' => '播放器未给出可读取的视频地址，可留在原站播放。',
      _ => '这里没有可读取的媒体地址，可先点进作品再选正文。'
    };
    throw FormatException('有 ${_pending.length} 个标记无法带入。$issue 请取消这些标记再读取。');
  }
}
