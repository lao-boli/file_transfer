import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:file_transfer/models/app_settings.dart';
import 'package:file_transfer/providers/app_providers.dart';
import 'package:file_transfer/services/peer_download_service.dart';
import 'package:file_transfer/theme/app_color_palette.dart';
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
    final selectedAddress = useState<String?>(
      settings.peerAddresses.contains(settings.lastPeerAddress)
          ? settings.lastPeerAddress
          : settings.peerAddresses.firstOrNull,
    );
    final fullscreenRef = useRef(isFullscreen)..value = isFullscreen;
    final controllerRef = useRef<WebViewController?>(null);
    final hasLoadedPage = useState(false);
    final loadingProgress = useState(0);
    final pageError = useState<String?>(null);
    final downloadProgress = useState<PeerDownloadProgress?>(null);
    final downloadQueue = useRef<Future<void>>(Future<void>.value());
    final messageHandler = useRef<void Function(String)?>(null);

    useEffect(() {
      savedAddresses.value = List<String>.of(settings.peerAddresses);
      selectedAddress.value = settings.peerAddresses.contains(
        settings.lastPeerAddress,
      )
          ? settings.lastPeerAddress
          : settings.peerAddresses.firstOrNull;
      return null;
    }, <Object?>[
      settings.peerAddresses.join('\u0000'),
      settings.lastPeerAddress,
    ]);

    final controller = useMemoized(() {
      final value = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..enableZoom(false)
        ..setBackgroundColor(appColorPalette[50])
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
              extractZipToArchiveDirectory:
                  currentSettings.zipExtractDestination ==
                      zipExtractArchiveDirectory,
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

    Future<void> openAddress(String rawAddress) async {
      try {
        final address = normalizePeerAddress(rawAddress);
        selectedAddress.value = address;
        pageError.value = null;
        hasLoadedPage.value = true;
        await controller.loadRequest(Uri.parse(address));
        settingsRef.value.lastPeerAddress = address;
        await ref.read(settingsRepositoryProvider).update(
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

    Future<void> manageAddresses() async {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PeerAddressManagerPage(
            addresses: savedAddresses.value,
            currentAddress: selectedAddress.value,
          ),
        ),
      );
      final updated = await ref.read(settingsRepositoryProvider).load();
      savedAddresses.value = List<String>.of(updated.peerAddresses);
      settingsRef.value.peerAddresses = List<String>.of(updated.peerAddresses);
      settingsRef.value.lastPeerAddress = updated.lastPeerAddress;
      selectedAddress.value = updated.peerAddresses.contains(
        updated.lastPeerAddress,
      )
          ? updated.lastPeerAddress
          : updated.peerAddresses.firstOrNull;
    }

    final progress = downloadProgress.value;
    return Column(
      children: <Widget>[
        if (!isFullscreen)
          Material(
            color: appColorPalette[50],
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: savedAddresses.value.contains(
                        selectedAddress.value,
                      )
                          ? selectedAddress.value
                          : null,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: '选择已保存设备',
                        prefixIcon: Icon(Icons.phone_android_rounded),
                      ),
                      hint: const Text('请先添加对方 IP 或域名'),
                      items: savedAddresses.value
                          .map(
                            (address) => DropdownMenuItem<String>(
                              value: address,
                              child: Text(
                                address.replaceFirst(
                                  RegExp(r'^https?://'),
                                  '',
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (value) => selectedAddress.value = value,
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filled(
                    tooltip: '连接',
                    onPressed: selectedAddress.value == null
                        ? null
                        : () => openAddress(selectedAddress.value!),
                    icon: const Icon(Icons.arrow_forward_rounded),
                  ),
                  IconButton(
                    tooltip: '管理设备地址',
                    onPressed: manageAddresses,
                    icon: const Icon(Icons.settings_ethernet_rounded),
                  ),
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
                          color: appColorPalette[50],
                          child: _ConnectionError(
                            message: pageError.value!,
                            onRetry: selectedAddress.value == null
                                ? null
                                : () => openAddress(selectedAddress.value!),
                          ),
                        ),
                      ),
                    if (!isFullscreen)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Material(
                          color: Theme.of(context)
                              .colorScheme
                              .surface
                              .withValues(alpha: .9),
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

class PeerAddressManagerPage extends HookConsumerWidget {
  const PeerAddressManagerPage({
    required this.addresses,
    required this.currentAddress,
    super.key,
  });

  final List<String> addresses;
  final String? currentAddress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = useState<List<String>>(List<String>.of(addresses));
    final selected = useState<String?>(
      items.value.contains(currentAddress)
          ? currentAddress
          : items.value.firstOrNull,
    );

    Future<void> persist() async {
      await ref.read(settingsRepositoryProvider).update(
            peerAddresses: items.value,
            lastPeerAddress: selected.value ?? '',
          );
    }

    Future<String?> editAddress({String? initialValue}) async {
      try {
        final rawValue = await showDialog<String>(
          context: context,
          builder: (_) => _PeerAddressEditorDialog(
            initialValue: initialValue,
          ),
        );
        if (rawValue == null || rawValue.trim().isEmpty) return null;
        return normalizePeerAddress(rawValue);
      } on FormatException catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(error.message)),
          );
        }
        return null;
      }
    }

    Future<void> addAddress() async {
      final address = await editAddress();
      if (address == null) return;
      if (items.value.contains(address)) {
        selected.value = address;
      } else {
        items.value = <String>[...items.value, address];
        selected.value ??= address;
      }
      await persist();
    }

    Future<void> updateAddress(String oldAddress) async {
      final address = await editAddress(initialValue: oldAddress);
      if (address == null) return;
      final updated = List<String>.of(items.value);
      final index = updated.indexOf(oldAddress);
      if (index >= 0) updated.removeAt(index);
      updated.remove(address);
      if (index >= 0 && index <= updated.length) {
        updated.insert(index, address);
      } else {
        updated.add(address);
      }
      items.value = updated;
      if (selected.value == oldAddress) selected.value = address;
      await persist();
    }

    Future<void> deleteAddress(String address) async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('删除设备地址？'),
          content: Text(address),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      items.value = items.value.where((item) => item != address).toList();
      if (selected.value == address) selected.value = items.value.firstOrNull;
      await persist();
    }

    return Scaffold(
      appBar: AppBar(title: const Text('设备地址管理')),
      body: items.value.isEmpty
          ? const _ManagerEmptyState(
              icon: Icons.devices_other_rounded,
              title: '还没有保存设备',
              description: '添加对方手机的 IP 地址或 .local 域名后，即可在互传页下拉选择。',
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              itemCount: items.value.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final address = items.value[index];
                return ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.phone_android_rounded),
                  ),
                  title: Text(
                    address.replaceFirst(RegExp(r'^https?://'), ''),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: selected.value == address
                      ? const Text('当前选择')
                      : Text(address),
                  onTap: () async {
                    selected.value = address;
                    await persist();
                  },
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      IconButton(
                        tooltip: '编辑',
                        onPressed: () => updateAddress(address),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      IconButton(
                        tooltip: '删除',
                        onPressed: () => deleteAddress(address),
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
                    ],
                  ),
                );
              },
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: addAddress,
        icon: const Icon(Icons.add_rounded),
        label: const Text('添加设备'),
      ),
    );
  }
}

