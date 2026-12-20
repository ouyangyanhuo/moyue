import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyue_application/core/files/document_failure.dart';
import 'package:moyue_application/services/document_package_service.dart';
import 'package:moyue_application/services/package_import_task.dart';
import 'package:moyue_application/services/package_stream_io.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/package_stores.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('有效进度重置超时，后台时间不计入，连续 60 秒无进度才请求取消', (tester) async {
    final task = PackageImportTask();
    task.didChangeAppLifecycleState(AppLifecycleState.resumed);
    try {
      await tester.pump(const Duration(seconds: 10));
      expect(task.slow, isTrue);
      expect(task.stalled, isFalse);
      task.progress(ImportStage.extracting, 1, 3);
      await tester.pump(const Duration(seconds: 30));
      expect(task.stalled, isTrue);
      task.progress(ImportStage.extracting, 1, 3);
      expect(task.slow, isFalse);
      task.didChangeAppLifecycleState(AppLifecycleState.paused);
      await tester.pump(const Duration(minutes: 2));
      expect(task.cancelRequested, isFalse);
      task.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 59));
      expect(task.cancelRequested, isFalse);
      await tester.pump(const Duration(seconds: 1));
      task.cancel();
      expect(task.canCancel, isFalse);
      expect(
        task.check,
        throwsA(isA<ImportCancelled>().having((e) => e.timedOut, '超时', true)),
      );
    } finally {
      task.dispose();
    }
  });

  testWidgets('提交和后续搬移期间只能提醒，无法打断写入', (tester) async {
    final task = PackageImportTask();
    task.didChangeAppLifecycleState(AppLifecycleState.resumed);
    for (final stage in [ImportStage.saving, ImportStage.moving]) {
      task.progress(stage);
      task.cancel();
      await tester.pump(const Duration(seconds: 70));
      expect(task.stalled, isTrue);
      expect(task.canCancel, isFalse);
      expect(task.cancelRequested, isFalse);
    }
    task.dispose();
  });

  test('输入流断流时也能取消，不必等待下一块', () async {
    final task = PackageImportTask();
    addTearDown(task.dispose);
    final listening = Completer<void>();
    final stream = StreamController<List<int>>(onListen: listening.complete);
    addTearDown(stream.close);
    final result = openPackageStream(stream.stream, task: task);
    await listening.future;
    task.cancel();
    await expectLater(
      result.timeout(const Duration(seconds: 5)),
      throwsA(isA<ImportCancelled>()),
    );
    expect(stream.hasListener, isFalse);
  });

  test('解包失败保留原有格式错误', () async {
    final task = PackageImportTask();
    addTearDown(task.dispose);
    await expectLater(
      openPackageStream(Stream.value([1, 2, 3]), task: task),
      throwsA(isA<DocumentFailure>()),
    );
  });

  group('文档包导入', () {
    late Directory root;
    late DocumentPackageService service;
    final archive = Archive();
    for (final name in ['a.md', 'b.md', 'c.md']) {
      archive.addFile(ArchiveFile.string(name, '# 同名'));
    }
    final bytes = ZipEncoder().encodeBytes(archive);

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      root = await Directory.systemTemp.createTemp('moyue-task-test-');
      service = DocumentPackageService(store: DiskPackageStore(root));
    });
    tearDown(() async {
      await service.close();
      await root.delete(recursive: true);
    });

    test('内存与流式解压都可取消，保留已有同名文件夹，重试后正常入库', () async {
      await service.createFolder('同名');
      final existing = (await service.loadFolders()).single;
      for (final disk in [false, true]) {
        final task = PackageImportTask();
        addTearDown(task.dispose);
        task.addListener(() {
          if (task.stage == ImportStage.extracting) task.cancel();
        });
        final result = disk
            ? service.importArchive('同名.zip', Stream.value(bytes), task: task)
            : service.importFile('同名.zip', bytes, task: task);
        await expectLater(result, throwsA(isA<ImportCancelled>()));
        expect((await service.loadFolders()).single.id, existing.id);
      }
      final task = PackageImportTask();
      addTearDown(task.dispose);
      final stages = <ImportStage>[];
      task.addListener(() {
        stages.add(task.stage);
        if (task.stage == ImportStage.saving) task.cancel();
      });
      await service.importArchive('同名.zip', Stream.value(bytes), task: task);
      expect(
        stages,
        containsAllInOrder([
          ImportStage.inspecting,
          ImportStage.extracting,
          ImportStage.documents,
          ImportStage.saving,
        ]),
      );
      final folders = await service.loadFolders();
      expect(folders.map((f) => f.name), ['同名', '同名']);
      expect(
        folders.singleWhere((f) => f.id != existing.id).documents,
        hasLength(3),
      );
    });

    test('单个大条目的解压期间能请求取消', () async {
      final file = Uint8List(4 * 1024 * 1024);
      final large = Archive()
        ..addFile(ArchiveFile.noCompress('audio.mp3', file.length, file))
        ..addFile(ArchiveFile.string('body.md', '# 标题'));
      final task = PackageImportTask();
      addTearDown(task.dispose);
      task.addListener(() {
        if (task.stage == ImportStage.extracting) task.cancel();
      });
      await expectLater(
        service.importArchive(
          '文件.zip',
          Stream.value(ZipEncoder().encodeBytes(large)),
          task: task,
        ),
        throwsA(isA<ImportCancelled>()),
      );
      expect(await service.loadFolders(), isEmpty);
    });
  });
}
