part of 'teach_page.dart';

/// A revision always names the path it replaces. Other readings must not
/// be removed merely because the editor started from the subscription URL.
Future<ReadPlan?> revisePlan(
    BuildContext context, ReadPlan current, ReadPlan proposal, Uri url) async {
  final revised = current.splice(proposal, sample: url);
  ReadPlan? extended;
  try {
    extended = current.splice(proposal, sample: url, preserve: true);
  } on FormatException {
    // The replacement might still fit the branch budget.
  }
  if (extended == revised) return revised;
  String description(RouteBranch path) =>
      path.levels.map((level) => level.stage.label).join(' → ');
  return showModalBottomSheet<ReadPlan>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
              child: ListView(shrinkWrap: true, children: [
            ListTile(
                title: const Text('怎样更新读取方式？'),
                subtitle: Text(
                    '${current.paths[current.branch].display(current.branch)} · ${description(current.paths[current.branch])}')),
            if (extended != null)
              ListTile(
                  leading: const Icon(Icons.add_circle_outline),
                  title: const Text('另外添加一种'),
                  subtitle: const Text('保留原来的读法。多种方式同时匹配时，可在内容页切换。'),
                  onTap: () => Navigator.pop(ctx, extended)),
            ListTile(
                leading: const Icon(Icons.swap_horiz),
                title: Text('替换第 ${current.branch + 1} 种读法'),
                subtitle: Text(
                    '从第 ${current.cursor + 1} 层起替换。${current.paths.length > 1 ? "其他读法保留。" : ""}'),
                onTap: () => Navigator.pop(ctx, revised)),
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('继续调整')),
          ])));
}
