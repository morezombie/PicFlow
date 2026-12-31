import 'dart:collection';
import 'model.dart';
import 'location_labels.dart';

/// Search only the text shown to the reader. Never copy a full signed URL
/// into the index. This short-lived table belongs to a single editor page.
class StudyLabels {
  final _paths = <Uri, String>{};
  int _remaining = 1024 * 1024;
  StudyLabels(Source page) {
    if (page.nodes.length < 96) return;
    for (final item in page.nodes) {
      if (_remaining <= 0) break;
      _path(item.entry.url);
    }
  }

  String _path(Uri url) {
    final cached = _paths[url];
    if (cached != null) return cached;
    final path = locationLabel(url).toLowerCase();
    final size = path.length + 32;
    if (size <= _remaining) {
      _remaining -= size;
      _paths[url] = path;
    }
    return path;
  }

  String item(Entry item) => '${item.searchTitle} ${_path(item.url)}';
  String occurrence(Occurrence node) => node.heading == null
      ? item(node.entry)
      : '${node.heading!.toLowerCase()} ${item(node.entry)}';
}

/// Cursor for one stable, append-only list. Retain indices, never copies
/// of result entries. Rebuilds caused by focus, selection and scrolling do
/// no matching work. Typing a longer phrase narrows only existing hits.
class ListSearch<T> {
  final bool allWords;
  ListSearch({this.allWords = false});
  static final _space = RegExp(r'\s+');
  List<T>? _source;
  int _size = 0;
  String _query = '';
  List<int>? _hits;

  List<int>? indices(List<T> source, String query, String Function(T) label) {
    final key = query.trim().toLowerCase();
    if (key.isEmpty) {
      clear();
      return null;
    }
    final fresh = !identical(_source, source) || _size > source.length;
    final prior = _hits;
    if (!fresh && prior != null && _query == key && _size == source.length) {
      return prior;
    }
    final refine = !fresh && prior != null && key.startsWith(_query);
    final terms = allWords ? key.split(_space) : null;
    bool matches(int i) {
      final text = label(source[i]);
      return terms == null ? text.contains(key) : terms.every(text.contains);
    }

    final results = <int>[];
    if (refine) {
      if (key == _query) {
        results.addAll(prior);
      } else {
        for (final i in prior) {
          if (matches(i)) results.add(i);
        }
      }
    }
    for (var i = refine ? _size : 0; i < source.length; i++) {
      if (matches(i)) results.add(i);
    }
    _source = source;
    _query = key;
    _size = source.length;
    _hits = results;
    return results;
  }

  List<T> filter(List<T> source, String query, String Function(T) label) {
    final hits = indices(source, query, label);
    return hits == null ? source : _SearchResults(source, hits);
  }

  void clear() {
    _source = null;
    _query = '';
    _size = 0;
    _hits = null;
  }
}

class _SearchResults<T> extends ListBase<T> {
  final List<T> source;
  final List<int> hits;
  _SearchResults(this.source, this.hits);
  @override
  int get length => hits.length;
  @override
  set length(int value) => throw UnsupportedError('搜索结果为只读');
  @override
  T operator [](int index) => source[hits[index]];
  @override
  void operator []=(int index, T value) => throw UnsupportedError('搜索结果为只读');
}
