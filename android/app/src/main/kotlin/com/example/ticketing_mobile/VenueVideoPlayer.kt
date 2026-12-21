package com.example.ticketing_mobile

import android.media.MediaPlayer
import android.os.Handler
import android.os.Looper
import android.view.Surface
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.net.URI

/** One video per engine. Flutter owns the controls and only sends a URL resolved against its API. */
class VenueVideoPlayer(engine: FlutterEngine) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "ticketing/venue_video")
    private val renderer = engine.renderer
    private val handler = Handler(Looper.getMainLooper())
    private val timeout = Runnable { release("Video preparation timed out.") }
    private var pending: MethodChannel.Result? = null
    private var texture: TextureRegistry.SurfaceTextureEntry? = null
    private var surface: Surface? = null
    private var player: MediaPlayer? = null
    private var completed = false

    init {
        channel.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
        if (call.method == "open") {
            val url = args["url"]
            if (url is String && isUpload(url)) open(url, result)
            else result.error("invalid_source", "Invalid venue video.", null)
            return
        }
        val id = (args["textureId"] as? Number)?.toLong()
        if (call.method == "dispose") {
            // A route can close while prepareAsync is still waiting for a texture ID.
            if (id == texture?.id() || (id == null && pending != null)) release()
            result.success(null)
            return
        }
        val current = player
        if (current == null || pending != null || id == null || id != texture?.id()) {
            result.error("video_closed", "Venue video is no longer active.", null)
            return
        }
        try {
            when (call.method) {
                "play" -> {
                    completed = false
                    current.start()
                }
                "pause" -> if (current.isPlaying) current.pause()
                "seek" -> {
                    val ms = (args["positionMs"] as? Number)?.toLong()
                        ?: return result.error("invalid_seek", "Missing video position.", null)
                    completed = false
                    current.seekTo(ms.coerceIn(0L, current.duration.toLong()).toInt())
                }
                "position" -> return result.success(mapOf(
                    "positionMs" to if (completed) current.duration else current.currentPosition,
                    "playing" to current.isPlaying,
                    "completed" to completed
                ))
                else -> return result.notImplemented()
            }
            result.success(null)
        } catch (_: IllegalStateException) {
            release()
            result.error("video_error", "Could not play venue video.", null)
        }
    }

    private fun isUpload(raw: String): Boolean {
        val uri = runCatching { URI(raw) }.getOrNull() ?: return false
        val local = uri.scheme == "http" && uri.host in listOf("127.0.0.1", "localhost")
        return (uri.scheme == "https" || local) && uri.host != null &&
            (uri.port == -1 || uri.port in 1..65535) && uri.rawUserInfo == null &&
            uri.rawQuery == null && uri.rawFragment == null &&
            uri.rawPath.matches(Regex("/uploads/[0-9a-fA-F]{32}\\.mp4"))
    }

    private fun open(url: String, result: MethodChannel.Result) {
        release()
        pending = result
        try {
            val entry = renderer.createSurfaceTexture()
            texture = entry
            val video = MediaPlayer()
            player = video
            surface = Surface(entry.surfaceTexture())
            video.setSurface(surface)
            video.setOnErrorListener { source, _, _ ->
                if (player === source) release("Could not play venue video.")
                true
            }
            video.setOnCompletionListener { if (player === it) completed = true }
            video.setOnPreparedListener { source ->
                if (player !== source || pending == null) return@setOnPreparedListener
                handler.removeCallbacks(timeout)
                val width = source.videoWidth
                val height = source.videoHeight
                val duration = source.duration
                if (width <= 0 || height <= 0 || duration <= 0) {
                    release("Invalid venue video.")
                    return@setOnPreparedListener
                }
                entry.surfaceTexture().setDefaultBufferSize(width, height)
                pending = null
                result.success(mapOf(
                    "textureId" to entry.id(), "width" to width, "height" to height,
                    "durationMs" to duration
                ))
            }
            video.setDataSource(url)
            handler.postDelayed(timeout, 20_000)
            video.prepareAsync()
        } catch (_: Exception) {
            release("Could not open venue video.")
        }
    }

    fun pause() {
        val current = player ?: return
        if (pending != null) return
        try {
            if (current.isPlaying) current.pause()
        } catch (_: IllegalStateException) {
            release()
        }
    }

    private fun release(message: String = "Video closed.") {
        handler.removeCallbacks(timeout)
        val previous = player
        player = null
        previous?.release()
        surface?.release()
        surface = null
        texture?.release()
        texture = null
        completed = false
        val waiting = pending
        pending = null
        waiting?.error("video_error", message, null)
    }

    fun close() {
        channel.setMethodCallHandler(null)
        release()
    }
}
