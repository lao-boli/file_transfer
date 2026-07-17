import 'package:file_transfer/models/app_settings.dart';
import 'package:isar/isar.dart';

class SettingsRepository {
  SettingsRepository(this._isar);

  final Isar _isar;

  Future<AppSettings> load() async {
    final settings = await _isar.appSettings.get(0);
    if (settings != null) {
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
    bool? restoreLastPath,
    String? defaultPath,
    String? lastPath,
    List<String>? favoritePaths,
  }) async {
    final settings = await load();
    if (port != null) settings.port = port;
    if (restoreLastPath != null) settings.restoreLastPath = restoreLastPath;
    if (defaultPath != null) settings.defaultPath = defaultPath;
    if (lastPath != null) settings.lastPath = lastPath;
    if (favoritePaths != null) settings.favoritePaths = favoritePaths;
    await save(settings);
    return settings;
  }
}
