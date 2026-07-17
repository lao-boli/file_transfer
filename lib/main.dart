import 'dart:io';

import 'package:file_transfer/models/app_settings.dart';
import 'package:file_transfer/providers/app_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:isar/isar.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final directory = await getApplicationDocumentsDirectory();
  final isar = await Isar.open(<CollectionSchema<dynamic>>[AppSettingsSchema],
      directory: directory.path);
  runApp(
    ProviderScope(
      overrides: <Override>[isarProvider.overrideWithValue(isar)],
      child: const FileTransferApp(),
    ),
  );
}

class FileTransferApp extends HookConsumerWidget {
  const FileTransferApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: '局域网文件站',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF178A61),
          brightness: Brightness.light,
          surface: const Color(0xFFFBFDFB),
        ),
        scaffoldBackgroundColor: const Color(0xFFF4F7F4),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFFF4F7F4),
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
        ),
        dividerTheme: const DividerThemeData(color: Color(0xFFDDE6E0)),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          filled: true,
          fillColor: Colors.white,
        ),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends HookConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(serverControllerProvider);
    final settings = ref.watch(settingsProvider);
    final permissionGranted = useState(!Platform.isAndroid);

    Future<void> refreshPermission() async {
      if (!Platform.isAndroid) return;
      permissionGranted.value =
          await Permission.manageExternalStorage.isGranted ||
              await Permission.storage.isGranted;
    }

    useEffect(() {
      Future<void>(() async {
        await refreshPermission();
        if (permissionGranted.value) {
          await ref.read(serverControllerProvider.notifier).start();
        }
      });
      return null;
    }, const <Object?>[]);

    return Scaffold(
      appBar: AppBar(
        title: const Text('局域网文件站'),
        actions: <Widget>[
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(server.isRunning ? '服务运行中' : '服务已停止'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: <Widget>[
            _ServerPanel(server: server),
            const SizedBox(height: 28),
            if (!permissionGranted.value)
              _PermissionPanel(
                onRequest: () async {
                  await Permission.manageExternalStorage.request();
                  await Permission.storage.request();
                  await refreshPermission();
                },
              ),
            if (!permissionGranted.value) const SizedBox(height: 28),
            settings.when(
              data: (value) => _SettingsPanel(settings: value),
              error: (error, _) => Text('配置加载失败：$error'),
              loading: () => const Center(child: CircularProgressIndicator()),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: server.isBusy
            ? null
            : () async {
                final controller = ref.read(serverControllerProvider.notifier);
                server.isRunning
                    ? await controller.stop()
                    : await controller.start();
              },
        icon: server.isBusy
            ? const SizedBox.square(
                dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(server.isRunning
                ? Icons.stop_rounded
                : Icons.play_arrow_rounded),
        label: Text(server.isRunning ? '停止服务' : '启动服务'),
      ),
    );
  }
}

class _ServerPanel extends HookConsumerWidget {
  const _ServerPanel({required this.server});

  final ServerState server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('浏览器访问地址', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(
          server.isRunning
              ? '电脑与手机连接同一局域网后，在浏览器打开以下地址。'
              : '启动服务后，这里会显示局域网访问地址。',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
        const SizedBox(height: 18),
        if (server.addresses.isEmpty)
          Text(
            '尚无可用地址',
            style: TextStyle(
              fontSize: 20,
              color: Theme.of(context).colorScheme.outline,
            ),
          )
        else
          ...server.addresses.map(
            (address) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SelectableText(
                address,
                style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF137650)),
              ),
            ),
          ),
        if (server.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(server.error!,
                style: const TextStyle(color: Colors.redAccent)),
          ),
        const Divider(height: 40),
      ],
    );
  }
}

class _PermissionPanel extends HookConsumerWidget {
  const _PermissionPanel({required this.onRequest});

  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('需要文件访问权限', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text('允许访问所有文件后，网页才能浏览、上传和下载手机公共存储中的内容。'),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: onRequest,
          icon: const Icon(Icons.folder_open_rounded),
          label: const Text('授予文件权限'),
        ),
        const Divider(height: 40),
      ],
    );
  }
}

class _SettingsPanel extends HookConsumerWidget {
  const _SettingsPanel({required this.settings});

  final AppSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final restoreLastPath = useState(settings.restoreLastPath);
    final portController =
        useTextEditingController(text: settings.port.toString());
    final pathController = useTextEditingController(text: settings.defaultPath);
    final saving = useState(false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('系统配置', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(
          '端口修改后需要重启服务。默认路径使用网页中的虚拟路径，例如 /Download。',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
        const SizedBox(height: 18),
        SegmentedButton<bool>(
          segments: const <ButtonSegment<bool>>[
            ButtonSegment<bool>(
                value: true,
                label: Text('上次停留页面'),
                icon: Icon(Icons.history_rounded)),
            ButtonSegment<bool>(
                value: false,
                label: Text('默认页面'),
                icon: Icon(Icons.home_rounded)),
          ],
          selected: <bool>{restoreLastPath.value},
          onSelectionChanged: (selection) =>
              restoreLastPath.value = selection.first,
        ),
        const SizedBox(height: 16),
        TextField(
          controller: pathController,
          enabled: !restoreLastPath.value,
          decoration: const InputDecoration(
              labelText: '默认打开目录', prefixIcon: Icon(Icons.folder_rounded)),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: portController,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
              labelText: 'HTTP 服务端口', prefixIcon: Icon(Icons.lan_rounded)),
        ),
        const SizedBox(height: 18),
        FilledButton(
          onPressed: saving.value
              ? null
              : () async {
                  final port = int.tryParse(portController.text);
                  if (port == null || port < 1024 || port > 65535) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('端口必须在 1024 到 65535 之间')));
                    return;
                  }
                  saving.value = true;
                  await ref.read(settingsRepositoryProvider).update(
                        port: port,
                        restoreLastPath: restoreLastPath.value,
                        defaultPath: pathController.text.trim().isEmpty
                            ? '/'
                            : pathController.text.trim(),
                      );
                  ref.invalidate(settingsProvider);
                  saving.value = false;
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('配置已保存')));
                  }
                },
          child: Text(saving.value ? '保存中…' : '保存配置'),
        ),
      ],
    );
  }
}
