import 'dart:async';
import 'dart:isolate';

import 'scheduling.dart';

/// Only immutable input and a pure projection cross the isolate boundary.
/// Keeping the task separate prevents a closure from capturing a network
/// client, BuildContext, or the cancellation listeners that own this job.
abstract interface class PageTask<T> {
  T execute();
}

class _Result {
  final Object? value;
  final Object? error;
  const _Result.value(this.value) : error = null;
  const _Result.failed(this.error) : value = null;
}

void _run((SendPort, PageTask<Object?>) input) {
  final (reply, task) = input;
  try {
    final result = task.execute();
    // Transfer the final object graph once instead of copying all postings.
    Isolate.exit(reply, _Result.value(result));
  } catch (e) {
    Isolate.exit(reply, _Result.failed(e));
  }
}

Future<T> _dispatch<T>(
    PageTask<T> task, String label, Cancellation? cancel) async {
  cancel?.check();
  final port = ReceivePort();
  Isolate? worker;
  var expired = false;
  final deadline = Timer(const Duration(seconds: 16), () {
    expired = true;
    port.close();
    worker?.kill(priority: Isolate.immediate);
  });
  final release = cancel?.listen(() {
    port.close();
    worker?.kill(priority: Isolate.immediate);
  });
  try {
    worker = await Isolate.spawn(_run, (port.sendPort, task),
        debugName: label,
        onExit: port.sendPort,
        onError: port.sendPort,
        errorsAreFatal: true);
    cancel?.check();
    await for (final message in port) {
      cancel?.check();
      if (message is! _Result) {
        throw const FormatException('未能完成页面整理，可缩小范围或打开原网页。');
      }
      final error = message.error;
      if (error != null) throw error;
      return message.value as T;
    }
    cancel?.check();
    if (expired) {
      throw const FormatException('页面结构过于复杂，已停止整理。请改选更小的栏目，或从原网页读取。');
    }
    throw const Abandoned();
  } finally {
    deadline.cancel();
    release?.call();
    port.close();
    if (expired || cancel?.cancelled == true) {
      worker?.kill(priority: Isolate.immediate);
    }
  }
}

/// Admission covers the lifetime of the worker. Cancelling a navigation
/// releases CPU work as well as outstanding HTTP requests.
Future<T> runPageTask<T>(Uri origin, Priority priority, PageTask<T> task,
        {required String label, Cancellation? cancel}) =>
    computeQueue.run(origin, priority, () => _dispatch(task, label, cancel),
        cancel: cancel);
