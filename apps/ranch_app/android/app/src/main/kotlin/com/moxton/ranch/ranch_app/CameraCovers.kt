package com.moxton.ranch.ranch_app

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import android.util.LruCache
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.ByteArrayOutputStream
import java.io.File

// 与 moxtonCamera 一样取第一秒附近的关键帧。按引擎串行解码，缓存不写入相册。
internal fun registerCameraCovers(context: Context, messenger: BinaryMessenger) {
    val cache = object : LruCache<String, ByteArray>(4 * 1024 * 1024) {
        override fun sizeOf(key: String, value: ByteArray) = value.size
    }
    MethodChannel(
        messenger, "moxton.counter/covers", StandardMethodCodec.INSTANCE,
        messenger.makeBackgroundTaskQueue()
    ).setMethodCallHandler { call, result ->
        if (call.method != "frame") {
            result.notImplemented()
            return@setMethodCallHandler
        }
        val bytes = runCatching {
            val file = File(call.arguments as String).canonicalFile
            val root = File(context.filesDir, "counter").canonicalPath
            require(file.path.startsWith("$root/") && file.extension == "mp4" && file.isFile)
            val key = "${file.path}:${file.length()}:${file.lastModified()}"
            cache.get(key) ?: extractCover(file)?.also { cache.put(key, it) }
        }.getOrNull()
        result.success(bytes)
    }
}

private fun extractCover(file: File): ByteArray? {
    val retriever = MediaMetadataRetriever()
    try {
        retriever.setDataSource(file.path)
        val sync = MediaMetadataRetriever.OPTION_CLOSEST_SYNC
        val frame = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            retriever.getScaledFrameAtTime(1_000_000L, sync, 480, 270)
                ?: retriever.getScaledFrameAtTime(0, sync, 480, 270)
        } else {
            retriever.getFrameAtTime(1_000_000L, sync)?.let { bitmap ->
                val scale = minOf(480f / bitmap.width, 270f / bitmap.height, 1f)
                Bitmap.createScaledBitmap(
                    bitmap, (bitmap.width * scale).toInt().coerceAtLeast(1),
                    (bitmap.height * scale).toInt().coerceAtLeast(1), true
                ).also { if (it !== bitmap) bitmap.recycle() }
            }
        } ?: return null
        return try {
            val output = ByteArrayOutputStream()
            if (frame.compress(Bitmap.CompressFormat.JPEG, 82, output)) output.toByteArray() else null
        } finally {
            frame.recycle()
        }
    } finally {
        retriever.release()
    }
}
