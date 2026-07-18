import 'dart:io';

import 'package:file_transfer/models/app_settings.dart';
import 'package:file_transfer/models/text_message.dart';
import 'package:file_transfer/peer_transfer_page.dart';
import 'package:file_transfer/providers/app_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:isar/isar.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final directory = await getApplicationDocumentsDirectory();
  final isar = await Isar.open(
    <CollectionSchema<dynamic>>[AppSettingsSchema, TextMessageSchema],
    directory: directory.path,
  );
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
        visualDensity: VisualDensity.compact,
        appBarTheme: const AppBarTheme(
          toolbarHeight: 48,
          backgroundColor: Color(0xFFF4F7F4),
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          titleTextStyle: TextStyle(
            color: Color(0xFF1D2924),
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
        ),
        navigationBarTheme: const NavigationBarThemeData(
          height: 60,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          labelTextStyle: WidgetStatePropertyAll(
            TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600),
          ),
          iconTheme: WidgetStatePropertyAll(IconThemeData(size: 21)),
        ),
        listTileTheme: const ListTileThemeData(
          dense: true,
          minVerticalPadding: 5,
          minLeadingWidth: 34,
        ),
        dividerTheme: const DividerThemeData(color: Color(0xFFDDE6E0)),
        inputDecorationTheme: const InputDecorationTheme(
          isDense: true,
          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 11),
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
    final currentTab = useState(0);
    final peerFullscreen = useState(false);
    final peerFullscreenActive = currentTab.value == 1 && peerFullscreen.value;

    Future<void> refreshPermission() async {
      if (!Platform.isAndroid) return;
      permissionGranted.value =
          await Permission.manageExternalStorage.isGranted ||
              await Permission.storage.isGranted;
    }

    useEffect(() {
      Future<void>(() async {
        await refreshPermission();
        if (Platform.isAndroid) {
          final androidSdkInt =
              await ref.read(mediaGalleryServiceProvider).getAndroidSdkInt();
          if (androidSdkInt >= 33 && await Permission.photos.isDenied) {
            await Permission.photos.request();
          }
        }
        if (permissionGranted.value) {
          await ref.read(peerDownloadServiceProvider).ensureDefaultDirectory();
          await ref.read(serverControllerProvider.notifier).start();
        }
      });
      return null;
    }, const <Object?>[]);

    return Scaffold(
      appBar: peerFullscreenActive
          ? null
          : AppBar(
              title: Text(
                <String>['浏览器访问', '手机互传', '系统配置', '文本消息'][currentTab.value],
              ),
              actions: currentTab.value == 0
                  ? <Widget>[
                      Padding(
                        padding: const EdgeInsets.only(right: 16),
                        child: Center(
                          child: Text(server.isRunning ? '服务运行中' : '服务已停止'),
                        ),
                      ),
                    ]
                  : null,
            ),
      body: SafeArea(
        child: IndexedStack(
          index: currentTab.value,
          children: <Widget>[
            _BrowserAccessTab(
              server: server,
              permissionGranted: permissionGranted.value,
              onRequestPermission: () async {
                await Permission.manageExternalStorage.request();
                await Permission.storage.request();
                await Permission.photos.request();
                await refreshPermission();
              },
            ),
            settings.when(
              data: (value) => PeerTransferPage(
                settings: value,
                isFullscreen: peerFullscreenActive,
                onFullscreenChanged: (value) => peerFullscreen.value = value,
              ),
              error: (error, _) => Center(child: Text('互传配置加载失败：$error')),
              loading: () => const Center(child: CircularProgressIndicator()),
            ),
            settings.when(
              data: (value) => ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: <Widget>[_SettingsPanel(settings: value)],
              ),
              error: (error, _) => Center(child: Text('配置加载失败：$error')),
              loading: () => const Center(child: CircularProgressIndicator()),
            ),
            const _MessagesPanel(),
          ],
        ),
      ),
      bottomNavigationBar: peerFullscreenActive
          ? null
          : NavigationBar(
              selectedIndex: currentTab.value,
              onDestinationSelected: (index) {
                peerFullscreen.value = false;
                currentTab.value = index;
              },
              destinations: const <NavigationDestination>[
                NavigationDestination(
                  icon: Icon(Icons.language_rounded),
                  selectedIcon: Icon(Icons.language),
                  label: '浏览器访问',
                ),
                NavigationDestination(
                  icon: Icon(Icons.swap_horiz_rounded),
                  selectedIcon: Icon(Icons.swap_horizontal_circle_rounded),
                  label: '手机互传',
                ),
                NavigationDestination(
                  icon: Icon(Icons.tune_rounded),
                  selectedIcon: Icon(Icons.tune),
                  label: '系统配置',
                ),
                NavigationDestination(
                  icon: Icon(Icons.chat_bubble_outline_rounded),
                  selectedIcon: Icon(Icons.chat_bubble_rounded),
                  label: '文本消息',
                ),
              ],
            ),
    );
  }
}

