import 'package:file_transfer/models/app_settings.dart';
import 'package:isar/isar.dart';

class SettingsRepository {
  SettingsRepository(this._isar);

  final Isar _isar;

  Future<AppSettings> load() async {
    final settings = await _isar.appSettings.get(0);
    if (settings != null) {
      try {
        settings.localHostName = normalizeLocalHostName(settings.localHostName);
      } on FormatException {
        settings.localHostName = defaultLocalHostName;
        await save(settings);
      }
      if (!uploadConflictPolicies.contains(settings.uploadConflictPolicy)) {
        settings.uploadConflictPolicy = uploadConflictAsk;
        await save(settings);
      }
      settings.peerAddresses = settings.peerAddresses
          .map((value) {
            try {
              return normalizePeerAddress(value);
            } on FormatException {
              return '';
            }
          })
          .where((value) => value.isNotEmpty)
          .toSet()
          .toList();
      if (settings.lastPeerAddress.isNotEmpty) {
        try {
          settings.lastPeerAddress =
              normalizePeerAddress(settings.lastPeerAddress);
        } on FormatException {
          settings.lastPeerAddress = '';
        }
      }
      if (!settings.receiveDirectory.startsWith('/')) {
        settings.receiveDirectory = defaultReceiveDirectory;
      }
      settings.receiveDirectories = settings.receiveDirectories
          .where((value) => value.startsWith('/'))
          .toSet()
          .toList();
      if (!settings.receiveDirectories.contains(settings.receiveDirectory)) {
        settings.receiveDirectories.insert(0, settings.receiveDirectory);
      }
      if (settings.receiveDirectories.isEmpty) {
        settings.receiveDirectories = <String>[defaultReceiveDirectory];
      }
      if (!zipExtractDestinations.contains(settings.zipExtractDestination)) {
        settings.zipExtractDestination = zipExtractArchiveDirectory;
      }
      if (!settings.autoExtractZip) settings.deleteZipAfterExtract = false;
      return settings;
    }
    final initial = AppSettings();
    await save(initial);
    return initial;
  }

  Future<void> save(AppSettings settings) {
    return _isar.writeTxn(() => _isar.appSettings.put(settings));
  }

  Future<AppSettings> update({
    int? port,
    String? localHostName,
    bool? restoreLastPath,
    String? defaultPath,
    String? lastPath,
    String? uploadConflictPolicy,
    List<String>? favoritePaths,
    List<String>? peerAddresses,
    String? lastPeerAddress,
    String? receiveDirectory,
    List<String>? receiveDirectories,
    bool? askReceiveDirectory,
    bool? autoExtractZip,
    String? zipExtractDestination,
    bool? deleteZipAfterExtract,
  }) async {
    final settings = await load();
    if (port != null) settings.port = port;
    if (localHostName != null) {
      settings.localHostName = normalizeLocalHostName(localHostName);
    }
    if (restoreLastPath != null) settings.restoreLastPath = restoreLastPath;
    if (defaultPath != null) settings.defaultPath = defaultPath;
    if (lastPath != null) settings.lastPath = lastPath;
    if (uploadConflictPolicy != null) {
      if (!uploadConflictPolicies.contains(uploadConflictPolicy)) {
        throw ArgumentError.value(
          uploadConflictPolicy,
          'uploadConflictPolicy',
          '无效的文件重名处理方式',
        );
      }
      settings.uploadConflictPolicy = uploadConflictPolicy;
    }
    if (favoritePaths != null) settings.favoritePaths = favoritePaths;
    if (peerAddresses != null) {
      settings.peerAddresses =
          peerAddresses.map(normalizePeerAddress).toSet().toList();
    }
    if (lastPeerAddress != null) {
      settings.lastPeerAddress = lastPeerAddress.trim().isEmpty
          ? ''
          : normalizePeerAddress(lastPeerAddress);
    }
    if (receiveDirectory != null) {
      if (!receiveDirectory.startsWith('/')) {
        throw const FormatException('接收目录必须位于手机共享存储中');
      }
      settings.receiveDirectory = receiveDirectory;
    }
    if (receiveDirectories != null) {
      final normalized = receiveDirectories
          .where((value) => value.startsWith('/'))
          .toSet()
          .toList();
      if (!normalized.contains(settings.receiveDirectory)) {
        normalized.insert(0, settings.receiveDirectory);
      }
      settings.receiveDirectories =
          normalized.isEmpty ? <String>[defaultReceiveDirectory] : normalized;
    }
    if (askReceiveDirectory != null) {
      settings.askReceiveDirectory = askReceiveDirectory;
    }
    if (autoExtractZip != null) settings.autoExtractZip = autoExtractZip;
    if (zipExtractDestination != null) {
      if (!zipExtractDestinations.contains(zipExtractDestination)) {
        throw ArgumentError.value(
          zipExtractDestination,
          'zipExtractDestination',
          '无效的 ZIP 解压目标',
        );
      }
      settings.zipExtractDestination = zipExtractDestination;
    }
    if (deleteZipAfterExtract != null) {
      settings.deleteZipAfterExtract = deleteZipAfterExtract;
    }
    if (!settings.autoExtractZip) settings.deleteZipAfterExtract = false;
    await save(settings);
    return settings;
  }
}
