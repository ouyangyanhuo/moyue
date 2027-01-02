import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/core/files/document_import_policy.dart';
import 'package:moyue_application/core/moyue_error_log.dart';
import 'package:moyue_application/services/incoming_file_reader.dart';
import 'package:moyue_application/services/package_import_task.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';

class IncomingFileEvent {
  const IncomingFileEvent({
    required this.revision,
    required this.fileName,
    required this.succeeded,
    this.error,
    this.cancelled,
  });

  final int revision;
  final String fileName;
  final bool succeeded;
  final ImportCancelled? cancelled;
  final DocumentFailure? error;
}

/// Receives files staged by Android intents and iOS document opening.
class IncomingFileService extends ChangeNotifier {
  IncomingFileService._();

  static final instance = IncomingFileService._();
  static const _channel = MethodChannel('com.moyue.application/incoming_files');
  bool _initialized = false;
  bool _draining = false;
  bool _drainAgain = false;
  int _revision = 0;
  IncomingFileEvent? _latestEvent;
  PackageImportTask? _importTask;

  IncomingFileEvent? get latestEvent => _latestEvent;
  PackageImportTask? get importTask => _importTask;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'incomingFilesAvailable') await _drain();
    });
    await _drain();
  }

  Future<void> _drain() async {
    if (_draining) {
      _drainAgain = true;
      return;
    }
    _draining = true;
    try {
      do {
        _drainAgain = false;
        final files = await _takePendingFiles();
        var cancelled = false;
        for (final file in files) {
          if (file.path case final path?) {
            if (cancelled) {
              await deleteIncomingFile(path);
              continue;
            }
            await _import((name: file.name, path: path));
            cancelled = _latestEvent?.cancelled != null;
          } else if (!cancelled) {
            final failure = file.failure ?? '';
            final limit = failure.startsWith('tooLarge:')
                ? int.tryParse(failure.substring('tooLarge:'.length))
                : null;
            final reason = switch (failure) {
              'unsupportedType' => DocumentFailureReason.unsupportedType,
              'packageTooLarge' => DocumentFailureReason.packageTooLarge,
              _ => DocumentFailureReason.unreadableFile,
            };
            _emit(
              fileName: file.name,
              succeeded: false,
              error: limit == null
                  ? DocumentFailure(reason, 'Unable to stage incoming file')
                  : DocumentFailure.tooLarge(limit),
            );
          }
        }
      } while (_drainAgain);
    } on MissingPluginException {
      // This platform has no incoming file bridge.
    } on PlatformException {
      // A failed platform query must not prevent normal app startup.
    } finally {
      _draining = false;
    }
  }

  Future<List<({String name, String? path, String? failure})>>
  _takePendingFiles() async {
    final values = await _channel.invokeListMethod<Object?>('takePendingFiles');
    if (values == null) return const [];
    final result = <({String name, String? path, String? failure})>[];
    for (final value in values) {
      if (value is! Map) continue;
      final name = value['name'];
      final path = value['path'];
      final failure = value['failure'];
      if (name is String && name.isNotEmpty) {
        if (path is String && path.isNotEmpty) {
          result.add((name: name, path: path, failure: null));
        } else if (failure is String) {
          result.add((name: name, path: null, failure: failure));
        }
      }
    }
    return result;
  }

  Future<void> _import(({String name, String path}) file) async {
    final extension = DocumentImportPolicy.supportedExtensionOf(file.name);
    final isPackage = DocumentImportPolicy.packageExtensions.contains(
      extension,
    );
    final isEpub = extension == 'epub';
    final task = isPackage || isEpub ? PackageImportTask(isEpub: isEpub) : null;
    if (task != null) {
      _importTask = task;
      notifyListeners();
    }
    try {
      if (extension == null) {
        throw const DocumentFailure(
          DocumentFailureReason.unsupportedType,
          'Unsupported file extension',
        );
      }
      if (isPackage) {
        await MoyueStorageService.instance.importArchive(
          fileName: file.name,
          task: task,
          path: file.path,
        );
      } else {
        final reading = readIncomingFile(file.path, extension);
        final bytes = task == null ? await reading : await task.read(reading);
        await MoyueStorageService.instance.importDocumentPackage(
          fileName: file.name,
          task: task,
          bytes: bytes,
        );
      }
      _emit(fileName: file.name, succeeded: true);
    } on ImportCancelled catch (reason) {
      _emit(fileName: file.name, succeeded: false, cancelled: reason);
    } on Object catch (error, stack) {
      logMoyueFailure('Import incoming file', error, stack);
      _emit(
        fileName: file.name,
        succeeded: false,
        error: error is DocumentFailure ? error : null,
      );
    } finally {
      task?.dispose();
      await deleteIncomingFile(file.path);
    }
  }

  void _emit({
    required String fileName,
    required bool succeeded,
    DocumentFailure? error,
    ImportCancelled? cancelled,
  }) {
    _importTask = null;
    _latestEvent = IncomingFileEvent(
      revision: ++_revision,
      fileName: fileName,
      succeeded: succeeded,
      error: error,
      cancelled: cancelled,
    );
    notifyListeners();
  }
}
