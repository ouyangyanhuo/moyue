import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/core/files/document_import_policy.dart';
import 'package:moyue_application/services/incoming_file_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('系统分享无法读取或不支持的文件会生成错误事件', () async {
    const channel = MethodChannel('com.moyue.application/incoming_files');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => [
        {'name': '文档.pdf', 'failure': 'unsupportedType'},
        {'name': '笔记.md', 'failure': 'unreadableFile'},
      ],
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final service = IncomingFileService.instance;
    final events = <IncomingFileEvent>[];
    void collect() => events.add(service.latestEvent!);
    service.addListener(collect);
    addTearDown(() => service.removeListener(collect));
    await service.initialize();
    expect(events.map((event) => event.fileName), ['文档.pdf', '笔记.md']);
    expect(events.map((event) => event.succeeded), everyElement(isFalse));
    expect(events.map((event) => event.error?.reason), [
      DocumentFailureReason.unsupportedType,
      DocumentFailureReason.unreadableFile,
    ]);
  });
  test('外部导入和书库支持相同的文档、电子书与归档', () {
    expect(DocumentImportPolicy.supportedExtensionOf('book.EPUB'), isNotNull);
    expect(DocumentImportPolicy.supportedExtensionOf('book.txt'), isNotNull);
    expect(DocumentImportPolicy.supportedExtensionOf('笔记.MD'), isNotNull);
    expect(DocumentImportPolicy.supportedExtensionOf('page.html'), isNotNull);
    expect(DocumentImportPolicy.supportedExtensionOf('legacy.HTM'), isNotNull);
    expect(DocumentImportPolicy.supportedExtensionOf('archive.zip'), isNotNull);
    expect(DocumentImportPolicy.supportedExtensionOf('book.moyue'), isNotNull);
    expect(DocumentImportPolicy.supportedExtensionOf('script.js'), isNull);
    expect(DocumentImportPolicy.supportedExtensionOf('image.png'), isNull);
    expect(DocumentImportPolicy.supportedExtensionOf('document.pdf'), isNull);
    expect(DocumentImportPolicy.supportedExtensionOf('README'), isNull);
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

  test('Android 声明并桥接系统打开与分享文件', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final activity = File(
      'android/app/src/main/kotlin/com/moyue/application/MainActivity.kt',
    ).readAsStringSync();

    expect(manifest, contains('android.intent.action.VIEW'));
    expect(manifest, contains('android.intent.action.SEND'));
    expect(manifest, contains('android.intent.action.SEND_MULTIPLE'));
    for (final mime in const [
      'application/epub+zip',
      'text/plain',
      'text/markdown',
      'text/html',
      'application/zip',
      'application/x-moyue',
    ]) {
      expect(manifest, contains(mime));
    }
    expect(activity, contains('com.moyue.application/incoming_files'));
    expect(activity, contains('captureIncomingIntent(intent)'));
    expect(activity, contains('"application/epub+zip" -> "epub"'));
    expect(activity, contains('"text/plain" -> "txt"'));
    expect(activity, contains('takePendingFiles'));
  });
}
