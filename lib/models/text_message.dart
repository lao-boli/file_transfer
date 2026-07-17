import 'package:isar/isar.dart';

part 'text_message.g.dart';

@collection
class TextMessage {
  Id id = Isar.autoIncrement;

  late String content;

  late String source;

  late DateTime createdAt;
}
