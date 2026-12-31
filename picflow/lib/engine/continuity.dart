import 'addresses.dart';

/// A page transition is a change of a paging coordinate with stable identity
/// fields. Test the actual two URLs, never synthesize a URL and fetch it.
class Continuity {
  final String axis;
  final int? number;
  final bool detail;
  final bool cursor;
  const Continuity(this.axis,
      {this.number, this.detail = true, this.cursor = false});

  static final _queryPage = RegExp(
      r'^(?:page|paged|pg|p|pageno|pagenum|pageindex|pagenumber|pageid|pagenavigation|pagecurrent|currentpage)$');
  static final _queryCursor = RegExp(
      r'^(?:cursor|after|nextcursor|continuation|pagetoken|nextpagetoken|lastid|olderthan|before|pageafter|pagebefore|pagecursor)$');
  static final _offset =
      RegExp(r'^(?:offset|start|startindex|skip|from|pageoffset)$');
  static final _named = RegExp(
      r'^(.*/)(page[/_-]?|p|index[_-])(\d+)(\.html?|\.php)?$',
      caseSensitive: false);
  static final _suffix =
      RegExp(r'^(.+?)([_-])(\d+)(\.html?)$', caseSensitive: false);
  static final _tail = RegExp(r'^(.+)/(\d+)$');
  static final _identity = RegExp(
      r'(?:^|[/_-])(?:chapter|chap|episode|ep|ch|volume|vol|work|post|article|video|movie|book|gallery|collection|comic|photo|album|image|item|id|entry|issue|manga|series|read|view)s?[_-]?$',
      caseSensitive: false);
  static String _key(String key) =>
      key.toLowerCase().replaceAll(RegExp(r'[-_\[\]]'), '');
  static String _path(Uri uri) => uri.path.endsWith('/')
      ? uri.path.substring(0, uri.path.length - 1)
      : uri.path;

  static bool _equal(List<String>? left, List<String>? right) {
    if (identical(left, right)) return true;
    if (left == null || right == null || left.length != right.length) {
      return false;
    }
    for (var i = 0; i < left.length; i++) {
      if (left[i] != right[i]) return false;
    }
    return true;
  }

  static int? _coordinate(String? previous, String? target, int? label,
      int? active, bool pager, bool forward) {
    final to = int.tryParse(target ?? '');
    if (to == null || to < 1) return null;
    final zeroBased = pager &&
        ((active == 1 && label == 2) || active == 0 && (label == 1 || forward));
    final from = previous == null
        ? (to == 1 && zeroBased ? 0 : 1)
        : int.tryParse(previous);
    if (from == null || from < 0 || to != from + 1) return null;
    if (active != null && active != from && active != from + 1) return null;
    if (label != null &&
        (active != null
            ? label != active + 1
            : label != to && !(pager && label == to + 1))) return null;
    return to;
  }

  static Continuity? _query(Uri here, Uri target, String path,
      Set<String> delta, bool pager, bool forward, int? label, int? active) {
    if (delta.isEmpty || delta.length > 2) return null;
    final left = here.queryParametersAll, right = target.queryParametersAll;
    Continuity? page, displacement;
    for (final key in delta) {
      if (left.containsKey(key) && left[key]!.length != 1) return null;
      final from = left[key]?.singleOrNull, to = right[key]?.singleOrNull;
      if (to == null || to.isEmpty) return null;
      final normalized = _key(key);
      // A generic number can be a work ID. Require a second, visible
      // page number in a pager before considering it a page coordinate.
      if (_queryPage.hasMatch(normalized) ||
          normalized == 'num' &&
              pager &&
              label != null &&
              label.toString() == to) {
        if (page != null ||
            normalized == 'p' && path.isEmpty && !pager ||
            normalized == 'pageid' && !pager) return null;
        final number = _coordinate(from, to, label, active, pager, forward);
        if (number == null) return null;
        page = Continuity('query-$normalized',
            number: number,
            detail:
                normalized != 'p' || path.isNotEmpty || left.containsKey('id'));
      } else if (_offset.hasMatch(normalized)) {
        if (displacement != null ||
            !forward && (!pager || active == null || label != active + 1)) {
          return null;
        }
        final previous = int.tryParse(from ?? '0'), offset = int.tryParse(to);
        if (offset == null ||
            previous == null ||
            offset <= previous ||
            previous < 0) return null;
        final step = int.tryParse(left['limit']?.singleOrNull ??
            left['per_page']?.singleOrNull ??
            left['page[size]']?.singleOrNull ??
            left['page[limit]']?.singleOrNull ??
            '');
        if (step != null && offset - previous != step) return null;
        displacement = Continuity('offset-$normalized', cursor: true);
      } else if (_queryCursor.hasMatch(normalized) &&
          forward &&
          from != to &&
          delta.length == 1) {
        return Continuity('cursor-$normalized', cursor: true);
      } else {
        return null;
      }
    }
    return page ?? displacement;
  }

