import 'dart:developer' as developer;

import 'package:file_transfer/data/settings_repository.dart';
import 'package:file_transfer/data/message_repository.dart';
import 'package:file_transfer/models/app_settings.dart';
import 'package:file_transfer/models/text_message.dart';
import 'package:file_transfer/services/file_system_service.dart';
import 'package:file_transfer/services/http_server_service.dart';
import 'package:file_transfer/services/lan_domain_service.dart';
import 'package:file_transfer/services/media_gallery_service.dart';
import 'package:file_transfer/services/peer_download_service.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:isar/isar.dart';

final isarProvider = Provider<Isar>((ref) => throw UnimplementedError());

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(ref.watch(isarProvider)),
);

final messageRepositoryProvider = Provider<MessageRepository>(
  (ref) => MessageRepository(ref.watch(isarProvider)),
);

final fileSystemServiceProvider = Provider<FileSystemService>(
  (ref) => FileSystemService(),
);

final mediaGalleryServiceProvider = Provider<MediaGalleryService>(
  (ref) => MediaGalleryService(),
);

final peerDownloadServiceProvider = Provider<PeerDownloadService>(
  (ref) => PeerDownloadService(ref.watch(fileSystemServiceProvider)),
);

final lanDomainServiceProvider = Provider<LanDomainService>(
  (ref) => LanDomainService(),
);

final settingsProvider = FutureProvider<AppSettings>(
  (ref) => ref.watch(settingsRepositoryProvider).load(),
);

final messagesProvider = StreamProvider<List<TextMessage>>(
  (ref) => ref.watch(messageRepositoryProvider).watch(),
);

class ServerState {
  const ServerState({
    this.isRunning = false,
    this.isBusy = false,
    this.addresses = const <String>[],
    this.port = 8080,
    this.error,
  });

  final bool isRunning;
  final bool isBusy;
  final List<String> addresses;
  final int port;
  final String? error;

  ServerState copyWith({
    bool? isRunning,
    bool? isBusy,
    List<String>? addresses,
    int? port,
    String? error,
    bool clearError = false,
  }) {
    return ServerState(
      isRunning: isRunning ?? this.isRunning,
      isBusy: isBusy ?? this.isBusy,
      addresses: addresses ?? this.addresses,
      port: port ?? this.port,
      error: clearError ? null : error ?? this.error,
    );
  }
}

final serverControllerProvider =
    StateNotifierProvider<ServerController, ServerState>((ref) {
  final controller = ServerController(
    settingsRepository: ref.watch(settingsRepositoryProvider),
    messageRepository: ref.watch(messageRepositoryProvider),
    fileSystemService: ref.watch(fileSystemServiceProvider),
    mediaGalleryService: ref.watch(mediaGalleryServiceProvider),
    lanDomainService: ref.watch(lanDomainServiceProvider),
  );
  ref.onDispose(controller.dispose);
  return controller;
});

class ServerController extends StateNotifier<ServerState> {
  ServerController({
    required SettingsRepository settingsRepository,
    required MessageRepository messageRepository,
    required FileSystemService fileSystemService,
    required MediaGalleryService mediaGalleryService,
    required LanDomainService lanDomainService,
  })  : _settingsRepository = settingsRepository,
        _messageRepository = messageRepository,
        _fileSystemService = fileSystemService,
        _mediaGalleryService = mediaGalleryService,
        _lanDomainService = lanDomainService,
        super(const ServerState());

  final SettingsRepository _settingsRepository;
  final MessageRepository _messageRepository;
  final FileSystemService _fileSystemService;
  final MediaGalleryService _mediaGalleryService;
  final LanDomainService _lanDomainService;
  HttpServerService? _server;

  Future<void> start() async {
    if (state.isBusy || state.isRunning) return;
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final settings = await _settingsRepository.load();
      final server = HttpServerService(
        settingsRepository: _settingsRepository,
        messageRepository: _messageRepository,
        fileSystemService: _fileSystemService,
        mediaGalleryService: _mediaGalleryService,
      );
      final addresses = await server.start(settings.port);
      String? domainError;
      try {
        await _lanDomainService.start(settings.localHostName);
        addresses.insert(
          0,
          'http://${settings.localHostName}.local:${settings.port}',
        );
      } catch (error) {
        developer.log(
          'HTTP 服务已启动，但局域网域名启动失败',
          name: 'file_transfer.lan_domain',
          error: error,
          level: 1000,
        );
        domainError = '局域网域名启动失败：$error';
      }
      _server = server;
      state = state.copyWith(
        isRunning: true,
        isBusy: false,
        addresses: addresses,
        port: settings.port,
        error: domainError,
        clearError: domainError == null,
      );
    } catch (error) {
      state = state.copyWith(isBusy: false, error: error.toString());
    }
  }

  Future<void> stop() async {
    if (state.isBusy || !state.isRunning) return;
    state = state.copyWith(isBusy: true);
    await _lanDomainService.stop();
    await _server?.stop();
    _server = null;
    state =
        state.copyWith(isRunning: false, isBusy: false, addresses: <String>[]);
  }

  @override
  void dispose() {
    _lanDomainService.stop();
    _server?.stop();
    super.dispose();
  }
}
