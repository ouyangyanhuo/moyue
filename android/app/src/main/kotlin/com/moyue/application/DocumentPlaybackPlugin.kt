package com.moyue.application

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.AudioAttributes
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.ByteArrayDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.FileDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry.SurfaceProducer
import kotlin.math.roundToInt

/** One active document per engine. Session ids fence late commands and callbacks. */
@UnstableApi
class DocumentPlaybackPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var binding: FlutterPlugin.FlutterPluginBinding
    private lateinit var channel: MethodChannel
    private var session: Session? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        this.binding = binding
        channel = MethodChannel(binding.binaryMessenger, "com.moyue.application/media3")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        close()
    }

    private fun close() {
        val old = session
        session = null
        old?.release()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<Number>("id")?.toLong()
        if (id == null) {
            result.error("invalid_session", "Missing playback session", null)
            return
        }
        try {
            if (call.method == "open") {
                close()
                val next = Session(id, binding.applicationContext)
                session = next
                next.start(call)
                result.success(null)
                return
            }
            val current = session
            if (current == null || current.id != id) {
                result.success(null)
                return
            }
            val player = current.player
            when (call.method) {
                "play" -> current.play()
                "pause" -> player.pause()
                "toggle" -> if (player.playWhenReady && player.playbackState != Player.STATE_ENDED) {
                    player.pause()
                } else {
                    current.play()
                }
                "seek" -> player.seekTo(call.argument<Number>("value")!!.toLong().coerceAtLeast(0))
                "rate" -> player.setPlaybackSpeed(call.argument<Number>("value")!!.toFloat())
                "volume" -> player.volume = (call.argument<Number>("value")!!.toFloat() / 100).coerceIn(0f, 1f)
                "dispose" -> close()
                else -> {
                    result.notImplemented()
                    return
                }
            }
            result.success(null)
        } catch (e: Exception) {
            if (session?.id == id) close()
            result.error("playback_failed", e.javaClass.simpleName, null)
        }
    }

    private inner class Session(val id: Long, context: Context) :
        Player.Listener, SurfaceProducer.Callback {
        private val handler = Handler(Looper.getMainLooper())
        private var texture: SurfaceProducer? = null
        private var lastPosition = -1L
        private var lastBuffer = -1L
        private val tick = Runnable { publishProgress() }

        private fun publishProgress() {
            if (session !== this || !player.isPlaying) return
            val position = player.currentPosition.coerceAtLeast(0)
            val buffer = player.bufferedPosition.coerceAtLeast(0)
            if (position != lastPosition || buffer != lastBuffer) {
                lastPosition = position
                lastBuffer = buffer
                channel.invokeMethod("progress", mapOf(
                    "id" to id, "position" to position, "buffer" to buffer,
                ))
            }
            handler.postDelayed(tick, 250)
        }
        val player = ExoPlayer.Builder(context)
            .setLoadControl(DefaultLoadControl.Builder().setTargetBufferBytes(8 * 1024 * 1024).build())
            .setAudioAttributes(AudioAttributes.DEFAULT, true)
            .setHandleAudioBecomingNoisy(true)
            .build()

        fun start(call: MethodCall) {
            val bytes = call.argument<ByteArray>("bytes")
            val uri = Uri.parse(call.argument<String>("uri") ?: "memory://document")
            val item = MediaItem.fromUri(uri)
            // Local references have already passed the document store's path checks.
            // Remote manifests and their segments can only use HTTP(S).
            val source = when {
                bytes != null -> ProgressiveMediaSource.Factory { ByteArrayDataSource(bytes) }
                    .createMediaSource(item)
                uri.scheme == "file" -> ProgressiveMediaSource.Factory(FileDataSource.Factory())
                    .createMediaSource(item)
                uri.scheme == "https" || uri.scheme == "http" ->
                    DefaultMediaSourceFactory(DefaultHttpDataSource.Factory()).createMediaSource(item)
                else -> throw IllegalArgumentException("Unsupported document media")
            }
            if (call.argument<Boolean>("video") == true) {
                val producer = binding.textureRegistry.createSurfaceProducer()
                texture = producer
                producer.setCallback(this)
                producer.setSize(1, 1)
                player.setVideoSurface(producer.surface)
            }
            player.addListener(this)
            player.setMediaSource(source)
            player.prepare()
            play()
        }

        fun play() {
            if (player.playbackState == Player.STATE_ENDED) player.seekToDefaultPosition()
            player.play()
        }

        override fun onSurfaceAvailable() {
            if (session === this) player.setVideoSurface(texture?.surface)
        }

        override fun onSurfaceCleanup() {
            if (session === this) player.clearVideoSurface()
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            val producer = texture ?: return
            if (session !== this || videoSize.width <= 0 || videoSize.height <= 0) return
            producer.setSize(videoSize.width, videoSize.height)
            channel.invokeMethod("video", mapOf(
                "id" to id, "texture" to producer.id(),
                "width" to (videoSize.width * videoSize.pixelWidthHeightRatio).roundToInt(),
                "height" to videoSize.height,
            ))
        }

        override fun onRenderedFirstFrame() {
            if (session === this) channel.invokeMethod("frame", mapOf("id" to id))
        }

        override fun onEvents(player: Player, events: Player.Events) = publish()

        private fun publish() {
            if (session !== this) return
            handler.removeCallbacks(tick)
            val ended = player.playbackState == Player.STATE_ENDED
            val buffering = player.playbackState == Player.STATE_BUFFERING
            lastPosition = player.currentPosition.coerceAtLeast(0)
            lastBuffer = player.bufferedPosition.coerceAtLeast(0)
            channel.invokeMethod("state", mapOf(
                "id" to id,
                "playing" to (player.playWhenReady && !ended && player.playbackSuppressionReason == Player.PLAYBACK_SUPPRESSION_REASON_NONE),
                "completed" to ended, "buffering" to buffering,
                "position" to lastPosition,
                "duration" to player.duration.coerceAtLeast(0),
                "buffer" to lastBuffer,
                "rate" to player.playbackParameters.speed.toDouble(),
            ))
            if (player.isPlaying) handler.postDelayed(tick, 250)
        }

        override fun onPlayerError(error: PlaybackException) {
            if (session === this) channel.invokeMethod("error", mapOf("id" to id, "code" to error.errorCodeName))
        }

        fun release() {
            handler.removeCallbacks(tick)
            player.removeListener(this)
            texture?.setCallback(null)
            try {
                player.release()
            } finally {
                texture?.release()
                texture = null
            }
        }
    }
}
