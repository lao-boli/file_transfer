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

const String defaultLocalHostName = 'fs';

String normalizeLocalHostName(String value) {
  final normalized = value.trim().toLowerCase().replaceFirst(
        RegExp(r'\.local$'),
        '',
      );
  if (!RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(normalized)) {
    throw const FormatException(
      '局域网名称只能包含小写字母、数字和连字符，且不能以连字符开头或结尾',
    );
  }
  return normalized;
}

@collection
class AppSettings {
  Id id = 0;

  int port = 8080;

  String localHostName = defaultLocalHostName;

  bool restoreLastPath = true;

  String defaultPath = '/';

  String lastPath = '/';

  String uploadConflictPolicy = uploadConflictAsk;

  List<String> favoritePaths = <String>['/Download', '/DCIM', '/Pictures'];
}
