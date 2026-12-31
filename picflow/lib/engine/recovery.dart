import 'execution.dart';
import 'induction.dart';
import 'model.dart';
import 'plan.dart';
import 'scheduling.dart';
import 'study.dart';
import 'template.dart';
import 'workers.dart';

/// A proposed edit applies to one decision point. The reader always makes
/// the choice. Nothing here visits a child, rewrites a stored plan or
/// expands a range to compensate for an inaccessible web page.
class RecoveryOffer {
  final Proposal group;
  final int score;
  final int agreements;
  const RecoveryOffer(this.group, this.score, this.agreements);
}

class RecoveryDraft {
  final StudyPage page;
  final List<RecoveryOffer> offers;
  const RecoveryDraft._(this.page, this.offers);

  static Future<RecoveryDraft> prepare(
          Source source, ReadPlan plan, Cancellation cancel) =>
      runPageTask(source.url, Priority.opened,
          _Reconsider(source, plan.layoutFor(source)),
          label: '整理本层可替换的范围', cancel: cancel);
}

class _Reconsider implements PageTask<RecoveryDraft> {
  final Source source;
  final Level old;
  const _Reconsider(this.source, this.old);

  static bool _intent(String key) =>
      key.startsWith('topic:') ||
      key.startsWith('heading:') ||
      key == 'hint:reader' ||
      key == 'hint:chapter';

  /// Be conservative with a composite lesson. A one-clause edit should
  /// never silently discard several inclusions or explicit exclusions.
  @override
  RecoveryDraft execute() {
    final study = StudyPage.infer(source);
    final offers = <RecoveryOffer>[];
    if (old.also.isNotEmpty ||
        old.rendered ||
        source.truncated ||
        old.template.empty) return RecoveryDraft._(study, offers);
    final previousItems = const Interpreter().run(source, old).entries;
    final constrained = old.match.require.where(_intent);
    final previous = old.template.cues;
    final signatures = <List<Entry>>[];
    for (final proposal in study.groups) {
      final stage = proposal.stage;
      if (stage != old.stage &&
          !(old.stage == Stage.panels && stage == Stage.works)) continue;
      if (proposal.items.isEmpty || old.repeated && proposal.items.length < 2) {
        continue;
      }
      final facts = study.facts(proposal);
      if (facts.incidental ||
          facts.suspectPoster ||
          study.ranges.spansSections(proposal)) continue;
      final hits = proposal.result.hits;
      if (old.template.assess(hits) != TemplateFit.consistent) continue;
      final match = proposal.level.match;
      final need = {...match.require, ...constrained};
      final reject = {...old.match.reject, ...match.reject};
      if (need.length > 12 || reject.length > 16 || need.any(reject.contains)) {
        continue;
      }
      if (!hits.every(
          (node) => node.features.containsAll(need) && !reject.any(node.has))) {
        continue;
      }
      final template = Template.learn(hits);
      final common = previous.intersection(template.cues);
      if (common.isEmpty &&
          !match.require.any((key) =>
              old.match.require.contains(key) &&
              !key.startsWith('origin:') &&
              !key.startsWith('area:'))) continue;
      final level = Level(old.stage, SelectionPattern(need, except: reject),
          turn: old.turn,
          template: template,
          repeated: proposal.items.length > 1,
          taught: true);
      final group = const Induction().propose(source, level);
      if (group.items.isEmpty ||
          group.result.notes.contains(Advisory.uncertain)) continue;
      if (_same(previousItems, group.items) ||
          signatures.any((items) => _same(items, group.items))) continue;
      signatures.add(group.items);
      final agreements = common.length;
      final score = group.score.round() +
          agreements * 6 +
          (old.repeated == level.repeated ? 8 : 0);
      offers.add(RecoveryOffer(group, score, agreements));
      if (offers.length >= 16) break;
    }
    offers.sort((a, b) => b.score.compareTo(a.score));
    return RecoveryDraft._(study, offers.take(4).toList(growable: false));
  }

  bool _same(List<Entry> a, List<Entry> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].url != b[i].url) return false;
    }
    return true;
  }
}
