import 'dart:developer' as developer;
import 'dart:io';

import 'package:path/path.dart' as p;

class FileSystemService {
  FileSystemService({String? rootPath})
      : rootPath = p.normalize(rootPath ?? _defaultRootPath());

  final String rootPath;

  static String _defaultRootPath() {
    if (Platform.isAndroid) return '/storage/emulated/0';
    return Directory.current.path;
  }

  String normalizeVirtualPath(String? value) {
    final raw = (value ?? '/').replaceAll('\\', '/');
    final normalized = p.posix.normalize('/$raw');
    return normalized == '.' ? '/' : normalized;
  }

  String resolve(String? virtualPath) {
    final normalized = normalizeVirtualPath(virtualPath);
    final relative = normalized == '/' ? '' : normalized.substring(1);
    final resolved = p.normalize(p.join(rootPath, relative));
    if (resolved != rootPath && !p.isWithin(rootPath, resolved)) {
      throw const FileSystemException('路径超出共享目录');
    }
    return resolved;
  }

  String toVirtualPath(String systemPath) {
    final normalized = p.normalize(systemPath);
    if (normalized == rootPath) return '/';
    if (!p.isWithin(rootPath, normalized)) {
      throw const FileSystemException('路径超出共享目录');
    }
    return '/${p.relative(normalized, from: rootPath).replaceAll('\\', '/')}';
  }

  Future<Directory> ensureDirectory(String virtualPath) {
    return Directory(resolve(virtualPath)).create(recursive: true);
  }

  Future<Map<String, dynamic>> listDirectory({
    required String path,
    String search = '',
    String sort = 'name',
    String order = 'asc',
  }) async {
    final virtualPath = normalizeVirtualPath(path);
    final directory = Directory(resolve(virtualPath));
    if (!await directory.exists()) {
      throw const FileSystemException('目录不存在');
    }

    final query = search.trim().toLowerCase();
    final entries = <Map<String, dynamic>>[];
    var skippedEntries = 0;
    try {
      await for (final entity in directory.list(followLinks: false)) {
        try {
          final stat = await entity.stat();
          if (stat.type == FileSystemEntityType.notFound) {
            skippedEntries++;
            continue;
          }
          final name = p.basename(entity.path);
          if (query.isNotEmpty && !name.toLowerCase().contains(query)) continue;
          entries.add(<String, dynamic>{
            'name': name,
            'path': toVirtualPath(entity.path),
            'isDirectory': stat.type == FileSystemEntityType.directory,
            'size': stat.type == FileSystemEntityType.file ? stat.size : 0,
            'modifiedAt': stat.modified.toIso8601String(),
            'isImage': stat.type == FileSystemEntityType.file && _isImage(name),
          });
        } on FileSystemException catch (error, stackTrace) {
          _logFileError(
            operation: '读取目录项',
            path: entity.path,
            error: error,
            stackTrace: stackTrace,
          );
          skippedEntries++;
        } on IOException catch (error, stackTrace) {
          _logFileError(
            operation: '读取目录项',
            path: entity.path,
            error: error,
            stackTrace: stackTrace,
          );
          skippedEntries++;
        } catch (error, stackTrace) {
          _logFileError(
            operation: '解析目录项',
            path: entity.path,
            error: error,
            stackTrace: stackTrace,
          );
          skippedEntries++;
        }
      }
    } on FileSystemException catch (error, stackTrace) {
      _logFileError(
        operation: '枚举目录',
        path: directory.path,
        error: error,
        stackTrace: stackTrace,
      );
      throw FileSystemException(
        '无法读取该目录，请确认已授予“所有文件访问权限”',
        directory.path,
        error.osError,
      );
    } on IOException catch (error, stackTrace) {
      _logFileError(
        operation: '枚举目录',
        path: directory.path,
        error: error,
        stackTrace: stackTrace,
      );
      throw FileSystemException(
        '无法读取该目录，请确认已授予“所有文件访问权限”',
        directory.path,
      );
    } catch (error, stackTrace) {
      _logFileError(
        operation: '枚举目录',
        path: directory.path,
        error: error,
        stackTrace: stackTrace,
      );
      throw FileSystemException(
        '目录内容解析失败，请查看应用日志中的原始错误',
        directory.path,
      );
    }

    int compare(Map<String, dynamic> left, Map<String, dynamic> right) {
      if (left['isDirectory'] != right['isDirectory']) {
        return left['isDirectory'] as bool ? -1 : 1;
      }
      final multiplier = order == 'desc' ? -1 : 1;
      switch (sort) {
        case 'size':
          return multiplier *
              (left['size'] as int).compareTo(right['size'] as int);
        case 'modified':
          return multiplier *
              (left['modifiedAt'] as String)
                  .compareTo(right['modifiedAt'] as String);
        default:
          return multiplier *
              (left['name'] as String)
                  .toLowerCase()
                  .compareTo((right['name'] as String).toLowerCase());
      }
    }

    entries.sort(compare);
    return <String, dynamic>{
      'path': virtualPath,
      'parent': virtualPath == '/' ? null : p.posix.dirname(virtualPath),
      'entries': entries,
      'skippedEntries': skippedEntries,
    };
  }