class ReceiveDirectoryManagerPage extends HookConsumerWidget {
  const ReceiveDirectoryManagerPage({
    required this.directories,
    required this.currentDirectory,
    super.key,
  });

  final List<String> directories;
  final String currentDirectory;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = useState<List<String>>(
      directories.isEmpty
          ? <String>[defaultReceiveDirectory]
          : List<String>.of(directories),
    );
    final selected = useState<String>(
      items.value.contains(currentDirectory)
          ? currentDirectory
          : items.value.first,
    );

    Future<void> persist() async {
      await ref.read(settingsRepositoryProvider).update(
            receiveDirectory: selected.value,
            receiveDirectories: items.value,
          );
    }

    Future<void> chooseDirectory({String? oldPath}) async {
      final path = await showReceiveDirectoryPicker(
        context: context,
        ref: ref,
        initialPath: oldPath ?? selected.value,
        quickPaths: items.value,
      );
      if (path == null) return;
      final updated = List<String>.of(items.value);
      if (oldPath == null) {
        if (!updated.contains(path)) updated.add(path);
      } else {
        final index = updated.indexOf(oldPath);
        if (index >= 0) updated.removeAt(index);
        updated.remove(path);
        if (index >= 0 && index <= updated.length) {
          updated.insert(index, path);
        } else {
          updated.add(path);
        }
        if (selected.value == oldPath) selected.value = path;
      }
      items.value = updated;
      await persist();
    }

