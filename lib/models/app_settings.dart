import 'package:isar/isar.dart';

part 'app_settings.g.dart';

@collection
class AppSettings {
  Id id = 0;

  int port = 8080;

  bool restoreLastPath = true;

  String defaultPath = '/';

  String lastPath = '/';

  List<String> favoritePaths = <String>['/Download', '/DCIM', '/Pictures'];
}
