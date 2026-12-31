import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'browser.dart';
import 'checks.dart';
import 'parser.dart';
import 'photo.dart';
import 'pages.dart';

part 'read_problem.dart';
part 'memory_pressure.dart';
part 'read_meter.dart';
part 'title_filter.dart';

const mint = Color(0xffb5afff);
const bg = Color(0xff101018);
const panel = Color(0xff1c1c28);
const muted = Color(0xffa4a5bc);
const rose = Color(0xffff94ad);

class InventoryView extends StatelessWidget {
  final Inventory inventory;
  const InventoryView(this.inventory, {super.key});

  @override
  Widget build(BuildContext context) {
    final data = inventory;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${data.sourceName} · 选取前', style: const TextStyle(color: mint)),
      Text(data.description),
      if (data.caution case final caution?)
        Text(caution, style: const TextStyle(color: muted)),
    ]);
  }
}

Future<ReadingGoal?> chooseGoal(BuildContext context, ReadingGoal current,
    {bool restart = false}) {
  return showModalBottomSheet<ReadingGoal>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => ListView(shrinkWrap: true, children: [
            Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: Text(!restart ? '想订阅什么？' : '从订阅入口重新找什么？',
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w700))),
            for (final goal in ReadingGoal.values)
              ListTile(
                  title: Text(goal.title),
                  subtitle: Text(goal.description),
                  trailing: goal == current
                      ? const Icon(Icons.check, color: mint)
                      : null,
                  onTap: () => Navigator.pop(ctx, goal)),
          ]));
}

class PageLoadError extends StatelessWidget {
  final Object error;
  final VoidCallback retry;
  final VoidCallback browse;
  final VoidCallback? editUrl, original;
  final String editLabel;
  final String? browseLabel;
  const PageLoadError(
      {super.key,
      required this.error,
      required this.retry,
      required this.browse,
      this.editUrl,
      this.original,
      this.editLabel = '修改网址',
      this.browseLabel});
  Widget _action(_RecoveryAction type,
      {bool primary = false, bool paused = false}) {
    final (title, icon, onTap) = switch (type) {
      _RecoveryAction.retry => (
          paused ? '等待网站恢复' : '重新加载',
          Icons.refresh,
          paused ? null : retry
        ),
      _RecoveryAction.browse => (browseLabel ?? '用浏览器打开', Icons.public, browse),
      _RecoveryAction.adjust => (editLabel, Icons.edit_outlined, editUrl),
    };
    return primary
        ? FilledButton.icon(
            onPressed: onTap, icon: Icon(icon), label: Text(title))
        : TextButton.icon(
            onPressed: onTap, icon: Icon(icon), label: Text(title));
  }

  @override
  Widget build(BuildContext context) => RetryWindow(error, builder: _body);

  Widget _body(BuildContext context, bool paused) {
    final message = subscriptionIssue(error, '网页');
    final policy = _FailureActions(error,
        browser: browserAvailable, editing: editUrl != null);
    final main = policy.first;
    return Center(
        child: SingleChildScrollView(
            padding: const EdgeInsets.all(26),
            child: Column(children: [
              Icon(policy.icon, color: muted, size: 40),
              const SizedBox(height: 16),
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 20),
              _action(main, primary: true, paused: paused),
              if (main != _RecoveryAction.adjust && editUrl != null)
                _action(_RecoveryAction.adjust),
              if (main != _RecoveryAction.browse && browserAvailable && !paused)
                _action(_RecoveryAction.browse),
              if (main != _RecoveryAction.retry)
                _action(_RecoveryAction.retry, paused: paused),
              if (browserAvailable && !paused && original != null)
                TextButton.icon(
                    onPressed: original,
                    icon: const Icon(Icons.open_in_browser),
                    label: const Text('只在原网页查看')),
              ExpansionTile(
                  title: const Text('查看诊断信息',
                      style: TextStyle(fontSize: 13, color: muted)),
                  children: [
                    if (error case PageMismatch(inventory: final info?))
                      InventoryView(info),
                    SelectableText(switch (error) {
                      SiteCooldown(:final status) => 'HTTP $status · 仅暂停同站请求',
                      PageMismatch(:final depth) => '读取范围 · 第 ${depth + 1} 层',
                      HttpException(:final message)
                          when RegExp(r'^HTTP \d{3}$').hasMatch(message) =>
                        message,
                      FormatException() => '页面内容或地址格式',
                      _ => Evidence.of(error).title,
                    })
                  ])
            ])));
  }
}

Future<void> showSite(BuildContext context, Uri url) async {
  try {
    await openOriginal(url);
  } on FormatException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

Widget picture(Uri url, Uri ref, bool thumb, [Uri? fallback]) =>
    Photo(url, ref, thumb, key: ValueKey(url), fallback: fallback);

Future<void> pushScreen(BuildContext context, Widget screen) async {
  if (!context.mounted) return;
  await Navigator.push(
      context,
      PageRouteBuilder<void>(
          pageBuilder: (_, __, ___) => screen,
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero));
}
