part of 'home.dart';

/// One submitted entrance, local to the home route. A cancelled attempt
/// never starts another request. Clipboard text and page contents stay out.
class _IntakeMemory extends ChangeNotifier {
  ({Uri address, ReadingGoal goal})? _pending;
  Timer? _expiry;
  bool _closed = false;
  bool get available => _pending != null;

  void remember(Uri address, ReadingGoal goal) {
    if (_closed || address.toString().length > 8192 || !pageAllowed(address)) {
      return;
    }
    _pending = (address: address, goal: goal);
    _expiry?.cancel();
    _expiry = Timer(const Duration(minutes: 10), clear);
    notifyListeners();
  }

  void forget(Uri? address) {
    if (address != null && _pending?.address == address) clear();
  }

  void clear() {
    _expiry?.cancel();
    _expiry = null;
    if (_pending == null || _closed) return;
    _pending = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _expiry?.cancel();
    _pending = null;
    super.dispose();
  }
}
