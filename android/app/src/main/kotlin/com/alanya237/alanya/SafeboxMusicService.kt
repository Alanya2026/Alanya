package com.alanya237.alanya

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.core.content.ContextCompat

/**
 * La musique du coffre-fort écran éteint (lot 4, 23/12/2026).
 *
 * ── Pourquoi ──
 *
 * Le lecteur de musique du coffre joue dans le code Dart de l'application
 * (just_audio). Sans service de premier plan, Android suspend puis tue le
 * processus quand l'écran s'éteint ou que l'inscrit passe à autre chose.
 * Ce service le garde en vie pendant la lecture, et met les commandes
 * (précédent, lecture, suivant) dans la notification et sur l'écran
 * verrouillé, par une MediaSession d'Android (aucune bibliothèque en plus).
 *
 * ── Ce qu'il ne fait pas ──
 *
 * Il ne joue rien : c'est le code Dart qui joue. Il ne touche ni au moteur
 * Flutter de l'activité, ni aux appels : un appel qui commence met la
 * musique en pause côté Dart (main.dart). Quand l'inscrit balaie
 * l'application pour la fermer, le moteur Flutter s'arrête avec elle : le
 * service s'arrête aussi ([onTaskRemoved]).
 *
 * Les commandes de la notification et de l'écran verrouillé remontent au
 * code Dart par [onCommand], posé par MainActivity sur le canal
 * `com.alanya/safebox_music`.
 */
class SafeboxMusicService : Service() {

