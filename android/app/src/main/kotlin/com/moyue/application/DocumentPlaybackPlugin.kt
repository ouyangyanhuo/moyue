package com.moyue.application

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaDataSource
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.content.ContextCompat
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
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
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry.SurfaceProducer
import kotlin.math.roundToInt

/**
 * One active document media session per engine.
 * Audio uses [DocumentPlaybackService] (MediaSessionService) for background playback,
 * lock-screen controls, and Android OEM media islands.
 * Session ids fence late commands and callbacks.
 */
@UnstableApi
class DocumentPlaybackPlugin :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler {

    companion object {
        private const val REQ_POST_NOTIFICATIONS = 4107
    }

    private data class PendingOpen(
        val id: Long,
        val call: MethodCall,
        val result: MethodChannel.Result,
    )

    private lateinit var binding: FlutterPlugin.FlutterPluginBinding
    private lateinit var channel: MethodChannel
    private val mainHandler = Handler(Looper.getMainLooper())
    private val thumbnailExecutor = Executors.newFixedThreadPool(2)
    private var activity: Activity? = null
    private var askedNotificationPermission = false

    private var session: Session? = null
    private var boundService: DocumentPlaybackService? = null
    private var serviceBound = false
    private var pendingOpen: PendingOpen? = null

    private val serviceConnection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
            val service = (binder as? DocumentPlaybackService.LocalBinder)?.service ?: return
            boundService = service
            val pending = pendingOpen ?: return
            pendingOpen = null
            startOnService(service, pending.id, pending.call, pending.result)
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            boundService = null
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        this.binding = binding
        channel = MethodChannel(binding.binaryMessenger, "com.moyue.application/media3")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        thumbnailExecutor.shutdownNow()
        close()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    private fun maybeRequestNotificationPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || askedNotificationPermission) {
            return
        }
        val currentActivity = activity ?: return
        if (ContextCompat.checkSelfPermission(
                currentActivity,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        askedNotificationPermission = true
        runCatching {
            currentActivity.requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQ_POST_NOTIFICATIONS,
            )
        }
    }

    private fun cancelPendingOpen() {
        val pending = pendingOpen ?: return
        pendingOpen = null
        pending.result.success(null)
    }

    private fun unbindPlaybackService() {
        if (serviceBound) {
            serviceBound = false
            runCatching { binding.applicationContext.unbindService(serviceConnection) }
        }
        boundService = null
    }

    private fun close(keepServiceBound: Boolean = false) {
        cancelPendingOpen()
        val old = session
        session = null
        old?.release()
        if (!keepServiceBound) {
            unbindPlaybackService()
        }
    }

    private fun startOnService(
        service: DocumentPlaybackService,
        id: Long,
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        try {
            val next = Session(
                id = id,
                context = binding.applicationContext,
                player = service.player,
                ownsPlayer = false,
                service = service,
            )
            session = next
            next.start(call, artworkBytes = service.defaultArtworkBytes())
            result.success(null)
        } catch (e: Exception) {
            if (session?.id == id) close()
            result.error("playback_failed", e.javaClass.simpleName, null)
        }
    }

    private fun extractVideoThumbnail(
        uriString: String?,
        bytes: ByteArray?,
        result: MethodChannel.Result,
    ) {
        thumbnailExecutor.execute {
            val encoded = runCatching {
                val retriever = MediaMetadataRetriever()
                try {
                    when {
                        bytes != null && bytes.isNotEmpty() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M -> {
                            retriever.setDataSource(object : MediaDataSource() {
                                override fun getSize(): Long = bytes.size.toLong()
                                override fun readAt(
                                    position: Long,
                                    buffer: ByteArray,
                                    offset: Int,
                                    size: Int,
                                ): Int {
                                    if (position >= bytes.size) return -1
                                    val available = (bytes.size - position.toInt()).coerceAtMost(size)
                                    System.arraycopy(bytes, position.toInt(), buffer, offset, available)
                                    return available
                                }

                                override fun close() {}
                            })
                        }
                        !uriString.isNullOrBlank() -> {
                            val uri = Uri.parse(uriString)
                            when (uri.scheme) {
                                "file" -> {
                                    val path = uri.path ?: return@runCatching null
                                    retriever.setDataSource(path)
                                }
                                "http", "https" -> retriever.setDataSource(uriString, emptyMap())
                                else -> return@runCatching null
                            }
                        }
                        else -> return@runCatching null
                    }

                    val embedded = retriever.embeddedPicture
                    if (embedded != null && embedded.isNotEmpty()) {
                        return@runCatching embedded
                    }

                    val frame: Bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                        retriever.getScaledFrameAtTime(
                            -1L,
                            MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                            960,
                            540,
                        ) ?: retriever.getScaledFrameAtTime(
                            0L,
                            MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                            960,
                            540,
                        )
                    } else {
                        retriever.getFrameAtTime(-1L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                            ?: retriever.getFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    } ?: return@runCatching null

                    try {
                        val out = ByteArrayOutputStream()
                        frame.compress(Bitmap.CompressFormat.JPEG, 82, out)
                        out.toByteArray()
                    } finally {
                        frame.recycle()
                    }
                } finally {
                    runCatching { retriever.release() }
                }
            }.getOrNull()
            mainHandler.post { result.success(encoded) }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "thumbnail") {
            extractVideoThumbnail(
                uriString = call.argument<String>("uri"),
                bytes = call.argument<ByteArray>("bytes"),
                result = result,
            )
            return
        }
        val id = call.argument<Number>("id")?.toLong()
        if (id == null) {
            result.error("invalid_session", "Missing playback session", null)
            return
        }
        try {
            if (call.method == "open") {
                maybeRequestNotificationPermission()
                close(keepServiceBound = serviceBound)
                val service = boundService
                if (service != null) {
                    startOnService(service, id, call, result)
                } else {
                    pendingOpen = PendingOpen(id, call, result)
                    if (!serviceBound) {
                        val intent = Intent(
                            binding.applicationContext,
                            DocumentPlaybackService::class.java,
                        ).setAction(DocumentPlaybackService.ACTION_LOCAL_CONTROL)
                        serviceBound = binding.applicationContext.bindService(
                            intent,
                            serviceConnection,
                            Context.BIND_AUTO_CREATE,
                        )
                        if (!serviceBound) {
                            pendingOpen = null
                            // Fallback to local ExoPlayer if service binding is unavailable.
                            val fallback = createLocalSession(id)
                            session = fallback
                            fallback.start(call, artworkBytes = null)
                            result.success(null)
                        }
                    }
                }
                return
            }

            if (call.method == "dispose" && pendingOpen?.id == id) {
                close()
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

    private fun createLocalSession(id: Long): Session {
        val context = binding.applicationContext
        val localPlayer = ExoPlayer.Builder(context)
            .setLoadControl(
                DefaultLoadControl.Builder()
                    .setTargetBufferBytes(8 * 1024 * 1024)
                    .build()
            )
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                    .build(),
                true,
            )
            .setHandleAudioBecomingNoisy(true)
            .build()
        return Session(
            id = id,
            context = context,
            player = localPlayer,
            ownsPlayer = true,
            service = null,
        )
    }

    private inner class Session(
        val id: Long,
        private val context: Context,
        val player: ExoPlayer,
        private val ownsPlayer: Boolean,
        private val service: DocumentPlaybackService?,
    ) : Player.Listener, SurfaceProducer.Callback {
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
                channel.invokeMethod(
                    "progress",
                    mapOf(
                        "id" to id,
                        "position" to position,
                        "buffer" to buffer,
                    ),
                )
            }
            handler.postDelayed(tick, 250)
        }

        fun start(call: MethodCall, artworkBytes: ByteArray?) {
            val bytes = call.argument<ByteArray>("bytes")
            val uri = Uri.parse(call.argument<String>("uri") ?: "memory://document")
            val appName = context.getString(R.string.moyue_app_name)
            val title = call.argument<String>("title")?.trim().takeIf { !it.isNullOrEmpty() } ?: appName
            val artist = call.argument<String>("artist")?.trim().takeIf { !it.isNullOrEmpty() } ?: appName
            val isVideo = call.argument<Boolean>("video") == true
            val metadataBuilder = MediaMetadata.Builder()
                .setTitle(title)
                .setDisplayTitle(title)
                .setArtist(artist)
                .setMediaType(
                    if (isVideo) MediaMetadata.MEDIA_TYPE_VIDEO else MediaMetadata.MEDIA_TYPE_MUSIC,
                )
            if (artworkBytes != null && artworkBytes.isNotEmpty()) {
                metadataBuilder.setArtworkData(artworkBytes, MediaMetadata.PICTURE_TYPE_FRONT_COVER)
            }
            val item = MediaItem.Builder()
                .setUri(uri)
                .setMediaMetadata(metadataBuilder.build())
                .build()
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
            if (isVideo) {
                val producer = binding.textureRegistry.createSurfaceProducer()
                texture = producer
                producer.setCallback(this)
                producer.setSize(1, 1)
                player.setVideoSurface(producer.surface)
            } else {
                player.clearVideoSurface()
            }
            player.setPlaybackSpeed(1f)
            player.volume = 1f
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
            channel.invokeMethod(
                "video",
                mapOf(
                    "id" to id,
                    "texture" to producer.id(),
                    "width" to (videoSize.width * videoSize.pixelWidthHeightRatio).roundToInt(),
                    "height" to videoSize.height,
                ),
            )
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
            channel.invokeMethod(
                "state",
                mapOf(
                    "id" to id,
                    "playing" to (player.playWhenReady && !ended && player.playbackSuppressionReason == Player.PLAYBACK_SUPPRESSION_REASON_NONE),
                    "completed" to ended,
                    "buffering" to buffering,
                    "position" to lastPosition,
                    "duration" to player.duration.coerceAtLeast(0),
                    "buffer" to lastBuffer,
                    "rate" to player.playbackParameters.speed.toDouble(),
                ),
            )
            if (player.isPlaying) handler.postDelayed(tick, 250)
        }

        override fun onPlayerError(error: PlaybackException) {
            if (session === this) {
                channel.invokeMethod("error", mapOf("id" to id, "code" to error.errorCodeName))
            }
        }

        fun release() {
            handler.removeCallbacks(tick)
            player.removeListener(this)
            texture?.setCallback(null)
            try {
                if (ownsPlayer) {
                    player.release()
                } else {
                    service?.clearPlayback() ?: run {
                        player.stop()
                        player.clearMediaItems()
                    }
                }
            } finally {
                texture?.release()
                texture = null
            }
        }
    }
}
