package com.moyue.application

import android.app.PendingIntent
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Binder
import android.os.IBinder
import androidx.core.content.ContextCompat
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import java.io.ByteArrayOutputStream

/**
 * Foreground Media3 MediaSessionService backing system media controls,
 * lock-screen playback, Bluetooth AVRCP, and OEM media capsules / islands.
 */
@UnstableApi
class DocumentPlaybackService : MediaSessionService() {
    companion object {
        const val ACTION_LOCAL_CONTROL = "com.moyue.application.action.LOCAL_MEDIA_CONTROL"
        private const val CHANNEL_ID = "moyue_media_playback"
    }

    inner class LocalBinder : Binder() {
        val service: DocumentPlaybackService get() = this@DocumentPlaybackService
    }

    private val localBinder = LocalBinder()
    lateinit var player: ExoPlayer
        private set
    private var mediaSession: MediaSession? = null
    private var cachedArtwork: ByteArray? = null
    private var artworkLoaded = false

    override fun onCreate() {
        super.onCreate()
        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .build()
        player = ExoPlayer.Builder(this)
            .setLoadControl(
                DefaultLoadControl.Builder()
                    .setTargetBufferBytes(8 * 1024 * 1024)
                    .build()
            )
            .setAudioAttributes(audioAttributes, true)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_LOCAL)
            .build()

        val notificationProvider = DefaultMediaNotificationProvider.Builder(this)
            .setChannelId(CHANNEL_ID)
            .setChannelName(R.string.media_playback_channel_name)
            .build()
            .apply { setSmallIcon(R.drawable.ic_media_notification) }
        setMediaNotificationProvider(notificationProvider)

        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val sessionBuilder = MediaSession.Builder(this, player)
        if (launchIntent != null) {
            val sessionActivity = PendingIntent.getActivity(
                this,
                0,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            sessionBuilder.setSessionActivity(sessionActivity)
        }
        val session = sessionBuilder.build()
        mediaSession = session
        // Explicitly register the session so MediaNotificationManager attaches
        // even when playback is initiated in-process without a MediaController.
        addSession(session)
    }

    override fun onBind(intent: Intent?): IBinder? {
        if (intent?.action == ACTION_LOCAL_CONTROL) {
            return localBinder
        }
        return super.onBind(intent)
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? =
        mediaSession

    fun clearPlayback() {
        player.stop()
        player.clearMediaItems()
        player.clearVideoSurface()
    }

    fun defaultArtworkBytes(): ByteArray? {
        if (artworkLoaded) return cachedArtwork
        artworkLoaded = true
        cachedArtwork = runCatching {
            val drawable = ContextCompat.getDrawable(this, R.mipmap.ic_launcher) ?: return@runCatching null
            val size = 192
            val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            try {
                val canvas = Canvas(bitmap)
                drawable.setBounds(0, 0, size, size)
                drawable.draw(canvas)
                val out = ByteArrayOutputStream()
                bitmap.compress(Bitmap.CompressFormat.PNG, 90, out)
                out.toByteArray()
            } finally {
                bitmap.recycle()
            }
        }.getOrNull()
        return cachedArtwork
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        pauseAllPlayersAndStopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        mediaSession?.let { session ->
            removeSession(session)
            session.release()
        }
        mediaSession = null
        player.release()
        super.onDestroy()
    }
}
