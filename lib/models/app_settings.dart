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

const String zipExtractCurrentDirectory = 'current';
const String zipExtractArchiveDirectory = 'archive';
const Set<String> zipExtractDestinations = <String>{
  zipExtractCurrentDirectory,
  zipExtractArchiveDirectory,
};

const String defaultLocalHostName = 'fs';
const String defaultReceiveDirectory = '/Download/FileTransfer';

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

String normalizePeerAddress(String value) {
  var normalized = value.trim();
  if (normalized.isEmpty) throw const FormatException('请输入对方手机的 IP 或域名');
  if (!normalized.contains('://')) normalized = 'http://$normalized';
  final uri = Uri.tryParse(normalized);
  if (uri == null ||
      uri.host.isEmpty ||
      !<String>{'http', 'https'}.contains(uri.scheme)) {
    throw const FormatException('请输入有效的 HTTP 地址');
  }
  final port = uri.hasPort ? uri.port : 8080;
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: port,
  ).toString().replaceFirst(RegExp(r'/$'), '');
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

  List<String> peerAddresses = <String>[];

  String lastPeerAddress = '';

  String receiveDirectory = defaultReceiveDirectory;

  List<String> receiveDirectories = <String>[defaultReceiveDirectory];

  bool askReceiveDirectory = false;

  bool autoExtractZip = false;

  String zipExtractDestination = zipExtractArchiveDirectory;

  bool deleteZipAfterExtract = false;
}
