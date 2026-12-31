part of 'directory.dart';

/// A slice belongs to a single visit, including after a same-site redirect.
/// The directory retains this pair after the much larger document expires.
class _DirectorySlice {
  final Uri url, requested;
  _DirectorySlice(this.url, this.requested);
}

typedef _FollowingSheet = ({Uri requested, Lesson lesson});

/// Never concatenate DOMs. Learn in each owning document, then require
/// every observed transition to remain reachable from the subscription URL.
/// The program stores structural evidence, never page numbers or sample IDs.
class _DirectoryCourse {
  final Lesson first;
  final List<_FollowingSheet> rest;
  final Stage stage;
  const _DirectoryCourse(this.first, this.rest, this.stage);
  static const _teaching = Teaching();
  static const _engine = Induction();

  static bool _same(Proposal wanted, Proposal result) {
    if (wanted.items.length != result.items.length) return false;
    for (var i = 0; i < wanted.items.length; i++) {
      if (wanted.items[i].identity != result.items[i].identity) return false;
    }
    return true;
  }

  Proposal select() {
    final lessons = [first, ...rest.map((row) => row.lesson)];
    final learned = <int, Proposal>{};
    for (final (i, lesson) in lessons.indexed) {
      final page = lesson.page;
      if (!page.reusable ||
          page.truncated ||
          page.surface == Surface.rendered ||
          !pageAllowed(page.url, from: first.page.url)) {
        throw FormatException('第 ${i + 1} 页无法继续用于举例，请返回目录重新选择。');
      }
      if (lesson.wanted.isNotEmpty) {
        learned[i] = _teaching.learn(lesson, as: stage);
      }
    }

    bool fits(Proposal proposal, int i) {
      final page = lessons[i].page;
      if (proposal.items.isEmpty ||
          proposal.result.notes.any(const {
            Advisory.uncertain,
            Advisory.unrecognized,
            Advisory.changed
          }.contains) ||
          ContentEvidence.of(page, proposal).incidental) return false;
      if (i < rest.length && proposal.result.next != rest[i].requested) {
        return false;
      }
      final target = learned[i];
      return target == null || _same(target, proposal);
    }

    Level scope(Proposal proposal) => proposal.level.revise(
          template: Template.learn(proposal.result.hits),
          autoEnter: false,
        );

    // First prefer one selection. If later pages change representation,
    // partition by the actual response shape and solve each independently.
    // No combinations across dimensions, no fallback to a neighboring list.
    final groups = <PageForm, List<int>>{};
    for (var i = 1; i < lessons.length; i++) {
      (groups[lessons[i].page.form] ??= []).add(i);
    }
    int? firstMiss;
    for (final seed in learned[0] == null ? learned.values : [learned[0]!]) {
      final root = _engine.propose(first.page, scope(seed));
      if (!fits(root, 0)) continue;
      final common = scope(root);
      final later = <PageForm, Level>{};
      var reached = true;
      for (final group in groups.entries) {
        final alternatives = [
          common,
          for (final i in group.value)
            if (learned[i] case final example?) scope(example),
        ];
        Level? selected;
        for (final level in alternatives) {
          var compatible = true;
          for (final i in group.value) {
            if (fits(_engine.propose(lessons[i].page, level), i)) continue;
            compatible = false;
            if (firstMiss == null || firstMiss < i) firstMiss = i;
            break;
          }
          if (compatible) {
            selected = level;
            break;
          }
        }
        if (selected == null) {
          reached = false;
          break;
        }
        if (selected != common) later[group.key] = selected;
      }
      if (reached) {
        return Proposal(
            common.withLater(later), root.result, root.score, root.reason);
      }
    }
    if (learned[0] == null) {
      throw const FormatException('后续页的样例无法定位到首页。请返回目录，再勾选首页的一个同类样例。');
    }
    throw FormatException(
        '无法从首页连续选到第 ${(firstMiss ?? 1) + 1} 页。请返回目录，调整跨页样例或分别添加。');
  }
}
