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
    expect(service.toVirtualPath(root.path), '/');
  });
}
