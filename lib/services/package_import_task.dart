import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

enum ImportStage {
  reading,
  inspecting,
  extracting,
  documents,
  resources,
  saving,
  moving,
}

class ImportCancelled implements Exception {
  const ImportCancelled({required this.timedOut});
  final bool timedOut;
}

/// 一个文档包对应一个任务，由发起导入的一方在清理完成后释放。
class PackageImportTask extends ChangeNotifier with WidgetsBindingObserver {
  PackageImportTask({this.isEpub = false}) {
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    didChangeAppLifecycleState(
      binding.lifecycleState ?? AppLifecycleState.resumed,
    );
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  final bool isEpub;
  late final Timer _timer;
  final _elapsed = Stopwatch()..start();
  final _refresh = Stopwatch()..start();
  bool _paused = false;
  int _idle = 0;
  ImportStage stage = ImportStage.reading;
  int current = 0;
  int total = 0;
  ImportCancelled? _cancelled;

  bool get timedOut => _cancelled?.timedOut ?? false;
  bool get slow => _idle >= 10;
  bool get stalled => _idle >= 30;
  bool get cancelRequested => _cancelled != null;
  bool get canCancel =>
      !cancelRequested &&
      stage != ImportStage.saving &&
      stage != ImportStage.moving;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _paused = state != AppLifecycleState.resumed;
  }

  void _tick() {
    if (_paused || cancelRequested) return;
    _idle++;
    if (_idle >= 60 && canCancel) {
      cancel(timedOut: true);
    } else if (_idle == 10 || _idle == 30) {
      _log('无进度 ${_idle}s');
      notifyListeners();
    }
  }

  void cancel({bool timedOut = false}) {
    if (!canCancel) return;
    _cancelled = ImportCancelled(timedOut: timedOut);
    _log(timedOut ? '超时请求取消' : '用户请求取消');
    notifyListeners();
  }

  void check() {
    if (_cancelled case final reason?) throw reason;
  }

  /// 只在实际处理了数据或进入新阶段时调用。阶段切换不等待节流。
  void progress(ImportStage next, [int index = 0, int count = 0]) {
    check();
    final changed = stage != next;
    final refresh = changed || slow || _refresh.elapsedMilliseconds >= 100;
    _idle = 0;
    stage = next;
    current = index;
    total = count;
    if (changed) _log('进入阶段');
    if (refresh) {
      _refresh.reset();
      notifyListeners();
      check();
    }
  }

  // 文件选择器的只读 Future 不能中断，取消后丢弃迟到的结果，不再启动导入。
  Future<T> read<T>(Future<T> pending) async {
    final stopped = Completer<T>();
    void onCancel() {
      if (cancelRequested && !stopped.isCompleted) {
        stopped.completeError(_cancelled!);
      }
    }

    addListener(onCancel);
    try {
      final result = Future.any([pending, stopped.future]);
      onCancel();
      return await result;
    } finally {
      removeListener(onCancel);
    }
  }

  /// 取消时也能中止正在等待下一个数据块的订阅。
  Stream<List<int>> chunks(Stream<List<int>> source) async* {
    check();
    final input = StreamIterator(source);
    Future<void>? stopping;
    void onCancel() {
      if (cancelRequested) stopping ??= input.cancel();
    }

    addListener(onCancel);
    try {
      while (await input.moveNext()) {
        check();
        if (input.current.isNotEmpty) progress(ImportStage.reading);
        yield input.current;
      }
      check();
    } finally {
      removeListener(onCancel);
      await (stopping ?? input.cancel());
    }
  }

  void _log(String event) {
    if (kDebugMode) {
      developer.log(
        '导入 $event ${stage.name} $current/$total，累计 ${_elapsed.elapsedMilliseconds} ms',
        name: 'moyue',
      );
    }
  }

  @override
  void dispose() {
    _log('结束');
    _timer.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
