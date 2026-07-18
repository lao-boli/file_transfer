import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:file_transfer/models/app_settings.dart';
import 'package:file_transfer/providers/app_providers.dart';
import 'package:file_transfer/services/peer_download_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

class PeerTransferPage extends HookConsumerWidget {
  const PeerTransferPage({
    required this.settings,
    required this.isFullscreen,
    required this.onFullscreenChanged,
    super.key,
  });

  final AppSettings settings;
  final bool isFullscreen;
  final ValueChanged<bool> onFullscreenChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsRef = useRef(settings)..value = settings;
    final savedAddresses = useState<List<String>>(
      List<String>.of(settings.peerAddresses),
    );
    final fullscreenRef = useRef(isFullscreen)..value = isFullscreen;
    final controllerRef = useRef<WebViewController?>(null);
    final addressController = useTextEditingController(
      text: settings.lastPeerAddress.isNotEmpty
          ? settings.lastPeerAddress
          : settings.peerAddresses.firstOrNull ?? '',
    );
    final hasLoadedPage = useState(false);
    final loadingProgress = useState(0);
    final pageError = useState<String?>(null);
    final downloadProgress = useState<PeerDownloadProgress?>(null);
    final downloadQueue = useRef<Future<void>>(Future<void>.value());
    final messageHandler = useRef<void Function(String)?>(null);

    useEffect(() {
      savedAddresses.value = List<String>.of(settings.peerAddresses);
      return null;
    }, <Object?>[settings.peerAddresses.join('\u0000')]);

    final controller = useMemoized(() {
      final value = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..enableZoom(false)
        ..setBackgroundColor(const Color(0xFFF8FAF8))
        ..addJavaScriptChannel(
          'FileTransferMobile',
          onMessageReceived: (message) =>
              messageHandler.value?.call(message.message),
        )
        ..setNavigationDelegate(
          NavigationDelegate(
            onProgress: (progress) => loadingProgress.value = progress,
            onPageStarted: (_) {
              pageError.value = null;
              loadingProgress.value = 0;
            },
            onPageFinished: (_) {
              loadingProgress.value = 100;
              controllerRef.value?.runJavaScript(
                _fullscreenScript(fullscreenRef.value),
              );
            },
            onWebResourceError: (error) {
              if (error.isForMainFrame ?? true) {
                pageError.value = error.description;
              }
            },
          ),
        );
      if (value.platform is AndroidWebViewController) {
        final androidController = value.platform as AndroidWebViewController;
        androidController.setUseWideViewPort(true);
        androidController.setOnShowFileSelector((params) async {
          final result = await FilePicker.platform.pickFiles(
            allowMultiple: params.mode == FileSelectorMode.openMultiple,
            type: FileType.any,
          );
          return result?.files
                  .map((file) => file.path)
                  .whereType<String>()
                  .map((path) => Uri.file(path).toString())
                  .toList() ??
              <String>[];
        });
      }
      controllerRef.value = value;
      return value;
    }, const <Object?>[]);

    useEffect(() {
      if (hasLoadedPage.value) {
        controller.runJavaScript(_fullscreenScript(isFullscreen));
      }
      return null;
    }, <Object?>[controller, hasLoadedPage.value, isFullscreen]);

