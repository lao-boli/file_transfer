package org.ynbw.file_transfer

import android.content.ContentUris
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.ThumbnailUtils
import android.os.Build
import android.provider.MediaStore
import android.util.Size
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "file_transfer/media_gallery"
    private val lanDomainChannelName = "file_transfer/lan_domain"
    private val thumbnailExecutor = Executors.newFixedThreadPool(2)
    private val mdnsHostResponder by lazy { MdnsHostResponder(this) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "getAndroidSdkInt" -> result.success(Build.VERSION.SDK_INT)
                        "getAlbums" -> result.success(getAlbums())
                        "getPhotos" -> result.success(getPhotos(call.argument<String>("albumId")))
                        "loadThumbnail" -> result.success(
                            loadThumbnail(call.argument<Number>("id")?.toLong()),
                        )
                        "loadFileThumbnail" -> {
                            val path = call.argument<String>("path")
                                ?: throw IllegalArgumentException("缺少文件路径")
                            thumbnailExecutor.execute {
                                try {
                                    val bytes = loadFileThumbnail(path)
                                    runOnUiThread { result.success(bytes) }
                                } catch (error: Exception) {
                                    runOnUiThread {
                                        result.error(
                                            "FILE_THUMBNAIL_ERROR",
                                            error.message,
                                            error.stackTraceToString(),
                                        )
                                    }
                                }
                            }
                        }
                        "loadImage" -> result.success(
                            loadImage(call.argument<Number>("id")?.toLong()),
                        )
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("MEDIA_GALLERY_ERROR", error.message, error.stackTraceToString())
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, lanDomainChannelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "start" -> {
                            val hostName = call.argument<String>("hostName")
                                ?: throw IllegalArgumentException("缺少局域网名称")
                            result.success(mdnsHostResponder.start(hostName))
                        }
                        "stop" -> {
                            mdnsHostResponder.stop()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    Log.e("file_transfer.mdns", "MethodChannel request failed: ${call.method}", error)
                    result.error("LAN_DOMAIN_ERROR", error.message, error.stackTraceToString())
                }
            }
    }

    override fun onDestroy() {
        mdnsHostResponder.stop()
        thumbnailExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun getAlbums(): List<Map<String, Any?>> {
        val projection = arrayOf(
            MediaStore.Images.Media._ID,
            MediaStore.Images.Media.BUCKET_ID,
            MediaStore.Images.Media.BUCKET_DISPLAY_NAME,
            MediaStore.Images.Media.DATE_MODIFIED,
        )
        val albums = linkedMapOf<String, MutableMap<String, Any?>>()
        contentResolver.query(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            projection,
            null,
            null,
            "${MediaStore.Images.Media.DATE_MODIFIED} DESC",
        )?.use { cursor ->
            val idColumn = cursor.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
            val bucketIdColumn = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.BUCKET_ID)
            val bucketNameColumn = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.BUCKET_DISPLAY_NAME)
            val modifiedColumn = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_MODIFIED)
            while (cursor.moveToNext()) {
                val bucketId = cursor.getString(bucketIdColumn) ?: "unknown"
                val album = albums.getOrPut(bucketId) {
                    mutableMapOf(
                        "id" to bucketId,
                        "name" to (cursor.getString(bucketNameColumn) ?: "其他"),
                        "coverId" to cursor.getLong(idColumn),
                        "count" to 0,
                        "modifiedAt" to cursor.getLong(modifiedColumn) * 1000,
                    )
                }
                album["count"] = (album["count"] as Int) + 1
            }
        }
        return albums.values.toList()
    }

    private fun getPhotos(albumId: String?): List<Map<String, Any?>> {
        val projection = arrayOf(
            MediaStore.Images.Media._ID,
            MediaStore.Images.Media.DISPLAY_NAME,
            MediaStore.Images.Media.MIME_TYPE,
            MediaStore.Images.Media.SIZE,
            MediaStore.Images.Media.WIDTH,
            MediaStore.Images.Media.HEIGHT,
            MediaStore.Images.Media.DATE_TAKEN,
            MediaStore.Images.Media.DATE_MODIFIED,
        )
        val photos = mutableListOf<Map<String, Any?>>()
        val selection = if (albumId.isNullOrBlank()) {
            null
        } else {
            "${MediaStore.Images.Media.BUCKET_ID} = ?"
        }
        val selectionArgs = if (albumId.isNullOrBlank()) null else arrayOf(albumId)
        contentResolver.query(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            projection,
            selection,
            selectionArgs,
            "${MediaStore.Images.Media.DATE_TAKEN} DESC, ${MediaStore.Images.Media.DATE_MODIFIED} DESC",
        )?.use { cursor ->
            val idColumn = cursor.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
            val nameColumn = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DISPLAY_NAME)
            val mimeColumn = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.MIME_TYPE)
            val sizeColumn = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.SIZE)
            val widthColumn = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.WIDTH)
            val heightColumn = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.HEIGHT)
            val takenColumn = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_TAKEN)
            val modifiedColumn = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_MODIFIED)
            while (cursor.moveToNext()) {
                val takenAt = cursor.getLong(takenColumn)
                val displayDate = if (takenAt > 0) {
                    takenAt
                } else {
                    cursor.getLong(modifiedColumn) * 1000
                }
                photos.add(
                    mapOf(
                        "id" to cursor.getLong(idColumn),
                        "name" to (cursor.getString(nameColumn) ?: "图片"),
                        "mimeType" to (cursor.getString(mimeColumn) ?: "image/jpeg"),
                        "size" to cursor.getLong(sizeColumn),
                        "width" to cursor.getInt(widthColumn),
                        "height" to cursor.getInt(heightColumn),
                        "modifiedAt" to displayDate,
                    ),
                )
            }
        }
        return photos
    }

    private fun loadThumbnail(id: Long?): ByteArray {
        require(id != null) { "缺少图片 ID" }
        val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
        val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            contentResolver.loadThumbnail(uri, Size(480, 480), null)
        } else {
            @Suppress("DEPRECATION")
            MediaStore.Images.Thumbnails.getThumbnail(
                contentResolver,
                id,
                MediaStore.Images.Thumbnails.MINI_KIND,
                null,
            )
        }
        return ByteArrayOutputStream().use { output ->
            bitmap.compress(Bitmap.CompressFormat.JPEG, 82, output)
            output.toByteArray()
        }
    }

    private fun loadFileThumbnail(path: String): ByteArray {
        val file = File(path)
        require(file.isFile) { "图片文件不存在" }
        val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ThumbnailUtils.createImageThumbnail(file, Size(480, 360), null)
        } else {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            require(bounds.outWidth > 0 && bounds.outHeight > 0) { "无法解析图片" }
            var sampleSize = 1
            while (bounds.outWidth / sampleSize > 960 || bounds.outHeight / sampleSize > 720) {
                sampleSize *= 2
            }
            val options = BitmapFactory.Options().apply {
                inSampleSize = sampleSize
                inPreferredConfig = Bitmap.Config.RGB_565
            }
            BitmapFactory.decodeFile(path, options)
                ?: throw IllegalStateException("无法生成图片缩略图")
        }
        return ByteArrayOutputStream().use { output ->
            bitmap.compress(Bitmap.CompressFormat.JPEG, 78, output)
            bitmap.recycle()
            output.toByteArray()
        }
    }

    private fun loadImage(id: Long?): Map<String, Any?> {
        require(id != null) { "缺少图片 ID" }
        val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
        var mimeType = contentResolver.getType(uri) ?: "image/jpeg"
        var name = "图片"
        contentResolver.query(
            uri,
            arrayOf(MediaStore.Images.Media.DISPLAY_NAME, MediaStore.Images.Media.MIME_TYPE),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                name = cursor.getString(0) ?: name
                mimeType = cursor.getString(1) ?: mimeType
            }
        }
        val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
            ?: throw IllegalStateException("无法读取图片")
        return mapOf("bytes" to bytes, "mimeType" to mimeType, "name" to name)
    }
}
