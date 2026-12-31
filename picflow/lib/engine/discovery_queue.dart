part of 'study.dart';

typedef _Arrival = ({_Transition request, Journey? page, Object? error});

/// Entry discovery normally has exactly one request. A slow example in an
/// interactive session can release one sibling in the *same* selected list.
/// Both consume the original allowance. Never fan out across categories,
/// batch tasks, visible-browser sessions or after an access refusal.
class _DiscoveryQueue {
  final _VisitBudget budget;
  final _Frontier frontier;
  final int max;
  final void Function(_Transition, int, bool) announce;
  int issued = 0;
  bool _sharedWindow = false;
  final _waiting = <_Transition, Future<_Arrival>>{};

  _DiscoveryQueue(this.budget, this.frontier, this.max, this.announce);
  bool get active => _waiting.isNotEmpty;
  bool get available =>
      !budget.deadline.cancelled &&
      (active || issued < max && frontier.isNotEmpty);

  Future<_Arrival> _read(_Transition request) async {
    try {
      final visit = await budget.enter(request,
          hasAlternative: issued < max && frontier.isNotEmpty);
      return (request: request, page: visit, error: null);
    } catch (e) {
      // Flights may settle after their owner has already selected another
      // path. Keep errors scoped to their own transition.
      return (request: request, page: null, error: e);
    }
  }

  void _start(_Transition request) {
    issued++;
    announce(request, issued, active);
    _waiting[request] = _read(request);
  }

  Future<_Arrival> next({required bool allowSibling}) async {
    if (!active) _start(frontier.take());
    final first = _waiting.keys.first;
    if (!_sharedWindow &&
        allowSibling &&
        issued < max &&
        budget.session.priority != Priority.batch &&
        first.route.page.source.surface != Surface.rendered &&
        !clientRoute(first.entry.url) &&
        budget.remaining > const Duration(seconds: 5) &&
        frontier.hasSibling(first)) {
      final delayed = Completer<_Arrival?>();
      final timer = Timer(const Duration(milliseconds: 1500), () {
        delayed.complete(null);
      });
      final _Arrival? early;
      try {
        early = await Future.any<_Arrival?>([_waiting[first]!, delayed.future]);
      } finally {
        timer.cancel();
      }
      if (early != null) {
        _waiting.remove(first);
        return early;
      }
      if (!budget.deadline.cancelled) {
        _sharedWindow = true;
        _start(frontier.takeSibling(first));
      }
    }
    final arrived = await Future.any(_waiting.values);
    _waiting.remove(arrived.request);
    return arrived;
  }
}