    Future<void> receive(String message) async {
      final payload = jsonDecode(message);
      if (payload is! Map<String, dynamic>) {
        return;
      }
      if (payload['type'] == 'exitFullscreen') {
        onFullscreenChanged(false);
        return;
      }
      if (payload['type'] != 'download') {
        return;
      }
      final request = PeerDownloadRequest.fromJson(payload);
      final currentSettings = settingsRef.value;
      var destinationPath = currentSettings.receiveDirectory;
      if (currentSettings.askReceiveDirectory) {
        final selected = await showReceiveDirectoryPicker(
          context: context,
          ref: ref,
          initialPath: destinationPath,
          quickPaths: currentSettings.receiveDirectories,
          onSavePath: (path) async {
            final paths = <String>{
              ...settingsRef.value.receiveDirectories,
              path,
            }.toList();
            settingsRef.value.receiveDirectories = paths;
            await ref
                .read(settingsRepositoryProvider)
                .update(receiveDirectories: paths);
          },
        );
        if (selected == null) return;
        destinationPath = selected;
      }
      downloadProgress.value = PeerDownloadProgress(
        label: request.label,
        loaded: 0,
        total: 0,
      );
      try {
        final result = await ref.read(peerDownloadServiceProvider).download(
              request: request,
              destinationPath: destinationPath,
              autoExtractZip: currentSettings.autoExtractZip,
              deleteZipAfterExtract: currentSettings.deleteZipAfterExtract,
              onProgress: (progress) => downloadProgress.value = progress,
            );
        if (!context.mounted) return;
        final message = result.extractedPath == null
            ? '文件已接收至 $destinationPath'
            : result.archiveDeleted
                ? 'ZIP 已解压，原压缩包已删除'
                : 'ZIP 已解压至 ${p.basename(result.extractedPath!)}';
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('文件接收失败：$error')),
          );
        }
      } finally {
        downloadProgress.value = null;
      }
    }

    messageHandler.value = (message) {
      downloadQueue.value =
          downloadQueue.value.catchError((_) {}).then((_) => receive(message));
    };

    Future<void> openAddress(String rawAddress, {bool save = false}) async {
      try {
        final address = normalizePeerAddress(rawAddress);
        addressController.text = address;
        pageError.value = null;
        hasLoadedPage.value = true;
        await controller.loadRequest(Uri.parse(address));
        final addresses = save
            ? <String>{...savedAddresses.value, address}.toList()
            : savedAddresses.value;
        savedAddresses.value = List<String>.of(addresses);
        settingsRef.value.peerAddresses = addresses;
        settingsRef.value.lastPeerAddress = address;
        await ref.read(settingsRepositoryProvider).update(
              peerAddresses: addresses,
              lastPeerAddress: address,
            );
      } on FormatException catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(error.message)),
          );
        }
      }
    }

    Future<void> removeAddress(String address) async {
      final addresses =
          savedAddresses.value.where((item) => item != address).toList();
      savedAddresses.value = List<String>.of(addresses);
      settingsRef.value.peerAddresses = addresses;
      await ref
          .read(settingsRepositoryProvider)
          .update(peerAddresses: addresses);
    }

    final progress = downloadProgress.value;
    return Column(
      children: <Widget>[
        if (!isFullscreen)
          Material(
            color: const Color(0xFFF4F7F4),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Column(
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: addressController,
                          autocorrect: false,
                          enableSuggestions: false,
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.go,
                          onSubmitted: openAddress,
                          decoration: const InputDecoration(
                            isDense: true,
                            labelText: '对方手机 IP 或域名',
                            hintText: '192.168.0.102:8080',
                            prefixIcon: Icon(Icons.lan_rounded),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.filled(
                        tooltip: '连接',
                        onPressed: () => openAddress(addressController.text),
                        icon: const Icon(Icons.arrow_forward_rounded),
                      ),
                      IconButton(
                        tooltip: '保存地址',
                        onPressed: () =>
                            openAddress(addressController.text, save: true),
                        icon: const Icon(Icons.bookmark_add_outlined),
                      ),
                    ],
                  ),
                  if (savedAddresses.value.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 34,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: savedAddresses.value.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 6),
                        itemBuilder: (context, index) {
                          final address = savedAddresses.value[index];
                          return InputChip(
                            visualDensity: VisualDensity.compact,
                            avatar: const Icon(
                              Icons.phone_android_rounded,
                              size: 16,
                            ),
                            label: Text(
                              address.replaceFirst(RegExp(r'^https?://'), ''),
                            ),
                            onPressed: () => openAddress(address),
                            onDeleted: () => removeAddress(address),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        if (progress != null)
          _DownloadProgressBar(progress: progress)
        else if (loadingProgress.value > 0 && loadingProgress.value < 100)
          LinearProgressIndicator(value: loadingProgress.value / 100),
        Expanded(
          child: hasLoadedPage.value
              ? Stack(
                  children: <Widget>[
                    WebViewWidget(controller: controller),
                    if (pageError.value != null)
                      Positioned.fill(
                        child: ColoredBox(
                          color: const Color(0xFFF4F7F4),
                          child: _ConnectionError(
                            message: pageError.value!,
                            onRetry: () => openAddress(addressController.text),
                          ),
                        ),
                      ),
                    if (!isFullscreen)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Material(
                          color: Colors.white.withValues(alpha: .9),
                          elevation: 2,
                          shape: const CircleBorder(),
                          child: IconButton(
                            tooltip: '全屏浏览',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => onFullscreenChanged(true),
                            icon: const Icon(
                              Icons.fullscreen_rounded,
                              size: 21,
                            ),
                          ),
                        ),
                      ),
                  ],
                )
              : const _PeerEmptyState(),
        ),
      ],
    );
  }
}

class _DownloadProgressBar extends HookConsumerWidget {
  const _DownloadProgressBar({required this.progress});

  final PeerDownloadProgress progress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ratio = progress.total > 0 ? progress.loaded / progress.total : null;
    return Material(
      color: const Color(0xFFEAF6F0),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 9, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.downloading_rounded, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    progress.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                Text(_formatBytes(progress.loaded)),
              ],
            ),
            const SizedBox(height: 7),
            LinearProgressIndicator(value: ratio),
          ],
        ),
      ),
    );
  }
}

class _PeerEmptyState extends HookConsumerWidget {
  const _PeerEmptyState();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.swap_horizontal_circle_outlined,
              size: 72,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 18),
            Text('连接另一台手机', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              '在上方输入另一台手机显示的 IP 或 .local 地址，即可直接使用同一套文件网页进行互传。',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectionError extends HookConsumerWidget {
  const _ConnectionError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.wifi_off_rounded, size: 54),
            const SizedBox(height: 14),
            Text('无法连接对方手机', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重新连接'),
            ),
          ],
        ),
      ),
    );
  }
}

