import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:file_transfer/data/message_repository.dart';
import 'package:file_transfer/data/settings_repository.dart';
import 'package:file_transfer/models/app_settings.dart';
import 'package:file_transfer/models/text_message.dart';
import 'package:file_transfer/services/file_system_service.dart';
import 'package:file_transfer/services/media_gallery_service.dart';
import 'package:flutter/services.dart';
import 'package:http_parser/http_parser.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';

class HttpServerService {
  HttpServerService({
    required SettingsRepository settingsRepository,
    required MessageRepository messageRepository,
    required FileSystemService fileSystemService,
    required MediaGalleryService mediaGalleryService,
  })  : _settingsRepository = settingsRepository,
        _messageRepository = messageRepository,
        _files = fileSystemService,
        _gallery = mediaGalleryService;

  final SettingsRepository _settingsRepository;
  final MessageRepository _messageRepository;
  final FileSystemService _files;
  final MediaGalleryService _gallery;
  HttpServer? _server;

  Future<List<String>> start(int port) async {
    if (_server != null) return _networkAddresses(port);
    final handler = const Pipeline()
        .addMiddleware(_requestLoggingMiddleware())
        .addMiddleware(_errorMiddleware())
        .addHandler(_router.call);
    _server = await shelf_io.serve(handler, InternetAddress.anyIPv4, port);
    return _networkAddresses(port);
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  Router get _router {
    final router = Router();
    router.get('/api/status', _status);
    router.get('/api/files', _listFiles);
    router.post('/api/directories', _createDirectory);
    router.put('/api/entries/rename', _renameEntry);
    router.post('/api/entries/transfer', _transferEntry);
    router.delete('/api/entries', _deleteEntry);
    router.post('/api/upload', _uploadFiles);
    router.post('/api/upload/conflicts', _uploadConflicts);
    router.get('/api/download', _downloadFile);
    router.get('/api/open', _openFile);
    router.post('/api/download/batch', _batchDownload);
    router.get('/api/preview', _previewFile);
    router.get('/api/thumbnail', _fileThumbnail);
    router.get('/api/settings', _getSettings);
    router.put('/api/settings', _updateSettings);
    router.get('/api/messages', _getMessages);
    router.get('/api/messages/wait', _waitForMessages);
    router.post('/api/messages', _sendMessage);
    router.delete('/api/messages', _deleteMessage);
    router.get('/api/gallery/albums', _getAlbums);
    router.get('/api/gallery/photos', _getAlbumPhotos);
    router.get('/api/gallery/thumbnail', _getGalleryThumbnail);
    router.get('/api/gallery/image', _getGalleryImage);
    router.get('/api/gallery/download', _downloadGalleryImage);
    router.post('/api/gallery/download/batch', _batchDownloadGalleryImages);
    router.post('/api/favorites', _addFavorite);
    router.put('/api/favorites', _reorderFavorites);
    router.delete('/api/favorites', _removeFavorite);
    router.get('/<ignored|.*>', _staticAsset);
    return router;
  }

  Middleware _errorMiddleware() {
    return (innerHandler) {
      return (request) async {
        try {
          return await innerHandler(request);
        } on FileSystemException catch (error, stackTrace) {
          _logRequestError(request, error, stackTrace);
          final denied = error.osError?.errorCode == 13 ||
              error.message.contains('权限') ||
              error.message.contains('读取');
          return _json(
            <String, dynamic>{'error': error.message},
            status: denied ? 403 : 400,
          );
        } on IOException catch (error, stackTrace) {
          _logRequestError(request, error, stackTrace);
          return _json(<String, dynamic>{'error': error.toString()},
              status: 403);
        } on FormatException catch (error, stackTrace) {
          _logRequestError(request, error, stackTrace);
          return _json(<String, dynamic>{'error': error.message}, status: 400);
        } catch (error, stackTrace) {
          _logRequestError(request, error, stackTrace);
          return _json(
            <String, dynamic>{
              'error': '服务器处理请求失败',
              'type': error.runtimeType.toString(),
            },
            status: 500,
          );
        }
      };
    };
  }

  Middleware _requestLoggingMiddleware() {
    return (innerHandler) {
      final loggedHandler = logRequests()(innerHandler);
      return (request) {
        if (request.url.path == 'api/messages/wait') {
          return innerHandler(request);
        }
        return loggedHandler(request);
      };
    };
  }

  Future<Response> _status(Request request) async {
    final settings = await _settingsRepository.load();
    return _json(<String, dynamic>{
      'name': '局域网文件站',
      'root': '/',
      'startPath':
          settings.restoreLastPath ? settings.lastPath : settings.defaultPath,
    });
  }

  Future<Response> _listFiles(Request request) async {
    final query = request.url.queryParameters;
    final result = await _files.listDirectory(
      path: query['path'] ?? '/',
      search: query['search'] ?? '',
      sort: query['sort'] ?? 'name',
      order: query['order'] ?? 'asc',
    );
    try {
      await _settingsRepository.update(lastPath: result['path'] as String);
    } catch (error, stackTrace) {
      developer.log(
        '保存最后访问路径失败，path=${result['path']}',
        name: 'file_transfer.settings',
        level: 1000,
        error: error,
        stackTrace: stackTrace,
      );
    }
    return _json(result);
  }

  Future<Response> _createDirectory(Request request) async {
    final body =
        jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    final path = body['path'] as String? ?? '/';
    final name = body['name'] as String? ?? '';
    final createdPath = await _files.createDirectory(
      parentPath: path,
      name: name,
    );
    return _json(<String, dynamic>{'path': createdPath}, status: 201);
  }

  Future<Response> _renameEntry(Request request) async {
    final body =
        jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    final sourcePath = _files.normalizeVirtualPath(body['path'] as String?);
    final renamedPath = await _files.renameEntry(
      path: sourcePath,
      newName: body['name'] as String? ?? '',
    );
    await _replaceFavoritePrefix(sourcePath, renamedPath);
    return _json(<String, dynamic>{'path': renamedPath});
  }

  Future<Response> _transferEntry(Request request) async {
    final body =
        jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    final sourcePath =
        _files.normalizeVirtualPath(body['sourcePath'] as String?);
    final destinationPath =
        _files.normalizeVirtualPath(body['destinationPath'] as String?);
    final operation = body['operation'] as String? ?? 'copy';
    if (operation != 'copy' && operation != 'move') {
      throw const FormatException('无效的文件操作方式');
    }
    final transferredPath = await _files.transferEntry(
      sourcePath: sourcePath,
      destinationPath: destinationPath,
      move: operation == 'move',
    );
    if (operation == 'move') {
      await _replaceFavoritePrefix(sourcePath, transferredPath);
    }
    return _json(<String, dynamic>{'path': transferredPath});
  }

  Future<Response> _deleteEntry(Request request) async {
    final path =
        _files.normalizeVirtualPath(request.url.queryParameters['path']);
    await _files.deleteEntry(path);
    await _removeFavoritePrefix(path);
    return Response(204);
  }

  Future<Response> _uploadFiles(Request request) async {
    final destinationPath = request.url.queryParameters['path'] ?? '/';
    final policy =
        request.url.queryParameters['policy'] ?? uploadConflictOverwrite;
    if (!<String>{
      uploadConflictOverwrite,
      uploadConflictRename,
      uploadConflictSkip,
    }.contains(policy)) {
      throw const FormatException('无效的文件重名处理方式');
    }
    final destination = Directory(_files.resolve(destinationPath));
    if (!await destination.exists()) {
      throw const FileSystemException('上传目录不存在');
    }

    final contentType = request.headers[HttpHeaders.contentTypeHeader];
    if (contentType == null) throw const FormatException('缺少上传内容类型');
    final mediaType = MediaType.parse(contentType);
    final boundary = mediaType.parameters['boundary'];
    if (mediaType.mimeType != 'multipart/form-data' || boundary == null) {
      throw const FormatException('仅支持 multipart/form-data 上传');
    }

    final parts = MimeMultipartTransformer(boundary).bind(request.read());
    final uploaded = <String>[];
    final skipped = <String>[];
    final renamed = <Map<String, String>>[];
    await for (final part in parts) {
      final disposition = part.headers['content-disposition'];
      if (disposition == null) continue;
      final filename = _multipartFilename(disposition);
      if (filename == null || filename.isEmpty) continue;
      final safeName = _safeUploadName(filename);
      if (safeName.isEmpty || safeName == '.' || safeName == '..') continue;
      var targetName = safeName;
      var file = File(p.join(destination.path, targetName));
      final directoryConflict = await Directory(file.path).exists();
      final fileConflict = await file.exists();
      if (directoryConflict || fileConflict) {
        if (policy == uploadConflictSkip) {
          await part.drain<void>();
          skipped.add(safeName);
          continue;
        }
        if (policy == uploadConflictRename) {
          targetName = await _availableUploadName(destination, safeName);
          file = File(p.join(destination.path, targetName));
          renamed.add(<String, String>{'from': safeName, 'to': targetName});
        } else if (directoryConflict) {
          await part.drain<void>();
          skipped.add(safeName);
          continue;
        }
      }
      await part.pipe(file.openWrite());
      uploaded.add(targetName);
    }
    return _json(<String, dynamic>{
      'uploaded': uploaded,
      'skipped': skipped,
      'renamed': renamed,
    });
  }

  Future<Response> _uploadConflicts(Request request) async {
    final body =
        jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    final destinationPath = body['path'] as String? ?? '/';
    final destination = Directory(_files.resolve(destinationPath));
    if (!await destination.exists()) {
      throw const FileSystemException('上传目录不存在');
    }
    final names = body['names'] as List<dynamic>? ?? const <dynamic>[];
    final seen = <String>{};
    final conflicts = <Map<String, dynamic>>[];
    for (var index = 0; index < names.length; index++) {
      final value = names[index];
      if (value is! String) continue;
      final safeName = _safeUploadName(value);
      if (safeName.isEmpty || safeName == '.' || safeName == '..') continue;
      final targetPath = p.join(destination.path, safeName);
      final directoryConflict = await Directory(targetPath).exists();
      final fileConflict = await File(targetPath).exists();
      final duplicateConflict = !seen.add(safeName.toLowerCase());
      if (directoryConflict || fileConflict || duplicateConflict) {
        conflicts.add(<String, dynamic>{
          'index': index,
          'name': safeName,
          'isDirectory': directoryConflict,
          'isDuplicate': duplicateConflict,
        });
      }
    }
    return _json(<String, dynamic>{'conflicts': conflicts});
  }

  Future<Response> _downloadFile(Request request) async {
    final virtualPath = request.url.queryParameters['path'];
    if (virtualPath == null) throw const FormatException('缺少文件路径');
    final file = File(_files.resolve(virtualPath));
    if (!await file.exists()) throw const FileSystemException('文件不存在');
    return _fileResponse(file, inline: false);
  }

  Future<Response> _openFile(Request request) async {
    final virtualPath = request.url.queryParameters['path'];
    if (virtualPath == null) throw const FormatException('缺少文件路径');
    final file = File(_files.resolve(virtualPath));
    if (!await file.exists()) throw const FileSystemException('文件不存在');
    return _fileResponse(file, inline: true);
  }

  Future<Response> _previewFile(Request request) async {
    final virtualPath = request.url.queryParameters['path'];
    if (virtualPath == null) throw const FormatException('缺少文件路径');
    final file = File(_files.resolve(virtualPath));
    if (!await file.exists()) throw const FileSystemException('文件不存在');
    final type = lookupMimeType(file.path) ?? '';
    if (!type.startsWith('image/')) throw const FormatException('该文件不支持预览');
    return _fileResponse(file, inline: true);
  }

  Future<Response> _fileThumbnail(Request request) async {
    final virtualPath = request.url.queryParameters['path'];
    if (virtualPath == null) throw const FormatException('缺少文件路径');
    final file = File(_files.resolve(virtualPath));
    if (!await file.exists()) throw const FileSystemException('文件不存在');
    final type = lookupMimeType(file.path) ?? '';
    if (!type.startsWith('image/')) throw const FormatException('该文件不是图片');
    final bytes = await _gallery.loadFileThumbnail(file.path);
    return Response.ok(
      bytes,
      headers: const <String, String>{
        HttpHeaders.contentTypeHeader: 'image/jpeg',
        HttpHeaders.cacheControlHeader: 'public, max-age=3600',
      },
    );
  }

  Future<Response> _batchDownload(Request request) async {
    final body =
        jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    final paths = (body['paths'] as List<dynamic>? ?? const <dynamic>[])
        .whereType<String>()
        .map(_files.normalizeVirtualPath)
        .toList();
    if (paths.isEmpty) throw const FormatException('请至少选择一个文件');
    final mode = body['mode'] as String? ?? 'separate';
    if (mode == 'separate') {
      return _json(<String, dynamic>{
        'downloads': paths
            .map((path) =>
                '/api/download?path=${Uri.encodeQueryComponent(path)}')
            .toList(),
      });
    }

    final tempDirectory = await Directory.systemTemp.createTemp(
      'file-transfer-',
    );
    final filename = 'files-${DateTime.now().millisecondsSinceEpoch}.zip';
    final zipFile = File(p.join(tempDirectory.path, filename));
    final encoder = ZipFileEncoder();
    encoder.create(zipFile.path);
    for (final virtualPath in paths) {
      final entityType =
          await FileSystemEntity.type(_files.resolve(virtualPath));
      if (entityType == FileSystemEntityType.file) {
        await encoder.addFile(
          File(_files.resolve(virtualPath)),
          p.posix.basename(virtualPath),
        );
      } else if (entityType == FileSystemEntityType.directory) {
        await encoder.addDirectory(
          Directory(_files.resolve(virtualPath)),
          includeDirName: true,
          followLinks: false,
        );
      }
    }
    await encoder.close();
    final length = await zipFile.length();
    Timer(const Duration(minutes: 10), () async {
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    });
    return Response.ok(
      zipFile.openRead(),
      headers: <String, String>{
        HttpHeaders.contentTypeHeader: 'application/zip',
        'content-disposition': 'attachment; filename="$filename"',
        HttpHeaders.contentLengthHeader: length.toString(),
      },
    );
  }

  Future<Response> _getSettings(Request request) async {
    final settings = await _settingsRepository.load();
    return _json(_settingsJson(settings));
  }

  Future<Response> _updateSettings(Request request) async {
    final body =
        jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    final port = body['port'] as int?;
    if (port != null && (port < 1024 || port > 65535)) {
      throw const FormatException('端口必须在 1024 到 65535 之间');
    }
    final settings = await _settingsRepository.update(
      port: port,
      localHostName: body['localHostName'] as String?,
      restoreLastPath: body['restoreLastPath'] as bool?,
      defaultPath: body['defaultPath'] as String?,
      uploadConflictPolicy: _uploadConflictPolicy(body['uploadConflictPolicy']),
    );
    return _json(_settingsJson(settings));
  }

  Future<Response> _getMessages(Request request) async {
    final afterId = int.tryParse(request.url.queryParameters['after'] ?? '');
    final messages = await _messageRepository.list(afterId: afterId);
    return _json(<String, dynamic>{
      'messages': messages.map(_messageJson).toList(),
    });
  }

  Future<Response> _waitForMessages(Request request) async {
    final afterId =
        int.tryParse(request.url.queryParameters['after'] ?? '') ?? 0;
    final messages = await _messageRepository.waitForChanges(afterId: afterId);
    return _json(<String, dynamic>{
      'messages': messages.map(_messageJson).toList(),
    });
  }

  Future<Response> _sendMessage(Request request) async {
    final body =
        jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    final message = await _messageRepository.send(
      content: body['content'] as String? ?? '',
      source: 'web',
    );
    return _json(_messageJson(message), status: 201);
  }

  Future<Response> _deleteMessage(Request request) async {
    final id = int.tryParse(request.url.queryParameters['id'] ?? '');
    if (id == null) {
      return _json(<String, dynamic>{'error': '消息 ID 无效'}, status: 400);
    }
    final deleted = await _messageRepository.delete(id);
    return deleted
        ? Response(204)
        : _json(<String, dynamic>{'error': '消息不存在'}, status: 404);
  }

  Future<Response> _getAlbums(Request request) async {
    final albums = await _gallery.getAlbums();
    return _json(<String, dynamic>{'albums': albums});
  }

  Future<Response> _getAlbumPhotos(Request request) async {
    final albumId = request.url.queryParameters['albumId'];
    final photos = await _gallery.getPhotos(albumId);
    return _json(<String, dynamic>{'photos': photos});
  }

  Future<Response> _getGalleryThumbnail(Request request) async {
    final id = int.tryParse(request.url.queryParameters['id'] ?? '');
    if (id == null) throw const FormatException('缺少图片 ID');
    final bytes = await _gallery.loadThumbnail(id);
    return Response.ok(
      bytes,
      headers: <String, String>{
        HttpHeaders.contentTypeHeader: 'image/jpeg',
        HttpHeaders.contentLengthHeader: bytes.length.toString(),
        HttpHeaders.cacheControlHeader: 'public, max-age=3600',
      },
    );
  }

  Future<Response> _getGalleryImage(Request request) async {
    final id = int.tryParse(request.url.queryParameters['id'] ?? '');
    if (id == null) throw const FormatException('缺少图片 ID');
    final image = await _gallery.loadImage(id);
    return Response.ok(
      image.bytes,
      headers: <String, String>{
        HttpHeaders.contentTypeHeader: image.mimeType,
        HttpHeaders.contentLengthHeader: image.bytes.length.toString(),
        'content-disposition':
            'inline; filename*=UTF-8\'\'${Uri.encodeComponent(image.name)}',
        HttpHeaders.cacheControlHeader: 'private, max-age=300',
      },
    );
  }

  Future<Response> _downloadGalleryImage(Request request) async {
    final id = int.tryParse(request.url.queryParameters['id'] ?? '');
    if (id == null) throw const FormatException('缺少图片 ID');
    final image = await _gallery.loadImage(id);
    return Response.ok(
      image.bytes,
      headers: <String, String>{
        HttpHeaders.contentTypeHeader: image.mimeType,
        HttpHeaders.contentLengthHeader: image.bytes.length.toString(),
        'content-disposition':
            'attachment; filename*=UTF-8\'\'${Uri.encodeComponent(image.name)}',
      },
    );
  }

  Future<Response> _batchDownloadGalleryImages(Request request) async {
    final body =
        jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    final ids = (body['ids'] as List<dynamic>? ?? <dynamic>[])
        .whereType<num>()
        .map((id) => id.toInt())
        .toSet()
        .toList();
    if (ids.isEmpty) throw const FormatException('请至少选择一张照片');
    final mode = body['mode'] as String? ?? 'separate';
    if (mode == 'separate') {
      return _json(<String, dynamic>{
        'downloads': ids.map((id) => '/api/gallery/download?id=$id').toList(),
      });
    }

    final archive = Archive();
    final usedNames = <String>{};
    for (final id in ids) {
      final image = await _gallery.loadImage(id);
      var archiveName = image.name;
      if (!usedNames.add(archiveName)) {
        final extension = p.extension(archiveName);
        archiveName =
            '${p.basenameWithoutExtension(archiveName)}-$id$extension';
        usedNames.add(archiveName);
      }
      archive.addFile(
        ArchiveFile(archiveName, image.bytes.length, image.bytes),
      );
    }
    final bytes = ZipEncoder().encode(archive);
    if (bytes == null) throw const FileSystemException('相册压缩包创建失败');
    final filename = 'gallery-${DateTime.now().millisecondsSinceEpoch}.zip';
    return Response.ok(
      bytes,
      headers: <String, String>{
        HttpHeaders.contentTypeHeader: 'application/zip',
        HttpHeaders.contentLengthHeader: bytes.length.toString(),
        'content-disposition': 'attachment; filename="$filename"',
      },
    );
  }

  Future<Response> _addFavorite(Request request) async {
    final body =
        jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    final path = _files.normalizeVirtualPath(body['path'] as String?);
    final settings = await _settingsRepository.load();
    final favorites = <String>{...settings.favoritePaths, path}.toList();
    final updated = await _settingsRepository.update(favoritePaths: favorites);
    return _json(<String, dynamic>{'favoritePaths': updated.favoritePaths});
  }

  Future<Response> _removeFavorite(Request request) async {
    final path =
        _files.normalizeVirtualPath(request.url.queryParameters['path']);
    final settings = await _settingsRepository.load();
    final favorites =
        settings.favoritePaths.where((item) => item != path).toList();
    final updated = await _settingsRepository.update(favoritePaths: favorites);
    return _json(<String, dynamic>{'favoritePaths': updated.favoritePaths});
  }

  Future<Response> _reorderFavorites(Request request) async {
    final body =
        jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    final paths = body['favoritePaths'] as List<dynamic>?;
    if (paths == null) throw const FormatException('缺少常用目录列表');
    final favorites = paths
        .whereType<String>()
        .map(_files.normalizeVirtualPath)
        .toSet()
        .toList();
    final updated = await _settingsRepository.update(favoritePaths: favorites);
    return _json(<String, dynamic>{'favoritePaths': updated.favoritePaths});
  }

  Future<void> _replaceFavoritePrefix(
      String sourcePath, String targetPath) async {
    final settings = await _settingsRepository.load();
    var changed = false;
    final favorites = settings.favoritePaths
        .map((favorite) {
          if (favorite == sourcePath || favorite.startsWith('$sourcePath/')) {
            changed = true;
            return '$targetPath${favorite.substring(sourcePath.length)}';
          }
          return favorite;
        })
        .toSet()
        .toList();
    if (changed) {
      await _settingsRepository.update(favoritePaths: favorites);
    }
  }

  Future<void> _removeFavoritePrefix(String path) async {
    final settings = await _settingsRepository.load();
    final favorites = settings.favoritePaths
        .where((favorite) => favorite != path && !favorite.startsWith('$path/'))
        .toList();
    if (favorites.length != settings.favoritePaths.length) {
      await _settingsRepository.update(favoritePaths: favorites);
    }
  }

  Future<Response> _staticAsset(Request request, String ignored) async {
    var path = request.url.path;
    if (path.isEmpty || path == '/') path = 'index.html';
    if (!<String>{'index.html', 'app.css', 'app.js'}.contains(path)) {
      path = 'index.html';
    }
    try {
      final data = await rootBundle.load('assets/web/$path');
      final bytes =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      return Response.ok(bytes, headers: <String, String>{
        HttpHeaders.contentTypeHeader:
            lookupMimeType(path) ?? 'application/octet-stream',
        HttpHeaders.cacheControlHeader: 'no-store, no-cache, must-revalidate',
      });
    } catch (_) {
      return Response.notFound('Not found');
    }
  }

  Response _fileResponse(File file, {required bool inline}) {
    final name = p.basename(file.path);
    final encodedName = Uri.encodeComponent(name);
    return Response.ok(
      file.openRead(),
      headers: <String, String>{
        HttpHeaders.contentTypeHeader:
            lookupMimeType(file.path) ?? 'application/octet-stream',
        HttpHeaders.contentLengthHeader: file.lengthSync().toString(),
        'content-disposition':
            '${inline ? 'inline' : 'attachment'}; filename*=UTF-8\'\'$encodedName',
      },
    );
  }

  String? _multipartFilename(String disposition) {
    final match = RegExp(r'filename="([^"]*)"').firstMatch(disposition);
    return match?.group(1);
  }

  Map<String, dynamic> _settingsJson(dynamic settings) => <String, dynamic>{
        'port': settings.port,
        'localHostName': settings.localHostName,
        'restoreLastPath': settings.restoreLastPath,
        'defaultPath': settings.defaultPath,
        'lastPath': settings.lastPath,
        'uploadConflictPolicy': settings.uploadConflictPolicy,
        'favoritePaths': settings.favoritePaths,
      };

  String? _uploadConflictPolicy(dynamic value) {
    if (value == null) return null;
    if (value is! String || !uploadConflictPolicies.contains(value)) {
      throw const FormatException('无效的文件重名处理方式');
    }
    return value;
  }

  String _safeUploadName(String filename) {
    return p.basename(filename.replaceAll('\\', '/'));
  }

  Future<String> _availableUploadName(
    Directory destination,
    String originalName,
  ) async {
    final extension = p.extension(originalName);
    final stem = extension.isEmpty
        ? originalName
        : originalName.substring(0, originalName.length - extension.length);
    var counter = 1;
    while (true) {
      final candidate = '$stem ($counter)$extension';
      final candidatePath = p.join(destination.path, candidate);
      if (!await File(candidatePath).exists() &&
          !await Directory(candidatePath).exists()) {
        return candidate;
      }
      counter++;
    }
  }

  Map<String, dynamic> _messageJson(TextMessage message) => <String, dynamic>{
        'id': message.id,
        'content': message.content,
        'source': message.source,
        'createdAt': message.createdAt.toIso8601String(),
      };

  Response _json(Object body, {int status = 200}) {
    return Response(
      status,
      body: jsonEncode(body),
      headers: const <String, String>{
        HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8'
      },
    );
  }

  Future<List<String>> _networkAddresses(int port) async {
    final addresses = <String>[];
    for (final interface
        in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final address in interface.addresses) {
        if (!address.isLoopback && _isPrivateAddress(address.address)) {
          addresses.add('http://${address.address}:$port');
        }
      }
    }
    return addresses.toSet().toList()..sort();
  }

  bool _isPrivateAddress(String address) {
    return address.startsWith('10.') ||
        address.startsWith('192.168.') ||
        RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(address);
  }

  void _logRequestError(
    Request request,
    Object error,
    StackTrace stackTrace,
  ) {
    final osError = error is FileSystemException ? error.osError : null;
    developer.log(
      '${request.method} /${request.url} 处理失败'
      '${osError == null ? '' : '，osError=${osError.message}，code=${osError.errorCode}'}',
      name: 'file_transfer.http',
      level: 1000,
      error: error,
      stackTrace: stackTrace,
    );
  }
}
