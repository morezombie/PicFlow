import 'scheduling.dart';

/// A browser projection has no side effects until the same visible document
/// acknowledges it. The callback is held locally, never serialized to Android.
class CaptureStep {
  final int count;
  void Function()? _apply;
  CaptureStep(this.count, this._apply);

  int accept() {
    final apply = _apply;
    if (apply == null) throw const Abandoned();
    _apply = null;
    apply();
    return count;
  }
}

typedef CaptureSegment = Future<CaptureStep> Function(
    Uri address, String markup, Cancellation request);
