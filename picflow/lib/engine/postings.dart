part of 'model.dart';

/// Retained only by an interactive study. Stored programs use _Replay and
/// do not build a feature index. Rows stay in document order in both paths.
typedef _Postings = Map<Kind, Map<String, List<int>>>;

class _PostingSpan {
  int count = 0;
  int cursor = 0;
}

/// Large pages use slices of one packed ID array. Compute spans before
/// allocating, avoiding thousands of separately growing arrays. The 16-bit
/// representation is a storage choice and never an item-count limit.
_Postings _buildPostings(List<Occurrence> nodes) {
  if (nodes.length < 384) {
    final result = <Kind, Map<String, List<int>>>{};
    for (final item in nodes) {
      final bucket = result[item.entry.kind] ??= {};
      for (final token in item.features) {
        (bucket[token] ??= []).add(item.id);
      }
    }
    return result;
  }
  final spans = <Kind, Map<String, _PostingSpan>>{};
  var size = 0, maximum = 0;
  for (final item in nodes) {
    final bucket = spans[item.entry.kind] ??= {};
    if (item.id > maximum) maximum = item.id;
    size += item.features.length;
    for (final term in item.features) {
      (bucket[term] ??= _PostingSpan()).count++;
    }
  }
  final List<int> buffer =
      maximum <= 0xffff ? Uint16List(size) : Uint32List(size);
  final result = <Kind, Map<String, List<int>>>{};
  var position = 0;
  for (final lane in spans.entries) {
    final entries = result[lane.key] = <String, List<int>>{};
    for (final term in lane.value.entries) {
      final span = term.value;
      span.cursor = position;
      final end = position + span.count;
      entries[term.key] = buffer is Uint16List
          ? Uint16List.sublistView(buffer, position, end)
          : Uint32List.sublistView(buffer as Uint32List, position, end);
      position = end;
    }
  }
  for (final item in nodes) {
    final lane = spans[item.entry.kind]!;
    for (final term in item.features) {
      final slot = lane[term]!;
      buffer[slot.cursor++] = item.id;
    }
  }
  return result;
}