class _BrowserAccessTab extends HookConsumerWidget {
  const _BrowserAccessTab({
    required this.server,
    required this.permissionGranted,
    required this.onRequestPermission,
  });

  final ServerState server;
  final bool permissionGranted;
  final VoidCallback onRequestPermission;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: <Widget>[
        _ServerPanel(server: server),
        if (!permissionGranted) ...<Widget>[
          const SizedBox(height: 8),
          _PermissionPanel(onRequest: onRequestPermission),
        ],
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: server.isBusy
              ? null
              : () async {
                  final controller =
                      ref.read(serverControllerProvider.notifier);
                  server.isRunning
                      ? await controller.stop()
                      : await controller.start();
                },
          icon: server.isBusy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  server.isRunning
                      ? Icons.stop_circle_outlined
                      : Icons.play_circle_outline_rounded,
                ),
          label: Text(server.isRunning ? '停止 HTTP 服务' : '启动 HTTP 服务'),
        ),
      ],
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

class _MessagesPanel extends HookConsumerWidget {
  const _MessagesPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final messages = ref.watch(messagesProvider);
    final messageController = useTextEditingController();
    final scrollController = useScrollController();
    final sending = useState(false);
    final messageCount = messages.valueOrNull?.length ?? 0;

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (scrollController.hasClients) {
          scrollController.animateTo(
            scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
        }
      });
      return null;
    }, <Object?>[messageCount]);

    Future<void> sendMessage() async {
      final content = messageController.text.trim();
      if (content.isEmpty || sending.value) return;
      sending.value = true;
      try {
        await ref.read(messageRepositoryProvider).send(
              content: content,
              source: 'app',
            );
        messageController.clear();
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(error.toString())),
          );
        }
      } finally {
        sending.value = false;
      }
    }

    return Column(
      children: <Widget>[
        Expanded(
          child: messages.when(
            data: (items) {
              if (items.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.forum_outlined,
                        size: 50,
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                      const SizedBox(height: 14),
                      Text(
                        '还没有文本消息',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '从手机或网页发送的文本会显示在这里。',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                );
              }
              return ListView.builder(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 20),
                itemCount: items.length,
                itemBuilder: (context, index) =>
                    _MessageBubble(message: items[index]),
              );
            },
            error: (error, _) => Center(child: Text('消息加载失败：$error')),
            loading: () => const Center(child: CircularProgressIndicator()),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border(
              top: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: messageController,
                  minLines: 1,
                  maxLines: 5,
                  textInputAction: TextInputAction.newline,
                  decoration: const InputDecoration(
                    hintText: '输入要发送到网页的文本',
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              IconButton.filled(
                onPressed: sending.value ? null : sendMessage,
                icon: sending.value
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send_rounded),
                tooltip: '发送消息',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MessageBubble extends HookConsumerWidget {
  const _MessageBubble({required this.message});

  final TextMessage message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fromApp = message.source == 'app';
    final selecting = useState(false);
    final links = useMemoized(
      () => _extractMessageLinks(message.content),
      <Object?>[message.content],
    );
    final time = message.createdAt.toLocal();
    final timeLabel =
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    final textSpan = _buildMessageTextSpan(context, message.content, links);

    Future<void> copyText(String text, String message) async {
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
    }

    Future<void> copyLink() async {
      if (links.isEmpty) return;
      if (links.length == 1) {
        await copyText(links.first.value, '链接已复制');
        return;
      }
      final selectedLink = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ListTile(
                title: const Text('选择要复制的链接'),
                subtitle: Text('共 ${links.length} 个链接'),
              ),
              ...links.map(
                (link) => ListTile(
                  leading: const Icon(Icons.link_rounded),
                  title: Text(
                    link.value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.pop(sheetContext, link.value),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
      if (selectedLink != null) {
        await copyText(selectedLink, '链接已复制');
      }
    }

    Future<void> deleteMessage() async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('删除这条消息？'),
          content: Text(
            message.content,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      final deleted =
          await ref.read(messageRepositoryProvider).delete(message.id);
      if (!deleted && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('消息已不存在')),
        );
      }
    }

    Future<void> showActions(LongPressStartDetails details) async {
      final overlay =
          Overlay.of(context).context.findRenderObject()! as RenderBox;
      final action = await showMenu<_MessageAction>(
        context: context,
        position: RelativeRect.fromRect(
          Rect.fromLTWH(
            details.globalPosition.dx,
            details.globalPosition.dy,
            1,
            1,
          ),
          Offset.zero & overlay.size,
        ),
        items: <PopupMenuEntry<_MessageAction>>[
          const PopupMenuItem<_MessageAction>(
            value: _MessageAction.copy,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.copy_rounded),
              title: Text('复制'),
            ),
          ),
          const PopupMenuItem<_MessageAction>(
            value: _MessageAction.select,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.text_fields_rounded),
              title: Text('选择复制'),
            ),
          ),
          PopupMenuItem<_MessageAction>(
            value: _MessageAction.copyLink,
            enabled: links.isNotEmpty,
            child: ListTile(
              enabled: links.isNotEmpty,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.link_rounded),
              title: const Text('复制链接'),
              subtitle: links.isEmpty ? const Text('消息中没有链接') : null,
            ),
          ),
          const PopupMenuDivider(),
          PopupMenuItem<_MessageAction>(
            value: _MessageAction.delete,
            child: ListTile(
              textColor: Theme.of(context).colorScheme.error,
              iconColor: Theme.of(context).colorScheme.error,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('删除消息'),
            ),
          ),
        ],
      );
      switch (action) {
        case _MessageAction.copy:
          await copyText(message.content, '消息已复制');
          break;
        case _MessageAction.select:
          selecting.value = true;
          break;
        case _MessageAction.copyLink:
          await copyLink();
          break;
        case _MessageAction.delete:
          await deleteMessage();
          break;
        case null:
          break;
      }
    }

    final bubble = Container(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.78,
      ),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
      decoration: BoxDecoration(
        color: fromApp
            ? Theme.of(context).colorScheme.primaryContainer
            : Colors.white,
        borderRadius: BorderRadius.circular(15).copyWith(
          bottomRight: fromApp ? const Radius.circular(4) : null,
          bottomLeft: fromApp ? null : const Radius.circular(4),
        ),
        border: fromApp
            ? null
            : Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (selecting.value) ...<Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '长按文字并拖动选择范围',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                        ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '退出选择',
                  onPressed: () => selecting.value = false,
                  icon: const Icon(Icons.close_rounded, size: 17),
                ),
              ],
            ),
            SelectableText.rich(textSpan),
          ] else
            Text.rich(textSpan),
          const SizedBox(height: 5),
          Text(
            '${fromApp ? '手机' : '网页'} · $timeLabel',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ],
      ),
    );

    return Align(
      alignment: fromApp ? Alignment.centerRight : Alignment.centerLeft,
      child: selecting.value
          ? bubble
          : GestureDetector(onLongPressStart: showActions, child: bubble),
    );
  }
}

