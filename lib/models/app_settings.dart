import 'package:isar/isar.dart';

part 'app_settings.g.dart';

const String uploadConflictAsk = 'ask';
const String uploadConflictOverwrite = 'overwrite';
const String uploadConflictRename = 'rename';
const String uploadConflictSkip = 'skip';
const Set<String> uploadConflictPolicies = <String>{
  uploadConflictAsk,
  uploadConflictOverwrite,
  uploadConflictRename,
  uploadConflictSkip,
};

@collection
class AppSettings {
  Id id = 0;

  int port = 8080;

  bool restoreLastPath = true;

  String defaultPath = '/';

  String lastPath = '/';

  String uploadConflictPolicy = uploadConflictAsk;

  List<String> favoritePaths = <String>['/Download', '/DCIM', '/Pictures'];
}
