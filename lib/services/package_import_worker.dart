import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'package_import_task.dart';

/// compute 管理工作 isolate 的结果、异常和退出。只在端口上传递进度和取消请求。
Future<R> runArchiveWorker<T, R>(
  PackageImportTask? task,
  T input,
  Future<R> Function(T, ArchiveProgress?) work,
) async {
  task?.progress(ImportStage.inspecting);
  if (kIsWeb) {
    return work(
      input,
      task == null ? null : ArchiveProgress(task.progress, task.check),
    );
  }
  if (task == null) {
    return compute(_run<T, R>, (input, work, null), debugLabel: 'moyue-unpack');
  }

  final events = ReceivePort();
  SendPort? commands;
  void onCancel() {
    if (task.cancelRequested) commands?.send(null);
  }

  events.listen((event) {
    if (event is SendPort) {
      commands = event;
      onCancel();
    } else if (!task.cancelRequested) {
      final (index, count) = event as (int, int);
      try {
        task.progress(ImportStage.extracting, index, count);
      } on ImportCancelled {
        onCancel();
      }
    }
  });
  task.addListener(onCancel);
  try {
    final result = await compute(_run<T, R>, (
      input,
      work,
      events.sendPort,
    ), debugLabel: 'moyue-unpack');
    task.check();
    return result;
  } on ImportCancelled {
    task.check();
    rethrow;
  } finally {
    events.close();
    task.removeListener(onCancel);
  }
}

Future<R> _run<T, R>(
  (T, Future<R> Function(T, ArchiveProgress?), SendPort?) request,
) async {
  final (input, work, events) = request;
  if (events == null) return work(input, null);
  final commands = ReceivePort();
  var cancelled = false;
  commands.listen((_) => cancelled = true);
  events.send(commands.sendPort);
  final progress = ArchiveProgress((_, i, n) => events.send((i, n)), () {
    if (cancelled) throw const ImportCancelled(timedOut: false);
  });
  try {
    return await work(input, progress);
  } finally {
    commands.close();
  }
}

/// 以实际解压工作驱动进度，定期让出事件循环接收取消消息。
class ArchiveProgress {
  ArchiveProgress(this._report, this._check);
  final void Function(ImportStage, int, int) _report;
  final VoidCallback _check;
  final _clock = Stopwatch()..start();
  bool _reported = false;
  int _index = 0;
  int _count = 0;

  Future<void> entry(int index, int count) {
    _index = index;
    _count = count;
    return chunk();
  }

  Future<void> chunk() async {
    _check();
    if (_reported && _clock.elapsedMilliseconds < 100) return;
    _reported = true;
    _clock.reset();
    _report(ImportStage.extracting, _index, _count);
    await Future<void>.delayed(Duration.zero);
    _check();
  }
}
