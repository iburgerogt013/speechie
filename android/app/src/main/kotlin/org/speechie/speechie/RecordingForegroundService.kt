package org.speechie.speechie

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import java.util.Locale

/**
 * Foreground Service keeping long microphone recordings alive when the screen
 * locks or the user switches apps.
 *
 * Uses `foregroundServiceType="microphone"` (Android 14+ / API 34+) with a
 * clean fallback for API 24-33 and a low-importance notification channel so
 * recording status updates never play notification sounds.
 */
class RecordingForegroundService : Service() {

    private val mainHandler = Handler(Looper.getMainLooper())
    private var currentTitle: String = DEFAULT_TITLE
    private var accumulatedElapsedMs: Long = 0L
    private var sessionStartRealtimeMs: Long = 0L
    private var isPaused: Boolean = false
    private var isForegroundStarted: Boolean = false

    private val tickerRunnable = object : Runnable {
        override fun run() {
            if (!isRunning || isPaused) {
                return
            }
            updateNotification()
            mainHandler.postDelayed(this, TICK_INTERVAL_MS)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action ?: ACTION_START
        val fromNotification = intent?.getBooleanExtra(EXTRA_FROM_NOTIFICATION, false) ?: false

        when (action) {
            ACTION_START -> handleStart(intent)
            ACTION_UPDATE -> handleUpdate(intent)
            ACTION_PAUSE -> handlePause(fromNotification)
            ACTION_RESUME -> handleResume(fromNotification)
            ACTION_STOP -> handleStop(fromNotification)
            else -> handleStart(intent)
        }

        return START_NOT_STICKY
    }

    override fun onDestroy() {
        stopTicker()
        isRunning = false
        isForegroundStarted = false
        super.onDestroy()
    }

    private fun handleStart(intent: Intent?) {
        val requestedTitle = intent?.getStringExtra(EXTRA_TITLE)?.trim()
        currentTitle = if (!requestedTitle.isNullOrEmpty()) requestedTitle else DEFAULT_TITLE
        accumulatedElapsedMs = intent?.getLongExtra(EXTRA_ELAPSED_MS, 0L)?.coerceAtLeast(0L) ?: 0L
        isPaused = intent?.getBooleanExtra(EXTRA_IS_PAUSED, false) ?: false
        sessionStartRealtimeMs = SystemClock.elapsedRealtime()
        isRunning = true

        val notification = buildNotification()
        if (!promoteToForeground(notification)) {
            isRunning = false
            stopSelf()
            return
        }

        if (isPaused) {
            stopTicker()
        } else {
            startTicker()
        }
    }

    private fun handleUpdate(intent: Intent?) {
        if (!isRunning) {
            handleStart(intent)
            return
        }

        val requestedTitle = intent?.getStringExtra(EXTRA_TITLE)?.trim()
        if (!requestedTitle.isNullOrEmpty()) {
            currentTitle = requestedTitle
        }

        if (intent != null && intent.hasExtra(EXTRA_ELAPSED_MS)) {
            val providedMs = intent.getLongExtra(EXTRA_ELAPSED_MS, -1L)
            if (providedMs >= 0L) {
                accumulatedElapsedMs = providedMs
                sessionStartRealtimeMs = SystemClock.elapsedRealtime()
            }
        }

        if (intent != null && intent.hasExtra(EXTRA_IS_PAUSED)) {
            val nextPaused = intent.getBooleanExtra(EXTRA_IS_PAUSED, isPaused)
            if (nextPaused != isPaused) {
                if (nextPaused) {
                    accumulatedElapsedMs = currentElapsedMs()
                    isPaused = true
                } else {
                    sessionStartRealtimeMs = SystemClock.elapsedRealtime()
                    isPaused = false
                }
            }
        }

        if (isPaused) {
            stopTicker()
        } else {
            startTicker()
        }
        updateNotification()
    }

    private fun handlePause(fromNotification: Boolean) {
        if (!isRunning) return
        if (!isPaused) {
            accumulatedElapsedMs = currentElapsedMs()
            isPaused = true
        }
        stopTicker()
        updateNotification()
        if (fromNotification) {
            onNotificationAction?.invoke(NOTIFICATION_ACTION_PAUSE)
        }
    }

    private fun handleResume(fromNotification: Boolean) {
        if (!isRunning) return
        if (isPaused) {
            sessionStartRealtimeMs = SystemClock.elapsedRealtime()
            isPaused = false
        }
        startTicker()
        updateNotification()
        if (fromNotification) {
            onNotificationAction?.invoke(NOTIFICATION_ACTION_RESUME)
        }
    }

    private fun handleStop(fromNotification: Boolean) {
        stopTicker()
        isRunning = false
        if (fromNotification) {
            onNotificationAction?.invoke(NOTIFICATION_ACTION_STOP)
        }
        if (isForegroundStarted) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            isForegroundStarted = false
        }
        stopSelf()
    }

