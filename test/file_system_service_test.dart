import 'dart:io';

import 'package:file_transfer/services/file_system_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('仅在共享根目录内解析虚拟路径', () async {
    final root = await Directory.systemTemp.createTemp('file-transfer-test');
    addTearDown(() => root.delete(recursive: true));
    final service = FileSystemService(rootPath: root.path);

    expect(service.resolve('/Download'), endsWith('Download'));
    expect(service.normalizeVirtualPath('/Pictures/../Download'), '/Download');
    expect(service.normalizeVirtualPath('/Download/文件闪传'), '/Download/文件闪传');
    expect(
        service.normalizeVirtualPath('/Download/100%文件'), '/Download/100%文件');
    expect(service.toVirtualPath(root.path), '/');

    final createdPath = await service.createDirectory(
      parentPath: '/',
      name: '新文件夹',
    );
    expect(createdPath, '/新文件夹');
    expect(await Directory('${root.path}/新文件夹').exists(), isTrue);
    await expectLater(
      service.createDirectory(parentPath: '/', name: '无效/名称'),
      throwsA(isA<FormatException>()),
    );
  });

  test('支持重命名复制移动和递归删除', () async {
    final root = await Directory.systemTemp.createTemp('file-transfer-actions');
    addTearDown(() => root.delete(recursive: true));
    final service = FileSystemService(rootPath: root.path);

    await Directory('${root.path}/来源/子目录').create(recursive: true);
    await File('${root.path}/来源/子目录/内容.txt').writeAsString('hello');
    await File('${root.path}/单独文件.txt').writeAsString('file');
    await Directory('${root.path}/目标').create();

    final renamed = await service.renameEntry(
      path: '/来源',
      newName: '已重命名',
    );
    expect(renamed, '/已重命名');

    final copied = await service.transferEntry(
      sourcePath: renamed,
      destinationPath: '/目标',
      move: false,
    );
    expect(copied, '/目标/已重命名');
    expect(
      await File('${root.path}/目标/已重命名/子目录/内容.txt').readAsString(),
      'hello',
    );

    final moved = await service.transferEntry(
      sourcePath: '/单独文件.txt',
      destinationPath: '/目标',
      move: true,
    );
    expect(moved, '/目标/单独文件.txt');
    expect(await File('${root.path}/单独文件.txt').exists(), isFalse);

    await expectLater(
      service.transferEntry(
        sourcePath: '/已重命名',
        destinationPath: '/已重命名/子目录',
        move: false,
      ),
      throwsA(isA<FileSystemException>()),
    );

    await service.deleteEntry('/目标/已重命名');
    expect(await Directory('${root.path}/目标/已重命名').exists(), isFalse);
    await expectLater(
      service.deleteEntry('/'),
      throwsA(isA<FileSystemException>()),
    );
  });
}
