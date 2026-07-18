import 'dart:async';

import 'package:file_transfer/models/text_message.dart';
import 'package:isar/isar.dart';

class MessageRepository {
  MessageRepository(this._isar);

  final Isar _isar;

  Future<TextMessage> send({
    required String content,
    required String source,
  }) async {
    final normalizedContent = content.trim();
    if (normalizedContent.isEmpty) {
      throw const FormatException('消息内容不能为空');
    }
    if (normalizedContent.length > 10000) {
      throw const FormatException('消息内容不能超过 10000 个字符');
    }
    final message = TextMessage()
      ..content = normalizedContent
      ..source = source
      ..createdAt = DateTime.now();
    await _isar.writeTxn(() => _isar.textMessages.put(message));
    return message;
  }

  Future<List<TextMessage>> list({int? afterId, int limit = 200}) {
    if (afterId != null) {
      return _isar.textMessages
          .where()
          .idGreaterThan(afterId)
          .limit(limit)
          .findAll();
    }
    return _isar.textMessages
        .where()
        .anyId()
        .sortByCreatedAtDesc()
        .limit(limit)
        .findAll()
        .then(
          (messages) => messages.reversed.toList(),
        );
  }

  Stream<List<TextMessage>> watch() async* {
    yield await list();
    await for (final _ in _isar.textMessages.watchLazy()) {
      yield await list();
    }
  }

  Future<bool> delete(int id) {
    return _isar.writeTxn(() => _isar.textMessages.delete(id));
  }

  Future<List<TextMessage>> waitForChanges({
    required int afterId,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final change = _isar.textMessages.watchLazy().first;
    final existing = await list(afterId: afterId);
    if (existing.isNotEmpty) return list();
    try {
      await change.timeout(timeout);
    } on TimeoutException {
      // 超时后仍返回快照，用于校准删除等状态。
    }
    return list();
  }

  Future<List<TextMessage>> waitForNewMessages({
    required int afterId,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final existing = await list(afterId: afterId);
    if (existing.isNotEmpty) return existing;
    try {
      return await watch()
          .map(
            (messages) =>
                messages.where((message) => message.id > afterId).toList(),
          )
          .firstWhere((messages) => messages.isNotEmpty)
          .timeout(timeout);
    } on TimeoutException {
      return <TextMessage>[];
    }
  }
}
