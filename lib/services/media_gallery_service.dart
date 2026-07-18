import 'dart:io';

import 'package:flutter/services.dart';

class MediaGalleryService {
  static const MethodChannel _channel =
      MethodChannel('file_transfer/media_gallery');

  Future<int> getAndroidSdkInt() async {
    if (!Platform.isAndroid) return 0;
    return await _channel.invokeMethod<int>('getAndroidSdkInt') ?? 0;
  }

  Future<List<Map<String, dynamic>>> getAlbums() async {
    if (!Platform.isAndroid) return <Map<String, dynamic>>[];
    final result = await _channel.invokeListMethod<dynamic>('getAlbums');
    return (result ?? <dynamic>[])
        .map((item) => Map<String, dynamic>.from(item as Map<dynamic, dynamic>))
        .toList();
  }

  Future<List<Map<String, dynamic>>> getPhotos([String? albumId]) async {
    if (!Platform.isAndroid) return <Map<String, dynamic>>[];
    final result = await _channel.invokeListMethod<dynamic>(
      'getPhotos',
      <String, dynamic>{'albumId': albumId},
    );
    return (result ?? <dynamic>[])
        .map((item) => Map<String, dynamic>.from(item as Map<dynamic, dynamic>))
        .toList();
  }

  Future<Uint8List> loadThumbnail(int id) async {
    final bytes = await _channel.invokeMethod<Uint8List>(
      'loadThumbnail',
      <String, dynamic>{'id': id},
    );
    if (bytes == null) throw const FileSystemException('无法加载图片缩略图');
    return bytes;
  }

  Future<Uint8List> loadFileThumbnail(String path) async {
    if (!Platform.isAndroid) {
      throw const FileSystemException('当前平台不支持文件缩略图');
    }
    final bytes = await _channel.invokeMethod<Uint8List>(
      'loadFileThumbnail',
      <String, dynamic>{'path': path},
    );
    if (bytes == null) throw const FileSystemException('无法加载文件缩略图');
    return bytes;
  }

  Future<GalleryImage> loadImage(int id) async {
    final result = await _channel.invokeMapMethod<dynamic, dynamic>(
      'loadImage',
      <String, dynamic>{'id': id},
    );
    if (result == null) throw const FileSystemException('无法加载图片');
    return GalleryImage(
      bytes: result['bytes'] as Uint8List,
      mimeType: result['mimeType'] as String? ?? 'image/jpeg',
      name: result['name'] as String? ?? '图片',
    );
  }
}

class GalleryImage {
  const GalleryImage({
    required this.bytes,
    required this.mimeType,
    required this.name,
  });

  final Uint8List bytes;
  final String mimeType;
  final String name;
}