    private fun promoteToForeground(notification: Notification): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            isForegroundStarted = true
            true
        } catch (se: SecurityException) {
            Log.e(TAG, "Missing microphone permission or FGS eligibility for recording service", se)
            false
        } catch (e: RuntimeException) {
            Log.e(TAG, "Failed to start foreground recording service", e)
            false
        }
    }

    private fun updateNotification() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        manager.notify(NOTIFICATION_ID, buildNotification())
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val existing = manager.getNotificationChannel(CHANNEL_ID)
        if (existing != null) return

        val channel = NotificationChannel(
            CHANNEL_ID,
            CHANNEL_NAME,
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = CHANNEL_DESCRIPTION
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPendingIntent = PendingIntent.getActivity(
            this,
            REQUEST_CODE_OPEN_APP,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val toggleActionIntent = Intent(this, RecordingForegroundService::class.java).apply {
            action = if (isPaused) ACTION_RESUME else ACTION_PAUSE
            putExtra(EXTRA_FROM_NOTIFICATION, true)
        }
        val togglePendingIntent = PendingIntent.getService(
            this,
            if (isPaused) REQUEST_CODE_RESUME else REQUEST_CODE_PAUSE,
            toggleActionIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val stopActionIntent = Intent(this, RecordingForegroundService::class.java).apply {
            action = ACTION_STOP
            putExtra(EXTRA_FROM_NOTIFICATION, true)
        }
        val stopPendingIntent = PendingIntent.getService(
            this,
            REQUEST_CODE_STOP,
            stopActionIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val elapsedText = formatElapsed(currentElapsedMs())
        val statusText = if (isPaused) {
            "Gepauzeerd \u2022 $elapsedText"
        } else {
            "Opname actief \u2022 $elapsedText"
        }

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val toggleAction = Notification.Action.Builder(
            Icon.createWithResource(
                this,
                if (isPaused) android.R.drawable.ic_media_play else android.R.drawable.ic_media_pause,
            ),
            if (isPaused) "Hervatten" else "Pauzeren",
            togglePendingIntent,
        ).build()

        val stopAction = Notification.Action.Builder(
            Icon.createWithResource(this, android.R.drawable.ic_menu_close_clear_cancel),
            "Stoppen",
            stopPendingIntent,
        ).build()

        builder
            .setContentTitle(currentTitle)
            .setContentText(statusText)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentIntent(contentPendingIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .addAction(toggleAction)
            .addAction(stopAction)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }

        return builder.build()
    }

    private fun currentElapsedMs(): Long {
        if (isPaused) return accumulatedElapsedMs
        val delta = (SystemClock.elapsedRealtime() - sessionStartRealtimeMs).coerceAtLeast(0L)
        return accumulatedElapsedMs + delta
    }

    private fun startTicker() {
        mainHandler.removeCallbacks(tickerRunnable)
        mainHandler.postDelayed(tickerRunnable, TICK_INTERVAL_MS)
    }

    private fun stopTicker() {
        mainHandler.removeCallbacks(tickerRunnable)
    }

    companion object {
        private const val TAG = "RecordingFgService"

        const val CHANNEL_ID = "speechie_recording_channel"
        const val CHANNEL_NAME = "Speechie Opname"
        const val CHANNEL_DESCRIPTION = "Statusmelding tijdens een lokale audio-opname"
        const val NOTIFICATION_ID = 41001
        const val DEFAULT_TITLE = "Speechie Opname"

        const val ACTION_START = "org.speechie.speechie.action.RECORDING_START"
        const val ACTION_UPDATE = "org.speechie.speechie.action.RECORDING_UPDATE"
        const val ACTION_PAUSE = "org.speechie.speechie.action.RECORDING_PAUSE"
        const val ACTION_RESUME = "org.speechie.speechie.action.RECORDING_RESUME"
        const val ACTION_STOP = "org.speechie.speechie.action.RECORDING_STOP"

        const val EXTRA_TITLE = "title"
        const val EXTRA_ELAPSED_MS = "elapsedMs"
        const val EXTRA_IS_PAUSED = "isPaused"
        const val EXTRA_FROM_NOTIFICATION = "fromNotification"

        const val NOTIFICATION_ACTION_PAUSE = "pause"
        const val NOTIFICATION_ACTION_RESUME = "resume"
        const val NOTIFICATION_ACTION_STOP = "stop"

        private const val REQUEST_CODE_OPEN_APP = 100
        private const val REQUEST_CODE_PAUSE = 101
        private const val REQUEST_CODE_RESUME = 102
        private const val REQUEST_CODE_STOP = 103
        private const val TICK_INTERVAL_MS = 1000L

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        var onNotificationAction: ((String) -> Unit)? = null

        fun start(context: Context, title: String? = null) {
            val intent = Intent(context, RecordingForegroundService::class.java).apply {
                action = ACTION_START
                if (!title.isNullOrBlank()) {
                    putExtra(EXTRA_TITLE, title.trim())
                }
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun update(
            context: Context,
            title: String? = null,
            elapsedMs: Long? = null,
            isPaused: Boolean? = null,
        ) {
            if (!isRunning) return
            val intent = Intent(context, RecordingForegroundService::class.java).apply {
                action = ACTION_UPDATE
                if (!title.isNullOrBlank()) {
                    putExtra(EXTRA_TITLE, title.trim())
                }
                if (elapsedMs != null && elapsedMs >= 0L) {
                    putExtra(EXTRA_ELAPSED_MS, elapsedMs)
                }
                if (isPaused != null) {
                    putExtra(EXTRA_IS_PAUSED, isPaused)
                }
            }
            try {
                context.startService(intent)
            } catch (e: IllegalStateException) {
                Log.w(TAG, "Unable to update recording foreground service in current app state", e)
            }
        }

        fun stop(context: Context) {
            val intent = Intent(context, RecordingForegroundService::class.java).apply {
                action = ACTION_STOP
            }
            if (!isRunning) {
                context.stopService(intent)
                return
            }
            try {
                context.startService(intent)
            } catch (_: IllegalStateException) {
                context.stopService(intent)
            }
        }

        internal fun formatElapsed(elapsedMs: Long): String {
            val totalSeconds = (elapsedMs.coerceAtLeast(0L)) / 1000L
            val hours = totalSeconds / 3600L
            val minutes = (totalSeconds % 3600L) / 60L
            val seconds = totalSeconds % 60L
            return if (hours > 0L) {
                String.format(Locale.US, "%d:%02d:%02d", hours, minutes, seconds)
            } else {
                String.format(Locale.US, "%02d:%02d", minutes, seconds)
            }
        }
    }
}
