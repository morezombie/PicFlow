part of 'scheduling.dart';

/// FIFO within an origin and priority. A cancellation or promotion has a
/// direct reference to its lane, independent of the number of thumbnails.
class _LaneSet {
  final capacity = [for (final _ in Priority.values) <_Job>{}];
  int active = 0;
  int waiting = 0;
  int served = 0;

  void enqueue(_Job job) {
    capacity[job.priority.index].add(job);
    waiting++;
  }

  bool take(_Job job) {
    if (!capacity[job.priority.index].remove(job)) return false;
    waiting--;
    return true;
  }

  void reject(SiteCooldown pause) {
    for (final queue in capacity) {
      for (final job in queue) {
        job.detach?.call();
        job.fail(pause);
      }
      queue.clear();
    }
    waiting = 0;
  }

  Iterable<_Job> get heads sync* {
    for (final queue in capacity) {
      if (queue.isNotEmpty) yield queue.first;
    }
  }
}

/// Dispatch examines at most one candidate per priority and active origin.
/// Prefer origins served less recently on ties. A user action always
/// precedes aged background work. Active transports own cancellation.
class TaskQueue {
  final int limit, perOrigin;
  final Priority reserveFrom;
  TaskQueue(
      {required this.limit,
      required this.perOrigin,
      this.reserveFrom = Priority.batch})
      : assert(limit > 0 && perOrigin > 0);

  final _lanes = <String, _LaneSet>{};
  final _backoff = <String, SiteCooldown>{};
  int _active = 0;
  int _serial = 0;
  bool _draining = false;

  SiteCooldown delay(Uri target, int status, String? retryAfter) {
    final now = DateTime.now();
    var until = now.add(const Duration(seconds: 30));
    final seconds = int.tryParse(retryAfter ?? '');
    if (seconds != null) {
      until = now.add(Duration(seconds: seconds.clamp(1, 86400).toInt()));
    } else if (retryAfter != null) {
      try {
        until = HttpDate.parse(retryAfter);
      } on Exception {/* Keep the default. */}
    }
    _backoff.removeWhere((_, value) => !value.active);
    final origin = target.origin;
    final prior = _backoff[origin];
    if (prior != null && prior.until.isAfter(until)) return prior;
    final pause = SiteCooldown(status, until);
    if (!pause.active) return pause;
    _backoff[origin] = pause;
    final lane = _lanes[origin];
    if (lane != null) {
      lane.reject(pause);
      _release(origin, lane);
    }
    _drain();
    return pause;
  }

  Future<T> run<T>(Uri url, Priority priority, Future<T> Function() work,
      {Cancellation? cancel}) {
    if (cancel?.cancelled == true) return Future.error(const Abandoned());
    final origin = url.origin;
    final pause = _backoff[origin];
    if (pause != null) {
      if (pause.active) return Future.error(pause);
      _backoff.remove(origin);
    }
    final lane = _lanes.putIfAbsent(origin, _LaneSet.new);
    final result = Completer<T>();
    void fail(Object error) {
      if (!result.isCompleted) result.completeError(error);
    }

    final job = _Job(origin, priority, () async {
      try {
        cancel?.check();
        final value = await work();
        cancel?.check();
        result.complete(value);
      } catch (e, trace) {
        if (!result.isCompleted) result.completeError(e, trace);
      }
    }, fail);
    if (cancel != null) {
      final unbind = cancel.onPromote((p) {
        if (p.index >= job.priority.index) return;
        // onPromote also supplies the initial priority before enqueue.
        final queued = lane.take(job);
        job.priority = p;
        if (queued) {
          lane.enqueue(job);
          _drain();
        }
      });
      final remove = cancel.listen(() {
        if (!lane.take(job)) return;
        unbind();
        fail(const Abandoned());
        _release(origin, lane);
        // Removing a waiter cannot create a new execution slot.
      });
      job.detach = () {
        remove();
        unbind();
      };
    }
    lane.enqueue(job);
    _drain();
    return result.future;
  }

  void _release(String origin, _LaneSet lane) {
    if (lane.waiting == 0 && lane.active == 0) _lanes.remove(origin);
  }

  int _rank(_Job job, DateTime now) {
    final raw = job.priority.index;
    if (raw < 2) return raw;
    final age = now.difference(job.created).inSeconds;
    return raw - (age ~/ 6).clamp(0, raw - 1).toInt();
  }

  _Job? _next(DateTime now) {
    _Job? best;
    var rank = 100, served = _serial + 1;
    for (final lane in _lanes.values) {
      if (lane.active >= perOrigin || lane.waiting == 0) continue;
      for (final job in lane.heads) {
        if (job.priority.index >= reserveFrom.index &&
            (perOrigin > 1 && lane.active >= perOrigin - 1 ||
                limit > 1 && _active >= limit - 1)) break;
        final score = _rank(job, now);
        if (score < rank || score == rank && lane.served < served) {
          rank = score;
          served = lane.served;
          best = job;
        }
        if (score == 0) break;
      }
    }
    return best;
  }

  void _drain() {
    if (_draining || _active >= limit) return;
    _draining = true;
    try {
      final now = DateTime.now();
      while (_active < limit) {
        final job = _next(now);
        if (job == null) break;
        final lane = _lanes[job.origin]!;
        lane.take(job);
        job.detach?.call();
        lane.active++;
        lane.served = ++_serial;
        _active++;
        unawaited(job.execute().whenComplete(() {
          _active--;
          lane.active--;
          _release(job.origin, lane);
          _drain();
        }));
      }
    } finally {
      _draining = false;
    }
  }
}