  static Continuity? compare(Uri here, Uri target,
      {required bool pager,
      required bool forward,
      required int? label,
      required int? active}) {
    if (!pageAllowed(target, from: here) || here == target) return null;
    if (clientRoute(here) || clientRoute(target)) {
      // Only compare an identical application shell and routing style.
      // No hash coordinate is ever converted into an HTTP request.
      final from = clientCoordinates(here), to = clientCoordinates(target);
      if (from == null ||
          to == null ||
          here.removeFragment() != target.removeFragment() ||
          here.fragment.startsWith('!') != target.fragment.startsWith('!')) {
        return null;
      }
      final transition = _compare(from, to, pager, forward, label, active);
      if (transition == null) return null;
      return Continuity('client-${transition.axis}',
          number: transition.number,
          detail: transition.detail,
          cursor: transition.cursor);
    }
    return _compare(here, target, pager, forward, label, active);
  }

  static Continuity? _compare(
      Uri here, Uri target, bool pager, bool forward, int? label, int? active) {
    final path = _path(here), next = _path(target);
    final left = here.queryParametersAll, right = target.queryParametersAll;
    final delta = <String>{
      for (final key in {...left.keys, ...right.keys})
        if (!marketingField(key) && !_equal(left[key], right[key])) key
    };
    if (path == next) {
      return _query(here, target, path, delta, pager, forward, label, active);
    }
    if (delta.isNotEmpty) return null;
    final named = _named.firstMatch(next);
    if (named != null) {
      final before = _named.firstMatch(path);
      if (before != null) {
        if (before[1] != named[1] ||
            before[2] != named[2] ||
            before[4] != named[4]) return null;
      } else {
        final base = named[1]!.substring(0, named[1]!.length - 1);
        if (path != base && path != '$base/index${named[4] ?? ""}') return null;
      }
      final number =
          _coordinate(before?[3], named[3], label, active, pager, forward);
      if (number == null) return null;
      return Continuity('named',
          number: number, detail: named[2]!.length > 1 || pager);
    }
    final suffixed = _suffix.firstMatch(next);
    if (suffixed != null) {
      final number = int.tryParse(suffixed[3]!);
      if (number == null || number < 2 || label != null && label != number) {
        return null;
      }
      final root = suffixed[1]!;
      if (_identity.hasMatch(root)) return null;
      if (number == 2 && path == '$root${suffixed[4]}') {
        return Continuity('suffix', number: number);
      }
      final before = _suffix.firstMatch(path);
      if (before != null &&
          before[1] == root &&
          before[2] == suffixed[2] &&
          before[4] == suffixed[4] &&
          int.tryParse(before[3]!) == number - 1 &&
          (pager || active == number - 1 || label == number)) {
        return Continuity('suffix', number: number);
      }
      return null;
    }
    final tail = _tail.firstMatch(next);
    if (tail == null) return null;
    final root = tail[1]!;
    final number = int.tryParse(tail[2]!);
    if (number == null ||
        number < 2 ||
        _identity.hasMatch(root) ||
        label != null && label != number) return null;
    if (number == 2 && root == path && (pager || forward || label == 2)) {
      return const Continuity('tail', number: 2);
    }
    final before = _tail.firstMatch(path);
    if (before == null ||
        before[1] != root ||
        int.tryParse(before[2]!) != number - 1) return null;
    if (!pager && active != number - 1 && label != number) return null;
    return Continuity('tail', number: number);
  }
}
