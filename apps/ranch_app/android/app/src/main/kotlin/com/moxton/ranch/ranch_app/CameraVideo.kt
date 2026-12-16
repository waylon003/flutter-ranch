package com.moxton.ranch.ranch_app

import android.content.Context
import android.net.Uri
import android.view.View
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.videolan.libvlc.LibVLC
import org.videolan.libvlc.Media
import org.videolan.libvlc.MediaPlayer
import org.videolan.libvlc.util.VLCVideoLayout
import java.io.File

class CameraVideoFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        CameraVideo(context, viewId, messenger, args as Map<*, *>)
}

private class CameraVideo(context: Context, id: Int, messenger: BinaryMessenger, args: Map<*, *>) : PlatformView {
    private val layout = VLCVideoLayout(context)
    private val channel = MethodChannel(messenger, "moxton.counter/player/$id")
    private val vlc = LibVLC(context.applicationContext, arrayListOf("--network-caching=120", "--clock-jitter=0", "--drop-late-frames", "--skip-frames"))
    private val player = MediaPlayer(vlc)
    private var temp: File? = null
    private var disposed = false

    init {
        player.setEventListener { event ->
            val state = when (event.type) {
                MediaPlayer.Event.Vout -> if (event.voutCount > 0) "playing" else null
                MediaPlayer.Event.EncounteredError -> "error"
                MediaPlayer.Event.EndReached -> "ended"
                else -> null
            }
            if (state != null) layout.post { if (!disposed) channel.invokeMethod("state", state) }
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pause" -> player.pause()
                "play" -> player.play()
                "position" -> {
                    result.success(listOf(player.time.coerceAtLeast(0L), player.length.coerceAtLeast(0L)))
                    return@setMethodCallHandler
                }
                "seek" -> if (args["path"] != null && player.isSeekable) {
                    player.time = (call.arguments as Number).toLong().coerceIn(0L, player.length.coerceAtLeast(0L))
                }
                "start" -> {
                    try {
                        val sdp = args["sdp"] as? String
                        val source = if (sdp != null) {
                            File.createTempFile("counter-", ".sdp", context.cacheDir).also {
                                temp = it
                                it.writeText(sdp)
                            }
                        } else {
                            File(args["path"] as String).canonicalFile.also {
                                require(it.path.startsWith(context.dataDir.canonicalPath + "/") && it.extension == "mp4")
                            }
                        }
                        player.attachViews(layout, null, false, true)
                        val media = Media(vlc, Uri.fromFile(source))
                        media.setHWDecoderEnabled(true, false)
                        player.media = media
                        media.release()
                        player.play()
                    } catch (_: Exception) {
                        result.error("PLAYER_FAILED", null, null)
                        return@setMethodCallHandler
                    }
                }
                else -> { result.notImplemented(); return@setMethodCallHandler }
            }
            result.success(null)
        }
    }
    override fun getView(): View = layout
    override fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        player.setEventListener(null)
        player.stop()
        player.detachViews()
        player.release()
        vlc.release()
        temp?.delete()
    }
}
