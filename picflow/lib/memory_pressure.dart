part of 'common_ui.dart';

class _MemorySignal with WidgetsBindingObserver {
  final VoidCallback release;
  _MemorySignal(this.release);

  @override
  void didHaveMemoryPressure() => release();
}

/// Only derived data may be discarded here. Active pages, typed text,
/// checked subscriptions and the current teaching path remain intact.
mixin TransientMemory<T extends StatefulWidget> on State<T> {
  late final _signal = _MemorySignal(releaseUnused);

  void releaseUnused();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(_signal);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(_signal);
    super.dispose();
  }
}
