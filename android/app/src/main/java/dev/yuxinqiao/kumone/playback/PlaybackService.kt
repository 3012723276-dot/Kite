package dev.yuxinqiao.kumone.playback

import android.app.PendingIntent
import android.content.Intent
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import dev.yuxinqiao.kumone.MainActivity

/**
 * Background playback service. The media notification (with transport
 * controls) is provided by MediaSessionService by default; do not build a
 * custom notification here.
 *
 * 锁屏歌词 rides on the session metadata: [PlayerEngine] rewrites the
 * current media item's metadata (same URI, so playback is uninterrupted)
 * as the lyric line changes — title 「歌名 — 歌手」, artist/subtitle the
 * current line — and restores the plain title/artist pair when the
 * 设置 → 锁屏歌词 switch is off. The system renders that metadata in the
 * media notification and on the lock screen, so no service-side lyric
 * handling is needed here.
 */
class PlaybackService : MediaSessionService() {
    private var mediaSession: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        // Browser-like UA + cross-protocol redirects: several music
        // CDNs 403 the default ExoPlayer UA or bounce http->https,
        // which surfaced as 网易云的歌播不了 while resolve succeeded.
        // (Cleartext itself stays blocked by network_security_config;
        // resolvers https-upgrade stream URLs before handing them over.)
        val httpFactory = DefaultHttpDataSource.Factory()
            .setUserAgent(
                "Mozilla/5.0 (Linux; Android) AppleWebKit/537.36 " +
                    "(KHTML, like Gecko) Chrome/125.0.0.0 Mobile Safari/537.36",
            )
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(8_000)
            .setReadTimeoutMs(8_000)
        val player = ExoPlayer.Builder(this)
            .setMediaSourceFactory(DefaultMediaSourceFactory(httpFactory))
            .setLoadControl(
                DefaultLoadControl.Builder()
                    // Bigger buffer than the 50s default max: music
                    // streams stuttered on weak networks. Start fast
                    // (1s), resume after rebuffer at 2s.
                    .setBufferDurationsMs(30_000, 120_000, 1_000, 2_000)
                    .setPrioritizeTimeOverSizeThresholds(true)
                    .build(),
            )
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                    .build(),
                /* handleAudioFocus = */ true,
            )
            // Keep CPU/network awake while streaming in the background.
            // Requires android.permission.WAKE_LOCK (declared in the manifest).
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()

        // Tapping the media notification returns to the app.
        val sessionActivity = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        mediaSession = MediaSession.Builder(this, player)
            .setSessionActivity(sessionActivity)
            .build()
    }

    override fun onGetSession(
        controllerInfo: MediaSession.ControllerInfo,
    ): MediaSession? = mediaSession

    override fun onDestroy() {
        mediaSession?.let { session ->
            session.player.release()
            session.release()
        }
        mediaSession = null
        super.onDestroy()
    }
}
