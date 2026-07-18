import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:file_transfer/services/file_system_service.dart';
import 'package:path/path.dart' as p;

class PeerDownloadRequest {
  const PeerDownloadRequest({
    required this.url,
    required this.filename,
    required this.label,
    required this.method,
    required this.headers,
    this.body,
  });

  factory PeerDownloadRequest.fromJson(Map<String, dynamic> json) {
    final url = Uri.tryParse(json['url'] as String? ?? '');
    if (url == null || !url.hasScheme || url.host.isEmpty) {
      throw const FormatException('下载地址无效');
    }
    final headers = <String, String>{};
    final rawHeaders = json['headers'];
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        headers[entry.key.toString()] = entry.value.toString();
      }
    }
    return PeerDownloadRequest(
      url: url,
      filename: json['filename'] as String? ?? '接收文件',
      label: json['label'] as String? ?? '接收文件',
      method: (json['method'] as String? ?? 'GET').toUpperCase(),
      headers: headers,
      body: json['body'] as String?,
    );
  }

  final Uri url;
  final String filename;
  final String label;
  final String method;
  final Map<String, String> headers;
  final String? body;
}

class PeerDownloadProgress {
  const PeerDownloadProgress({
    required this.label,
    required this.loaded,
    required this.total,
  });

  final String label;
  final int loaded;
  final int total;
}

class PeerDownloadResult {
  const PeerDownloadResult({
    required this.filePath,
    this.extractedPath,
    this.archiveDeleted = false,
  });

  final String filePath;
  final String? extractedPath;
  final bool archiveDeleted;
}

class PeerDownloadService {
  PeerDownloadService(this._files);

  final FileSystemService _files;

  Future<void> ensureDefaultDirectory() async {
    await _files.ensureDirectory('/Download/FileTransfer');
  }

  Future<PeerDownloadResult> download({
    required PeerDownloadRequest request,
    required String destinationPath,
    required bool autoExtractZip,
    required bool extractZipToArchiveDirectory,
    required bool deleteZipAfterExtract,
    required void Function(PeerDownloadProgress progress) onProgress,
  }) async {
    final destination = await _files.ensureDirectory(destinationPath);
    final filename = _safeFilename(request.filename);
    final target = await _availableFile(destination, filename);
    final partial = File('${target.path}.part');
    final client = HttpClient();
    try {
      final httpRequest = await client.openUrl(request.method, request.url);
      request.headers.forEach(httpRequest.headers.set);
      if (request.body != null) httpRequest.write(request.body);
      final response = await httpRequest.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final message = await utf8.decoder.bind(response).join();
        throw HttpException(
          _responseError(message, response.statusCode),
          uri: request.url,
        );
      }
      final total = response.contentLength > 0 ? response.contentLength : 0;
      var loaded = 0;
      final sink = partial.openWrite();
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          loaded += chunk.length;
          onProgress(PeerDownloadProgress(
            label: request.label,
            loaded: loaded,
            total: total,
          ));
        }
      } finally {
        await sink.close();
      }
      final file = await partial.rename(target.path);
      if (!autoExtractZip || p.extension(file.path).toLowerCase() != '.zip') {
        return PeerDownloadResult(filePath: file.path);
      }
      final extractionDirectory = extractZipToArchiveDirectory
          ? await _availableDirectory(
              destination,
              p.basenameWithoutExtension(file.path),
            )
          : destination;
      final input = InputFileStream(file.path);
      try {
        final archive = ZipDecoder().decodeBuffer(input);
        await extractArchiveToDisk(archive, extractionDirectory.path);
      } finally {
        await input.close();
      }
      var deleted = false;
      if (deleteZipAfterExtract) {
        await file.delete();
        deleted = true;
      }
      return PeerDownloadResult(
        filePath: file.path,
        extractedPath: extractionDirectory.path,
        archiveDeleted: deleted,
      );
    } catch (_) {
      if (await partial.exists()) await partial.delete();
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<File> _availableFile(Directory directory, String filename) async {
    final extension = p.extension(filename);
    final stem = extension.isEmpty
        ? filename
        : filename.substring(0, filename.length - extension.length);
    var candidate = filename;
    var counter = 1;
    while (await File(p.join(directory.path, candidate)).exists() ||
        await Directory(p.join(directory.path, candidate)).exists()) {
      candidate = '$stem ($counter)$extension';
      counter++;
    }
    return File(p.join(directory.path, candidate));
  }

  Future<Directory> _availableDirectory(
    Directory parent,
    String preferredName,
  ) async {
    final safeName = _safeFilename(preferredName);
    var candidate = safeName;
    var counter = 1;
    while (await Directory(p.join(parent.path, candidate)).exists() ||
        await File(p.join(parent.path, candidate)).exists()) {
      candidate = '$safeName ($counter)';
      counter++;
    }
    return Directory(p.join(parent.path, candidate));
  }

  String _safeFilename(String value) {
    final filename = p.basename(value.replaceAll('\\', '/')).trim();
    if (filename.isEmpty || filename == '.' || filename == '..') {
      return '接收文件-${DateTime.now().millisecondsSinceEpoch}';
    }
    return filename.replaceAll(RegExp(r'[\u0000-\u001f]'), '_');
  }

  String _responseError(String body, int statusCode) {
    try {
      final json = jsonDecode(body);
      if (json is Map && json['error'] is String) {
        return json['error'] as String;
      }
    } catch (_) {
      // 使用 HTTP 状态作为错误信息。
    }
    return '接收失败（HTTP $statusCode）';
  }
}
