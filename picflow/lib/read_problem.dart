part of 'common_ui.dart';

enum _RecoveryAction { retry, browse, adjust }

/// Recovery is a choice presented to the reader. No error widget retries a
/// request by itself, including when a server's cooldown ends.
class _FailureActions {
  final Object error;
  final bool browser, editing;
  const _FailureActions(this.error,
      {required this.browser, required this.editing});
  Evidence get reason => switch (error) {
        PageMismatch(needsBrowser: true) => Evidence.browser,
        PageMismatch() => Evidence.changed,
        _ => Evidence.of(error),
      };

  IconData get icon => switch (reason) {
        Evidence.browser || Evidence.challenge => Icons.public,
        Evidence.changed => Icons.tune,
        Evidence.denied => Icons.lock_outline,
        Evidence.throttled || Evidence.timeout => Icons.schedule,
        Evidence.missing => Icons.link_off,
        Evidence.redirected => Icons.open_in_new,
        _ => Icons.cloud_off_outlined,
      };

  _RecoveryAction get first {
    if (browser &&
        const {Evidence.challenge, Evidence.browser, Evidence.denied}
            .contains(reason)) {
      return _RecoveryAction.browse;
    }
    if (editing && reason == Evidence.changed) return _RecoveryAction.adjust;
    return _RecoveryAction.retry;
  }
}

class RetryWindow extends StatefulWidget {
  final Object error;
  final Widget Function(BuildContext context, bool paused) builder;
  const RetryWindow(this.error, {super.key, required this.builder});
  @override
  State<RetryWindow> createState() => _RetryWindowState();
}

class _RetryWindowState extends State<RetryWindow> {
  Timer? _timer;
  void _schedule() {
    _timer?.cancel();
    final value = widget.error;
    if (value is! SiteCooldown || !value.active) return;
    final left = value.until.difference(DateTime.now());
    final delay = left.inHours > 0
        ? const Duration(minutes: 10)
        : left.inMinutes > 0
            ? const Duration(minutes: 1)
            : const Duration(seconds: 1);
    _timer = Timer(left < delay ? left : delay, () {
      if (!mounted) return;
      setState(_schedule);
    });
  }

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant RetryWindow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.error != widget.error) _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.error;
    return widget.builder(context, error is SiteCooldown && error.active);
  }
}