  Future<String> createDirectory({
    required String parentPath,
    required String name,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty ||
        normalizedName == '.' ||
        normalizedName == '..' ||
        normalizedName.contains('/') ||
        normalizedName.contains('\\') ||
        normalizedName.contains('\u0000')) {
      throw const FormatException('文件夹名称无效');
    }

    final parent = Directory(resolve(parentPath));
    if (!await parent.exists()) {
      throw const FileSystemException('当前目录不存在');
    }
    final directory = Directory(p.join(parent.path, normalizedName));
    if (await directory.exists() || await File(directory.path).exists()) {
      throw const FileSystemException('同名文件或文件夹已存在');
    }
    await directory.create();
    return toVirtualPath(directory.path);
  }

  Future<String> renameEntry({
    required String path,
    required String newName,
  }) async {
    final sourcePath = normalizeVirtualPath(path);
    _ensureMutablePath(sourcePath);
    final normalizedName = _validateEntryName(newName);
    final sourceSystemPath = resolve(sourcePath);
    final type =
        await FileSystemEntity.type(sourceSystemPath, followLinks: false);
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.directory) {
      throw const FileSystemException('文件或文件夹不存在');
    }
    final destinationSystemPath =
        p.join(p.dirname(sourceSystemPath), normalizedName);
    if (p.equals(sourceSystemPath, destinationSystemPath)) return sourcePath;
    if (await File(destinationSystemPath).exists() ||
        await Directory(destinationSystemPath).exists()) {
      throw const FileSystemException('同名文件或文件夹已存在');
    }
    final renamed = type == FileSystemEntityType.directory
        ? await Directory(sourceSystemPath).rename(destinationSystemPath)
        : await File(sourceSystemPath).rename(destinationSystemPath);
    return toVirtualPath(renamed.path);
  }

  Future<String> transferEntry({
    required String sourcePath,
    required String destinationPath,
    required bool move,
  }) async {
    final sourceVirtualPath = normalizeVirtualPath(sourcePath);
    final destinationVirtualPath = normalizeVirtualPath(destinationPath);
    _ensureMutablePath(sourceVirtualPath);
    final sourceSystemPath = resolve(sourceVirtualPath);
    final destinationDirectory = Directory(resolve(destinationVirtualPath));
    if (!await destinationDirectory.exists()) {
      throw const FileSystemException('目标目录不存在');
    }
    final type =
        await FileSystemEntity.type(sourceSystemPath, followLinks: false);
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.directory) {
      throw const FileSystemException('源文件或文件夹不存在');
    }
    if (type == FileSystemEntityType.directory &&
        (p.equals(sourceSystemPath, destinationDirectory.path) ||
            p.isWithin(sourceSystemPath, destinationDirectory.path))) {
      throw const FileSystemException('不能将文件夹复制或移动到其自身内部');
    }

    final targetSystemPath = p.join(
      destinationDirectory.path,
      p.basename(sourceSystemPath),
    );
    if (p.equals(sourceSystemPath, targetSystemPath)) {
      throw const FileSystemException('源位置与目标位置相同');
    }
    if (await File(targetSystemPath).exists() ||
        await Directory(targetSystemPath).exists()) {
      throw const FileSystemException('目标目录中已存在同名项目');
    }

    if (move) {
      try {
        final moved = type == FileSystemEntityType.directory
            ? await Directory(sourceSystemPath).rename(targetSystemPath)
            : await File(sourceSystemPath).rename(targetSystemPath);
        return toVirtualPath(moved.path);
      } on FileSystemException {
        await _copyEntity(sourceSystemPath, targetSystemPath, type);
        try {
          await _deleteSystemEntry(sourceSystemPath, type);
        } catch (_) {
          await _deleteSystemEntry(targetSystemPath, type);
          rethrow;
        }
        return toVirtualPath(targetSystemPath);
      }
    }

    await _copyEntity(sourceSystemPath, targetSystemPath, type);
    return toVirtualPath(targetSystemPath);
  }

  Future<void> deleteEntry(String path) async {
    final virtualPath = normalizeVirtualPath(path);
    _ensureMutablePath(virtualPath);
    final systemPath = resolve(virtualPath);
    final type = await FileSystemEntity.type(systemPath, followLinks: false);
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.directory) {
      throw const FileSystemException('文件或文件夹不存在');
    }
    await _deleteSystemEntry(systemPath, type);
  }

  Future<void> _copyEntity(
    String sourcePath,
    String destinationPath,
    FileSystemEntityType type,
  ) async {
    try {
      if (type == FileSystemEntityType.file) {
        await File(sourcePath).copy(destinationPath);
        return;
      }
      final destination = await Directory(destinationPath).create();
      await for (final entity
          in Directory(sourcePath).list(followLinks: false)) {
        final childType =
            await FileSystemEntity.type(entity.path, followLinks: false);
        if (childType != FileSystemEntityType.file &&
            childType != FileSystemEntityType.directory) {
          continue;
        }
        await _copyEntity(
          entity.path,
          p.join(destination.path, p.basename(entity.path)),
          childType,
        );
      }
    } catch (_) {
      final partialFile = File(destinationPath);
      final partialDirectory = Directory(destinationPath);
      if (await partialFile.exists()) await partialFile.delete();
      if (await partialDirectory.exists()) {
        await partialDirectory.delete(recursive: true);
      }
      rethrow;
    }
  }

  Future<void> _deleteSystemEntry(
    String systemPath,
    FileSystemEntityType type,
  ) {
    if (type == FileSystemEntityType.directory) {
      return Directory(systemPath).delete(recursive: true);
    }
    return File(systemPath).delete();
  }

  String _validateEntryName(String name) {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty ||
        normalizedName == '.' ||
        normalizedName == '..' ||
        normalizedName.contains('/') ||
        normalizedName.contains('\\') ||
        normalizedName.contains('\u0000')) {
      throw const FormatException('名称无效');
    }
    return normalizedName;
  }

  void _ensureMutablePath(String path) {
    if (path == '/') throw const FileSystemException('不能操作共享根目录');
  }

  static bool _isImage(String name) {
    const extensions = <String>{
      '.jpg',
      '.jpeg',
      '.png',
      '.gif',
      '.webp',
      '.bmp'
    };
    return extensions.contains(p.extension(name).toLowerCase());
  }

  static void _logFileError({
    required String operation,
    required String path,
    required Object error,
    required StackTrace stackTrace,
  }) {
    developer.log(
      '$operation失败，path=$path',
      name: 'file_transfer.files',
      level: 1000,
      error: error,
      stackTrace: stackTrace,
    );
  }
}