    Future<void> deleteDirectory(String path) async {
      if (items.value.length == 1) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('删除接收目录？'),
          content: Text(path),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      items.value = items.value.where((item) => item != path).toList();
      if (selected.value == path) selected.value = items.value.first;
      await persist();
    }

    return Scaffold(
      appBar: AppBar(title: const Text('接收目录管理')),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
        itemCount: items.value.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final path = items.value[index];
          return ListTile(
            leading: const CircleAvatar(child: Icon(Icons.folder_rounded)),
            title: Text(
              path == '/' ? '共享存储' : p.posix.basename(path),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              selected.value == path ? '$path · 默认接收目录' : path,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () async {
              selected.value = path;
              await persist();
            },
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                IconButton(
                  tooltip: '重新选择',
                  onPressed: () => chooseDirectory(oldPath: path),
                  icon: const Icon(Icons.drive_file_move_outline),
                ),
                IconButton(
                  tooltip: items.value.length == 1 ? '至少保留一个目录' : '删除',
                  onPressed: items.value.length == 1
                      ? null
                      : () => deleteDirectory(path),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ],
            ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: chooseDirectory,
        icon: const Icon(Icons.create_new_folder_outlined),
        label: const Text('添加目录'),
      ),
    );
  }
}

class _ManagerEmptyState extends HookConsumerWidget {
  const _ManagerEmptyState({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 52, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 14),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              description,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PeerAddressEditorDialog extends HookConsumerWidget {
  const _PeerAddressEditorDialog({this.initialValue});

  final String? initialValue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = useTextEditingController(text: initialValue ?? '');
    return AlertDialog(
      title: Text(initialValue == null ? '添加设备地址' : '编辑设备地址'),
      content: TextField(
        controller: controller,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.done,
        decoration: const InputDecoration(
          labelText: 'IP 地址或域名',
          hintText: '192.168.0.102:8080',
          prefixIcon: Icon(Icons.lan_rounded),
        ),
        onSubmitted: (value) => Navigator.pop(context, value),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _FolderNameDialog extends HookConsumerWidget {
  const _FolderNameDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = useTextEditingController();
    return AlertDialog(
      title: const Text('新建接收文件夹'),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(labelText: '文件夹名称'),
        onSubmitted: (value) => Navigator.pop(context, value),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text),
          child: const Text('创建'),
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
      color: appColorPalette[100],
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
  final VoidCallback? onRetry;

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
      try {
        final name = await showDialog<String>(
          context: context,
          builder: (_) => const _FolderNameDialog(),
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
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: DropdownButtonFormField<String>(
              value: savedPaths.value.contains(currentPath.value)
                  ? currentPath.value
                  : null,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: '快捷选择已保存目录',
                prefixIcon: Icon(Icons.bookmarks_outlined),
              ),
              hint: const Text('当前浏览目录未保存'),
              items: savedPaths.value
                  .map(
                    (path) => DropdownMenuItem<String>(
                      value: path,
                      child: Text(
                        path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (path) {
                if (path != null) currentPath.value = path;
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
