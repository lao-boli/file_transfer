import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_transfer/models/app_settings.dart';
import 'package:file_transfer/services/file_system_service.dart';
import 'package:file_transfer/services/peer_download_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('规范化手机互传地址并补全默认端口', () {
    expect(normalizePeerAddress('192.168.0.8'), 'http://192.168.0.8:8080');
    expect(
      normalizePeerAddress('http://redmi.local:9090/files'),
      'http://redmi.local:9090',
    );
    expect(() => normalizePeerAddress('file:///tmp'), throwsFormatException);
  });

  test('接收 ZIP 后自动解压并删除压缩包', () async {
    final root = await Directory.systemTemp.createTemp('peer-download-test-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final archive = Archive()
      ..addFile(ArchiveFile('hello.txt', 5, utf8.encode('hello')));
    final zipBytes = ZipEncoder().encode(archive)!;
    server.listen((request) async {
      request.response.headers.contentType = ContentType('application', 'zip');
      request.response.contentLength = zipBytes.length;
      request.response.add(zipBytes);
      await request.response.close();
    });

    try {
      final service =
          PeerDownloadService(FileSystemService(rootPath: root.path));
      final progress = <PeerDownloadProgress>[];
      final result = await service.download(
        request: PeerDownloadRequest(
          url: Uri.parse('http://127.0.0.1:${server.port}/download'),
          filename: 'files.zip',
          label: '测试压缩包',
          method: 'GET',
          headers: const <String, String>{},
        ),
        destinationPath: '/Download/FileTransfer',
        autoExtractZip: true,
        extractZipToArchiveDirectory: true,
        deleteZipAfterExtract: true,
        onProgress: progress.add,
      );

      expect(result.archiveDeleted, isTrue);
      expect(await File(result.filePath).exists(), isFalse);
      expect(result.extractedPath, isNotNull);
      expect(
        await File('${result.extractedPath}${Platform.pathSeparator}hello.txt')
            .readAsString(),
        'hello',
      );
      expect(progress, isNotEmpty);
      expect(progress.last.loaded, zipBytes.length);
    } finally {
      await server.close(force: true);
      await root.delete(recursive: true);
    }
  });

  test('ZIP 可以直接解压到当前接收目录', () async {
    final root =
        await Directory.systemTemp.createTemp('peer-download-current-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final archive = Archive()
      ..addFile(ArchiveFile('nested/hello.txt', 5, utf8.encode('hello')));
    final zipBytes = ZipEncoder().encode(archive)!;
    server.listen((request) async {
      request.response.headers.contentType = ContentType('application', 'zip');
      request.response.contentLength = zipBytes.length;
      request.response.add(zipBytes);
      await request.response.close();
    });

    try {
      final service =
          PeerDownloadService(FileSystemService(rootPath: root.path));
      final result = await service.download(
        request: PeerDownloadRequest(
          url: Uri.parse('http://127.0.0.1:${server.port}/download'),
          filename: 'files.zip',
          label: '测试压缩包',
          method: 'GET',
          headers: const <String, String>{},
        ),
        destinationPath: '/Download/FileTransfer',
        autoExtractZip: true,
        extractZipToArchiveDirectory: false,
        deleteZipAfterExtract: false,
        onProgress: (_) {},
      );

      final destination = Directory(
        '${root.path}${Platform.pathSeparator}Download'
        '${Platform.pathSeparator}FileTransfer',
      );
      expect(result.extractedPath, destination.path);
      expect(
        await File(
          '${destination.path}${Platform.pathSeparator}nested'
          '${Platform.pathSeparator}hello.txt',
        ).readAsString(),
        'hello',
      );
      expect(await File(result.filePath).exists(), isTrue);
    } finally {
      await server.close(force: true);
      await root.delete(recursive: true);
    }
  });
}