Future<String?> showReceiveDirectoryPicker({
  required BuildContext context,
  required WidgetRef ref,
  required String initialPath,
  required List<String> quickPaths,
  Future<void> Function(String path)? onSavePath,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: .9,
      child: _ReceiveDirectoryPicker(
        initialPath: initialPath,
        quickPaths: quickPaths,
        onSavePath: onSavePath,
      ),
    ),
  );
}

class _ReceiveDirectoryPicker extends HookConsumerWidget {
  const _ReceiveDirectoryPicker({
    required this.initialPath,
    required this.quickPaths,
    this.onSavePath,
  });

  final String initialPath;
  final List<String> quickPaths;
  final Future<void> Function(String path)? onSavePath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentPath = useState(initialPath);
    final directories = useState<List<Map<String, dynamic>>>(const []);
    final loading = useState(true);
    final error = useState<String?>(null);
    final refreshToken = useState(0);
    final savedPaths = useState<List<String>>(List<String>.of(quickPaths));

    useEffect(() {
      var active = true;
      Future<void>(() async {
        loading.value = true;
        error.value = null;
        try {
          await ref
              .read(fileSystemServiceProvider)
              .ensureDirectory(currentPath.value);
          final result =
              await ref.read(fileSystemServiceProvider).listDirectory(
                    path: currentPath.value,
                    sort: 'name',
                  );
          if (!active) return;
          directories.value = (result['entries'] as List<dynamic>)
              .whereType<Map<String, dynamic>>()
              .where((entry) => entry['isDirectory'] == true)
              .toList();
        } catch (value) {
          if (active) error.value = value.toString();
        } finally {
          if (active) loading.value = false;
        }
      });
      return () => active = false;
    }, <Object?>[currentPath.value, refreshToken.value]);

    Future<void> createFolder() async {
      final controller = TextEditingController();
      try {
        final name = await showDialog<String>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('新建接收文件夹'),
            content: TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(labelText: '文件夹名称'),
              onSubmitted: (value) => Navigator.pop(dialogContext, value),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, controller.text),
                child: const Text('创建'),
              ),
            ],
          ),
        );
        if (name == null || name.trim().isEmpty) return;
        await ref.read(fileSystemServiceProvider).createDirectory(
              parentPath: currentPath.value,
              name: name,
            );
        refreshToken.value++;
      } catch (value) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('创建文件夹失败：$value')),
          );
        }
      } finally {
        controller.dispose();
      }
    }

    Future<void> saveCurrentPath() async {
      if (savedPaths.value.contains(currentPath.value)) return;
      savedPaths.value = <String>[...savedPaths.value, currentPath.value];
      await onSavePath?.call(currentPath.value);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('接收目录已保存为快捷选项')),
        );
      }
    }

    final parent =
        currentPath.value == '/' ? null : p.posix.dirname(currentPath.value);
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 12, 12),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('选择接收目录',
                        style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 3),
                    Text(
                      currentPath.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: savedPaths.value.contains(currentPath.value)
                    ? '已保存为快捷目录'
                    : '保存为快捷目录',
                onPressed: savedPaths.value.contains(currentPath.value)
                    ? null
                    : saveCurrentPath,
                icon: Icon(
                  savedPaths.value.contains(currentPath.value)
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_add_outlined,
                ),
              ),
              IconButton(
                tooltip: '新建文件夹',
                onPressed: createFolder,
                icon: const Icon(Icons.create_new_folder_outlined),
              ),
            ],
          ),
        ),
        if (savedPaths.value.isNotEmpty)
          SizedBox(
            height: 45,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 7),
              scrollDirection: Axis.horizontal,
              itemCount: savedPaths.value.length,
              separatorBuilder: (_, __) => const SizedBox(width: 7),
              itemBuilder: (context, index) {
                final path = savedPaths.value[index];
                return ChoiceChip(
                  avatar: const Icon(Icons.folder_outlined, size: 16),
                  label: Text(
                    path == '/' ? '共享存储' : p.posix.basename(path),
                  ),
                  selected: currentPath.value == path,
                  onSelected: (_) => currentPath.value = path,
                );
              },
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: loading.value
              ? const Center(child: CircularProgressIndicator())
              : error.value != null
                  ? Center(child: Text(error.value!))
                  : ListView(
                      children: <Widget>[
                        if (parent != null)
                          ListTile(
                            leading:
                                const Icon(Icons.drive_folder_upload_outlined),
                            title: const Text('返回上一级'),
                            onTap: () => currentPath.value = parent,
                          ),
                        ...directories.value.map(
                          (entry) => ListTile(
                            leading: const Icon(Icons.folder_rounded),
                            title: Text(entry['name'] as String),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () =>
                                currentPath.value = entry['path'] as String,
                          ),
                        ),
                      ],
                    ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => Navigator.pop(context, currentPath.value),
              icon: const Icon(Icons.folder_open_rounded),
              label: const Text('使用当前目录'),
            ),
          ),
        ),
      ],
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
}

String _fullscreenScript(bool enabled) {
  return "document.body.classList.toggle('app-fullscreen', $enabled);";
}
