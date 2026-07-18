import 'dart:io';
import 'dart:developer' as developer;

import 'package:flutter/services.dart';

class LanDomainService {
  static const MethodChannel _channel =
      MethodChannel('file_transfer/lan_domain');

  Future<void> start(String hostName) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'start',
        <String, dynamic>{'hostName': hostName},
      );
    } catch (error, stackTrace) {
      developer.log(
        '启动局域网域名 $hostName.local 失败',
        name: 'file_transfer.lan_domain',
        error: error,
        stackTrace: stackTrace,
        level: 1000,
      );
      rethrow;
    }
  }

  Future<void> stop() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (error, stackTrace) {
      developer.log(
        '停止局域网域名失败',
        name: 'file_transfer.lan_domain',
        error: error,
        stackTrace: stackTrace,
        level: 900,
      );
      rethrow;
    }
  }
}