enum _MessageAction { copy, select, copyLink, delete }

class _MessageLink {
  const _MessageLink({
    required this.start,
    required this.end,
    required this.value,
  });

  final int start;
  final int end;
  final String value;
}

List<_MessageLink> _extractMessageLinks(String text) {
  final expression = RegExp(
    r'(?:(?:https?|ftp)://|www\.)[^\s<>{}\[\]]+',
    caseSensitive: false,
  );
  const trailing = '.,!?;:，。！？；：)）]】';
  return expression
      .allMatches(text)
      .map((match) {
        var end = match.end;
        while (end > match.start && trailing.contains(text[end - 1])) {
          end--;
        }
        return _MessageLink(
          start: match.start,
          end: end,
          value: text.substring(match.start, end),
        );
      })
      .where((link) => link.end > link.start)
      .toList();
}

TextSpan _buildMessageTextSpan(
  BuildContext context,
  String text,
  List<_MessageLink> links,
) {
  final spans = <InlineSpan>[];
  var offset = 0;
  for (final link in links) {
    if (link.start > offset) {
      spans.add(TextSpan(text: text.substring(offset, link.start)));
    }
    spans.add(
      TextSpan(
        text: text.substring(link.start, link.end),
        style: TextStyle(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w600,
          decoration: TextDecoration.underline,
          decorationColor: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
    offset = link.end;
  }
  if (offset < text.length) spans.add(TextSpan(text: text.substring(offset)));
  return TextSpan(
    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: Theme.of(context).colorScheme.onSurface,
        ),
    children: spans,
  );
}

class _SettingsPanel extends HookConsumerWidget {
  const _SettingsPanel({required this.settings});

  final AppSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final restoreLastPath = useState(settings.restoreLastPath);
    final portController =
        useTextEditingController(text: settings.port.toString());
    final localHostNameController =
        useTextEditingController(text: settings.localHostName);
    final pathController = useTextEditingController(text: settings.defaultPath);
    final uploadConflictPolicy = useState(settings.uploadConflictPolicy);
    final receiveDirectory = useState(settings.receiveDirectory);
    final receiveDirectories = useState<List<String>>(
      List<String>.of(settings.receiveDirectories),
    );
    final askReceiveDirectory = useState(settings.askReceiveDirectory);
    final autoExtractZip = useState(settings.autoExtractZip);
    final zipExtractDestination = useState(settings.zipExtractDestination);
    final deleteZipAfterExtract = useState(settings.deleteZipAfterExtract);
    final saving = useState(false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('系统配置', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(
          '端口或局域网访问名称修改后需要重启服务。默认路径使用网页中的虚拟路径，例如 /Download。',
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
        const SizedBox(height: 16),
        TextField(
          controller: localHostNameController,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: '局域网访问名称',
            prefixIcon: Icon(Icons.language_rounded),
            suffixText: '.local',
            helperText: '例如填写 redmi，可通过 redmi.local 访问',
          ),
        ),
        const SizedBox(height: 20),
        Text('上传文件重名时', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: const <(String, String)>[
            (uploadConflictAsk, '每次询问'),
            (uploadConflictOverwrite, '全部覆盖'),
            (uploadConflictRename, '全部自动重命名'),
            (uploadConflictSkip, '全部跳过'),
          ]
              .map(
                (item) => ChoiceChip(
                  label: Text(item.$2),
                  selected: uploadConflictPolicy.value == item.$1,
                  onSelected: (_) => uploadConflictPolicy.value = item.$1,
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 24),
        Text('手机互传接收设置', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(
          '默认接收目录不存在时会自动创建。开启每次选择后，每个接收任务开始前都会询问保存位置。',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: DropdownButtonFormField<String>(
                value: receiveDirectories.value.contains(receiveDirectory.value)
                    ? receiveDirectory.value
                    : null,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: '默认文件接收目录',
                  prefixIcon: Icon(Icons.folder_copy_outlined),
                ),
                items: receiveDirectories.value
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
                  if (path != null) receiveDirectory.value = path;
                },
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: '管理接收目录',
              onPressed: () async {
                await Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => ReceiveDirectoryManagerPage(
                      directories: receiveDirectories.value,
                      currentDirectory: receiveDirectory.value,
                    ),
                  ),
                );
                final updated =
                    await ref.read(settingsRepositoryProvider).load();
                receiveDirectory.value = updated.receiveDirectory;
                receiveDirectories.value =
                    List<String>.of(updated.receiveDirectories);
              },
              icon: const Icon(Icons.tune_rounded),
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('每次接收文件时选择目录'),
          subtitle: const Text('适合按任务分别保存到不同位置'),
          value: askReceiveDirectory.value,
          onChanged: (value) => askReceiveDirectory.value = value,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('接收 ZIP 后自动解压'),
          subtitle: const Text('可选择直接解压到接收目录，或创建压缩包同名目录'),
          value: autoExtractZip.value,
          onChanged: (value) {
            autoExtractZip.value = value;
            if (!value) deleteZipAfterExtract.value = false;
          },
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SegmentedButton<String>(
            segments: const <ButtonSegment<String>>[
              ButtonSegment<String>(
                value: zipExtractCurrentDirectory,
                label: Text('当前目录'),
                icon: Icon(Icons.folder_open_rounded),
              ),
              ButtonSegment<String>(
                value: zipExtractArchiveDirectory,
                label: Text('压缩包名称目录'),
                icon: Icon(Icons.create_new_folder_outlined),
              ),
            ],
            selected: <String>{zipExtractDestination.value},
            onSelectionChanged: autoExtractZip.value
                ? (selection) => zipExtractDestination.value = selection.first
                : null,
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('解压后删除 ZIP'),
          subtitle: const Text('仅在自动解压成功后删除原压缩包'),
          value: deleteZipAfterExtract.value,
          onChanged: autoExtractZip.value
              ? (value) => deleteZipAfterExtract.value = value
              : null,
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
                  late final String localHostName;
                  try {
                    localHostName =
                        normalizeLocalHostName(localHostNameController.text);
                  } on FormatException catch (error) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(error.message)),
                    );
                    return;
                  }
                  saving.value = true;
                  final updated =
                      await ref.read(settingsRepositoryProvider).update(
                            port: port,
                            localHostName: localHostName,
                            restoreLastPath: restoreLastPath.value,
                            defaultPath: pathController.text.trim().isEmpty
                                ? '/'
                                : pathController.text.trim(),
                            uploadConflictPolicy: uploadConflictPolicy.value,
                            receiveDirectory: receiveDirectory.value,
                            receiveDirectories: receiveDirectories.value,
                            askReceiveDirectory: askReceiveDirectory.value,
                            autoExtractZip: autoExtractZip.value,
                            zipExtractDestination: zipExtractDestination.value,
                            deleteZipAfterExtract: deleteZipAfterExtract.value,
                          );
                  settings
                    ..port = updated.port
                    ..localHostName = updated.localHostName
                    ..restoreLastPath = updated.restoreLastPath
                    ..defaultPath = updated.defaultPath
                    ..uploadConflictPolicy = updated.uploadConflictPolicy
                    ..receiveDirectory = updated.receiveDirectory
                    ..receiveDirectories =
                        List<String>.of(updated.receiveDirectories)
                    ..askReceiveDirectory = updated.askReceiveDirectory
                    ..autoExtractZip = updated.autoExtractZip
                    ..zipExtractDestination = updated.zipExtractDestination
                    ..deleteZipAfterExtract = updated.deleteZipAfterExtract;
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