    companion object {
        private const val TAG = "SafeboxMusic"
        private const val CHANNEL_ID = "alanya_safebox_music"
        private const val NOTIFICATION_ID = 4213
        private const val WAKELOCK_MS = 3L * 60 * 60 * 1000

        private const val ACTION_UPDATE = "com.alanya237.alanya.music.UPDATE"
        private const val ACTION_PREVIOUS = "com.alanya237.alanya.music.PREVIOUS"
        private const val ACTION_TOGGLE = "com.alanya237.alanya.music.TOGGLE"
        private const val ACTION_NEXT = "com.alanya237.alanya.music.NEXT"
        private const val ACTION_STOP = "com.alanya237.alanya.music.STOP"

        private const val EXTRA_CHANNEL_NAME = "channelName"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_ARTIST = "artist"
        private const val EXTRA_PLAYING = "playing"
        private const val EXTRA_POSITION = "positionMs"
        private const val EXTRA_DURATION = "durationMs"
        private const val EXTRA_LABELS = "labels"

        /** Commandes vers le code Dart : previous, toggle, play, pause, next, stop, seek:<ms>. */
        @Volatile
        var onCommand: ((String) -> Unit)? = null

        /** Démarre, ou met à jour la notification d'un service déjà lancé. */
        fun startOrUpdate(
            context: Context,
            channelName: String,
            title: String,
            artist: String,
            playing: Boolean,
            positionMs: Long,
            durationMs: Long,
            labels: ArrayList<String>,
        ) {
            val intent = Intent(context, SafeboxMusicService::class.java)
                .setAction(ACTION_UPDATE)
                .putExtra(EXTRA_CHANNEL_NAME, channelName)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_ARTIST, artist)
                .putExtra(EXTRA_PLAYING, playing)
                .putExtra(EXTRA_POSITION, positionMs)
                .putExtra(EXTRA_DURATION, durationMs)
                .putStringArrayListExtra(EXTRA_LABELS, labels)
            ContextCompat.startForegroundService(context, intent)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, SafeboxMusicService::class.java))
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private var session: MediaSession? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var playing = false

    /** « Précédent », « Pause », « Lecture », « Suivant » dans la langue de l'inscrit. */
    private var labels = arrayListOf("Previous", "Pause", "Play", "Next")

    override fun onBind(intent: Intent?): IBinder? = null

    private fun envoyer(commande: String) {
        main.post {
            try {
                onCommand?.invoke(commande)
            } catch (e: Exception) {
                Log.w(TAG, "commande $commande non transmise", e)
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_PREVIOUS -> { envoyer("previous"); return START_NOT_STICKY }
            ACTION_TOGGLE -> { envoyer("toggle"); return START_NOT_STICKY }
            ACTION_NEXT -> { envoyer("next"); return START_NOT_STICKY }
            ACTION_STOP -> { envoyer("stop"); stopSelf(); return START_NOT_STICKY }
        }
        ensureChannel(intent?.getStringExtra(EXTRA_CHANNEL_NAME) ?: "Musique")
        intent?.getStringArrayListExtra(EXTRA_LABELS)?.takeIf { it.size == 4 }?.let { labels = it }
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: ""
        val artist = intent?.getStringExtra(EXTRA_ARTIST) ?: ""
        playing = intent?.getBooleanExtra(EXTRA_PLAYING, false) ?: false
        val position = intent?.getLongExtra(EXTRA_POSITION, 0L) ?: 0L
        val duration = intent?.getLongExtra(EXTRA_DURATION, 0L) ?: 0L
        val s = ensureSession()
        s.setMetadata(
            MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
                .putLong(MediaMetadata.METADATA_KEY_DURATION, duration)
                .build()
        )
        s.setPlaybackState(
            PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE or
                        PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                        PlaybackState.ACTION_STOP or PlaybackState.ACTION_SEEK_TO
                )
                .setState(
                    if (playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                    position,
                    if (playing) 1f else 0f,
                )
                .build()
        )
        try {
            startAsForeground(buildNotification(title, artist, s))
            if (playing) acquireWakeLock() else releaseWakeLock()
        } catch (e: Exception) {
            Log.e(TAG, "startForeground failed", e)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun ensureSession(): MediaSession {
        session?.let { return it }
        val s = MediaSession(this, "AlanyaSafeboxMusic")
        s.setCallback(object : MediaSession.Callback() {
            override fun onPlay() = envoyer("play")
            override fun onPause() = envoyer("pause")
            override fun onSkipToNext() = envoyer("next")
            override fun onSkipToPrevious() = envoyer("previous")
            override fun onStop() = envoyer("stop")
            override fun onSeekTo(pos: Long) = envoyer("seek:$pos")
        })
        s.isActive = true
        session = s
        return s
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        Log.i(TAG, "application fermée par l'inscrit → arrêt de la musique")
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        releaseWakeLock()
        session?.isActive = false
        session?.release()
        session = null
        super.onDestroy()
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "alanya:safebox_music").apply {
            setReferenceCounted(false)
            // Borné : un verrou oublié viderait la batterie. Renouvelé à
            // chaque mise à jour (morceau suivant, reprise).
            acquire(WAKELOCK_MS)
        }
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
    }

    private fun startAsForeground(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun ensureChannel(name: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val mgr = getSystemService(NotificationManager::class.java) ?: return
        if (mgr.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(CHANNEL_ID, name, NotificationManager.IMPORTANCE_LOW).apply {
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        mgr.createNotificationChannel(channel)
    }

    private fun action(icone: Int, libelle: String, commande: String, code: Int): Notification.Action {
        val pi = PendingIntent.getService(
            this, code,
            Intent(this, SafeboxMusicService::class.java).setAction(commande),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        @Suppress("DEPRECATION")
        return Notification.Action.Builder(icone, libelle, pi).build()
    }

    private fun buildNotification(title: String, artist: String, s: MediaSession): Notification {
        val ouvrir = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(this, NOTIFICATION_ID, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        builder
            .setContentTitle(title)
            .setContentText(artist)
            .setSmallIcon(R.drawable.ic_stat_notification)
            .setColor(ContextCompat.getColor(this, R.color.notification_accent))
            .setOngoing(playing)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .addAction(action(android.R.drawable.ic_media_previous, labels[0], ACTION_PREVIOUS, 1))
            .addAction(
                if (playing) action(android.R.drawable.ic_media_pause, labels[1], ACTION_TOGGLE, 2)
                else action(android.R.drawable.ic_media_play, labels[2], ACTION_TOGGLE, 2)
            )
            .addAction(action(android.R.drawable.ic_media_next, labels[3], ACTION_NEXT, 3))
            .setStyle(Notification.MediaStyle().setMediaSession(s.sessionToken).setShowActionsInCompactView(0, 1, 2))
        if (ouvrir != null) builder.setContentIntent(ouvrir)
        // En pause, la notification peut être balayée : la musique s'arrête.
        builder.setDeleteIntent(
            PendingIntent.getService(
                this, 4, Intent(this, SafeboxMusicService::class.java).setAction(ACTION_STOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        )
        return builder.build()
    }
}
