import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/core/files/document_import_policy.dart';
import 'package:moyue_application/services/incoming_file_service.dart';
import 'package:xml/xml.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.moyue.application/incoming_files');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final service = IncomingFileService.instance;
  setUpAll(service.initialize);

  Future<void> notifyFiles() => messenger.handlePlatformMessage(
    channel.name,
    const StandardMethodCodec().encodeMethodCall(
      const MethodCall('incomingFilesAvailable'),
    ),
    (_) {},
  );

  test('系统分享无法读取或不支持的文件会生成错误事件', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'takePendingFiles');
      return [
        {'name': '文档.pdf', 'failure': 'unsupportedType'},
        {'name': '笔记.md', 'failure': 'unreadableFile'},
      ];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final events = <IncomingFileEvent>[];
    void collect() => events.add(service.latestEvent!);
    service.addListener(collect);
    addTearDown(() => service.removeListener(collect));
    await notifyFiles();
    expect(events.map((event) => event.fileName), ['文档.pdf', '笔记.md']);
    expect(events.map((event) => event.succeeded), everyElement(isFalse));
    expect(events.map((event) => event.error?.reason), [
      DocumentFailureReason.unsupportedType,
      DocumentFailureReason.unreadableFile,
    ]);
  });

  test('iOS 暂存前拒绝超限文件时保留大小限制', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return [
        {'name': '笔记.md', 'failure': 'tooLarge:8'},
      ];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await notifyFiles();
    final event = service.latestEvent!;
    expect(event.succeeded, isFalse);
    expect(event.error?.reason, DocumentFailureReason.textTooLarge);
    expect(event.error?.limitMb, 8);
  });

  test('iOS 暂存前拒绝超限 ZIP 时沿用文档包错误', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return [
        {'name': '附件.zip', 'failure': 'packageTooLarge'},
      ];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await notifyFiles();
    expect(
      service.latestEvent!.error?.reason,
      DocumentFailureReason.packageTooLarge,
    );
    expect(service.importTask, isNull);
  });

  test('取消外部文档包后跳过同批其余文件并清理接收缓存', () async {
    final root = await Directory.systemTemp.createTemp('moyue-incoming-');
    addTearDown(() => root.delete(recursive: true));
    final files = [File('${root.path}/a.zip'), File('${root.path}/b.moyue')];
    for (final file in files) {
      await file.writeAsBytes([1, 2, 3]);
    }
    messenger.setMockMethodCallHandler(channel, (call) async {
      return [
        for (final file in files)
          {'name': file.uri.pathSegments.last, 'path': file.path},
      ];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var started = 0;
    void cancel() {
      if (service.importTask != null) {
        started++;
        service.importTask!.cancel();
      }
    }

    service.addListener(cancel);
    addTearDown(() => service.removeListener(cancel));
    await notifyFiles();
    expect(started, 1);
    expect(service.latestEvent!.cancelled?.timedOut, isFalse);
    expect(service.importTask, isNull);
    expect(root.listSync(), isEmpty);
  });

  test('外部导入和书库支持相同的文档、电子书与归档', () {
    for (final ext in ['EPUB', 'txt', 'MD', 'html', 'HTM', 'zip', 'moyue']) {
      expect(
        DocumentImportPolicy.supportedExtensionOf('笔记.$ext'),
        ext.toLowerCase(),
      );
    }
    for (final name in ['script.js', 'image.png', 'document.pdf', 'README']) {
      expect(
        DocumentImportPolicy.supportedExtensionOf(name),
        isNull,
        reason: name,
      );
    }
  });

  test('单文件导入允许恰好达到上限，超限错误带有对应大小', () {
    for (final (ext, mb) in [
      ('md', 8),
      ('html', 8),
      ('htm', 8),
      ('epub', 80),
      ('txt', 40),
    ]) {
      final bytes = mb * 1024 * 1024;
      DocumentImportPolicy.checkSize(ext, bytes);
      expect(
        () => DocumentImportPolicy.checkSize(ext, bytes + 1),
        throwsA(isA<DocumentFailure>().having((e) => e.limitMb, 'MB', mb)),
      );
    }
  });

  test('Android 打开、分享和批量分享均声明支持的文档类型', () {
    final manifest = XmlDocument.parse(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
    );
    final activity = manifest
        .findAllElements('activity')
        .singleWhere(
          (node) => node.getAttribute('android:name') == '.MainActivity',
        );
    for (final action in ['VIEW', 'SEND', 'SEND_MULTIPLE']) {
      final types = activity
          .findElements('intent-filter')
          .where(
            (filter) => filter
                .findElements('action')
                .any(
                  (node) =>
                      node.getAttribute('android:name') ==
                      'android.intent.action.$action',
                ),
          )
          .expand((filter) => filter.findElements('data'))
          .map((node) => node.getAttribute('android:mimeType'));
      expect(
        types,
        containsAll([
          'application/epub+zip',
          'text/plain',
          'text/markdown',
          'text/html',
          'application/zip',
          'application/x-moyue',
        ]),
        reason: action,
      );
    }
  });
}
