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
    final raw = Uri.decodeComponent(value ?? '/').replaceAll('\\', '/');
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
    await for (final entity in directory.list(followLinks: false)) {
      final stat = await entity.stat();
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
    };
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
}
