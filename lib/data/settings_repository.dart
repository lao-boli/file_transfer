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
    await save(settings);
    return settings;
  }
}
