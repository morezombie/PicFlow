import 'addresses.dart';
import 'chapter_order.dart';

/// Classify a reading link independently of a particular publisher. Bare
/// numbers require a chapter context or explicit chapter URL coordinate.
class ReadingLink {
  final bool chapter;
  final bool reader;
  const ReadingLink._(this.chapter, this.reader);
  static final _chapterText = RegExp(
      r'(?:第\s*[\d零〇一二三四五六七八九十百千.]+\s*[章节節集话話卷回]|'
      r'\b(?:ch(?:apter)?|ep(?:isode)?|vol(?:ume)?|cap(?:ítulo|itulo)?|chapitre|folge|глава)\.?\s*[-#:]?\s*\d+|'
      r'^(?:第\s*)?\d+(?:\.\d+)?\s*(?:話|话|화|편|권|巻|章|集)(?:\s|$|[:：]))',
      caseSensitive: false);
  static final _volumeText =
      RegExp(r'\bvol(?:ume)?\.?\s*[-#:]?\s*\d+', caseSensitive: false);
  static final _volumeSlug =
      RegExp(r'[^/][._-]vol(?:ume)?[._-]?\d+/?$', caseSensitive: false);
  static final _chapterPath = RegExp(
      r'(?:/|[._-])(?:chapters?|chap|ch|episodes?|ep|vol(?:ume)?s?)[./_-]?\d+(?:[.-]\d+)?(?:\.[\w]{2,5})?/?$',
      caseSensitive: false);
  static final _chapterField = RegExp(
      r'^(?:chapter|chap|episode|volume)(?:[_-]?(?:no|id|number|num))?$',
      caseSensitive: false);
  static final _pageField = RegExp(
      r'^(?:page|pageno|paged|pageindex|offset|cursor|pg)$',
      caseSensitive: false);
  static final _ordinal = RegExp(
      r'^(?:#|no\.?\s*)?\d{1,6}(?:\.\d{1,3})?(?:\s|[:：、.-]|$)',
      caseSensitive: false);
  static final _start = RegExp(
      r'^(?:开始阅读|開始閱讀|立即阅读|立即閱讀|进入阅读|進入閱讀|在线阅读|在線閱讀|'
      r'从头阅读|從頭閱讀|从第一[章話话]开始|查看全文|阅读正文|查看图集|查看圖集|查看全部图片|'
      r'看图集|观看视频|觀看影片|播放视频|開始播放|在线播放|开始播放|'
      r'(?:start reading|read now|read (?:the )?(?:first chapter|online|full story|comic|manga)|'
      r'(?:view|open|show)(?: (?:the|full|all))* (?:gallery|album|photos|images)|'
      r'(?:play|watch)(?: (?:the|full))* (?:video|movie))|読む|最初から読む|첫화보기)'
      r'[\s›»→>]*$',
      caseSensitive: false);

  factory ReadingLink.inspect(Uri target, String label,
      {required bool chapterGroup, bool illustratedCard = false}) {
    final reader = _start.hasMatch(label);
    if (reader) return const ReadingLink._(false, true);
    label = ChapterNumber.normalize(label);
    // A volume in a card title often belongs to a photo series. Preserve
    // explicit chapter titles, numbered reader paths and chapter containers.
    if (illustratedCard &&
        !chapterGroup &&
        _volumeText.hasMatch(label) &&
        _volumeText.firstMatch(label)!.start > 0 &&
        (!_chapterPath.hasMatch(locationPath(target)) ||
            _volumeSlug.hasMatch(locationPath(target)))) {
      label = label.replaceAll(_volumeText, '');
    }
    if (_chapterText.hasMatch(label)) return const ReadingLink._(true, false);
    final numbered = _ordinal.hasMatch(label) ||
        chapterGroup && ChapterNumber.parse(label) != null;
    if (!numbered && !chapterGroup) return const ReadingLink._(false, false);
    final fields = (clientCoordinates(target) ?? target).queryParametersAll;
    if (fields.keys.any(_pageField.hasMatch) ||
        fields['num']?.singleOrNull == label.trim()) {
      return const ReadingLink._(false, false);
    }
    final explicit = _chapterPath.hasMatch(locationPath(target)) ||
        fields.entries.any((e) =>
            _chapterField.hasMatch(e.key) &&
            e.value.length == 1 &&
            e.value.first.isNotEmpty);
    return ReadingLink._(explicit || numbered && chapterGroup, false);
  }
}
