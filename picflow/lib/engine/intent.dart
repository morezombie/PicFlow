import 'addresses.dart';
import 'chapter_order.dart';
import 'induction.dart';
import 'model.dart';
import 'plan.dart';

/// A search preference for this edit. Stored plans describe observations,
/// so opening a saved work does not run an exploratory search again.
enum ReadingGoal {
  automatic('自动选择', '优先找作品正文，避开封面和推荐栏。'),
  pictures('图集', '优先进入作品，寻找连续图片或原图。'),
  comics('漫画', '优先走章节目录和阅读页，按原顺序看图。'),
  films('视频', '寻找网页直接提供的视频，忽略播放器海报。'),
  here('仅看本页', '只在当前页面选图片或视频，不进入作品链接。');

  final String title, description;
  const ReadingGoal(this.title, this.description);

  bool accepts(Stage stage) => switch (this) {
        pictures || comics => stage == Stage.pictures,
        films => stage == Stage.films,
        automatic || here => !stage.branches,
      };

  static final _movies = RegExp(
      r'(?:视频|視頻|影片|电影|電影|短片|播放|動畫|动画|動画|(?:^|[\W_])(?:films?|videos?|clips?|movies?|watch)(?:[\W_]|$))',
      caseSensitive: false);
  static final _books = RegExp(
      r'(?:漫画|漫畫|マンガ|コミック|만화|章节|章節|阅读|閱讀|(?:^|[\W_])(?:manga|manhwa|manhua|webtoons?|comics?|read|reader|chapters?|episodes?)(?:[\W_]|$))',
      caseSensitive: false);
  static final _photos = RegExp(
      r'(?:相册|相冊|相簿|图集|圖集|图片|圖片|摄影|攝影|相片|看图|看圖|画廊|畫廊|(?:^|[\W_])(?:albums?|galler(?:y|ies)|photos?|images?|pics?|pictures?)(?:[\W_]|$))',
      caseSensitive: false);

  WorkTopic? get topic => switch (this) {
        pictures => WorkTopic.pictures,
        films => WorkTopic.films,
        comics => WorkTopic.comics,
        _ => null
      };

  /// Hints are for ordering and optional directory filters only. Labels
  /// alone are never persisted as facts about a work's media type.
  bool describes(String text) => switch (this) {
        films => _movies.hasMatch(text),
        comics => _books.hasMatch(text),
        pictures => _photos.hasMatch(text),
        _ => false,
      };

  bool specific(Proposal group) =>
      topic != null &&
      group.branches &&
      group.level.match.require.contains(topic!.token);

  int preference(Entry entry) {
    if (this == automatic || this == here) return 0;
    if (entry.topic != null) return topic == entry.topic ? 48 : -32;
    final content = '${entry.label} ${locationPath(entry.url)}';
    return switch (this) {
      films => _movies.hasMatch(content)
          ? 36
          : entry.chapter
              ? -30
              : 0,
      comics => entry.chapter
          ? 48
          : _books.hasMatch(content)
              ? 30
              : _movies.hasMatch(content)
                  ? -36
                  : 0,
      pictures => _photos.hasMatch(content)
          ? 28
          : _movies.hasMatch(content)
              ? -36
              : 0,
      _ => 0,
    };
  }
}

enum LinkRole { works, chapters, pages }

/// Only classify a strip of links after observing what a destination yields.
/// An album cover alone, or a numbered index alone, does not establish that
/// the destination is a single-page reader.
class SequenceEvidence {
  static final _pageLabel = RegExp(
      r'^(?:第\s*|p(?:age)?\.?\s*|#)?(\d{1,6})(?:\s*[页頁张張])?$',
      caseSensitive: false);

  static LinkRole classify(Proposal links, Proposal child, ReadingGoal goal) {
    if (links.stage == Stage.chapters ||
        links.stage == Stage.panels ||
        links.level.taught ||
        !links.level.titles.empty ||
        child.stage != Stage.pictures ||
        links.items.length < 2) return LinkRole.works;
    final sample = links.result.hits.take(24).toList();
    if (sample.isEmpty) return LinkRole.works;
    int count(String feature) => sample.where((h) => h.has(feature)).length;
    final labels = sample
        .map((h) => ChapterNumber.normalize(h.entry.label))
        .toList(growable: false);
    double? ordinal(String label) {
      final page = _pageLabel.firstMatch(label);
      if (page != null) return double.tryParse(page[1]!);
      return ChapterNumber.parse(label)?.number;
    }

    var up = 0, down = 0;
    double? previous;
    for (final label in labels) {
      final value = ordinal(label);
      if (previous != null && value != null) {
        if (value == previous + 1) up++;
        if (value == previous - 1) down++;
      }
      previous = value;
    }
    final ordered = up > 0 && down == 0 && up * 4 >= (sample.length - 1) * 3;
    final newestFirst =
        down >= 2 && up == 0 && down * 4 >= (sample.length - 1) * 3;
    final marked = count('hint:panel') * 4 >= sample.length * 3;
    final covered = count('hint:cover') * 4 >= sample.length * 3;
    final titled = labels
        .where((label) => label != '作品' && !_pageLabel.hasMatch(label))
        .length;
    if (count('hint:chapter') * 2 >= sample.length ||
        goal == ReadingGoal.comics &&
            (ordered || newestFirst) &&
            child.items.length > 1 &&
            !marked) return LinkRole.chapters;
    if (newestFirst ||
        down > 0 ||
        child.items.length != 1 ||
        child.result.next != null ||
        titled * 3 > sample.length) return LinkRole.works;
    if (ordered && (marked || covered || goal == ReadingGoal.comics) ||
        marked && covered && links.items.length >= 3 && titled == 0) {
      return LinkRole.pages;
    }
    return LinkRole.works;
  }
}
