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
}
