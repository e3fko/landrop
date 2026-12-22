package io.github.e3fko.landrop

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.IBinder
import android.os.PowerManager

/** Keeps LanDrop running during transfers and, if enabled, while it waits. */
class TransferService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        running = this
        startForeground(
            NOTIFICATION_ID,
            build(this, current),
            ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
        )
        if (!wanted) {
            stopSelf()
        } else {
            holdLocks(current.active)
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        holdLocks(false)
        running = null
        super.onDestroy()
    }

    /** Keeps the CPU and Wi-Fi awake only while data is moving. */
    private fun holdLocks(hold: Boolean) {
        if (hold && wakeLock == null) {
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "landrop:transfer")
                .apply { acquire(12L * 3600 * 1000) }
            @Suppress("DEPRECATION")
            wifiLock = applicationContext.getSystemService(WifiManager::class.java)
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "landrop:transfer")
                .apply { acquire() }
        } else if (!hold) {
            wakeLock?.let { if (it.isHeld) it.release() }
            wifiLock?.let { if (it.isHeld) it.release() }
            wakeLock = null
            wifiLock = null
        }
    }

    data class State(val title: String, val text: String, val progress: Int, val active: Boolean)

    companion object {
        private const val NOTIFICATION_ID = 1
        private const val TRANSFERS = "transfers"
        private const val OFFERS = "offers"
        private var running: TransferService? = null
        private var wanted = false
        private var current = State("", "", -1, false)

        /** Returns false when Android does not allow the service right now. */
        fun show(context: Context, state: State): Boolean {
            current = state
            wanted = true
            createChannels(context)
            val service = running
            if (service != null) {
                service.holdLocks(state.active)
                context.getSystemService(NotificationManager::class.java)
                    .notify(NOTIFICATION_ID, build(context, state))
                return true
            }
            return try {
                context.startForegroundService(Intent(context, TransferService::class.java))
                true
            } catch (e: IllegalStateException) {
                // Android 12+ forbids the start while the app is in background.
                wanted = false
                false
            }
        }

        fun hide() {
            // A service that is still starting stops itself in onStartCommand.
            wanted = false
            running?.stopSelf()
        }

        private fun build(context: Context, state: State): Notification {
            val builder = Notification.Builder(context, TRANSFERS)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(state.title)
                .setContentText(state.text)
                .setContentIntent(openApp(context))
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setCategory(if (state.active) Notification.CATEGORY_PROGRESS else Notification.CATEGORY_SERVICE)
            if (state.active) builder.setProgress(100, state.progress.coerceAtLeast(0), state.progress < 0)
            return builder.build()
        }

        private fun openApp(context: Context) = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )

        private fun createChannels(context: Context) {
            context.getSystemService(NotificationManager::class.java).createNotificationChannels(
                listOf(
                    NotificationChannel(
                        TRANSFERS,
                        context.getString(R.string.channel_transfers),
                        NotificationManager.IMPORTANCE_LOW,
                    ),
                    NotificationChannel(
                        OFFERS,
                        context.getString(R.string.channel_offers),
                        NotificationManager.IMPORTANCE_HIGH,
                    ),
                ),
            )
        }

        /** Shows a question; without an id for actions it only opens the app. */
        fun showOffer(
            context: Context,
            id: String,
            title: String,
            text: String,
            accept: String?,
            decline: String?,
        ) {
            createChannels(context)
            val builder = Notification.Builder(context, OFFERS)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setContentIntent(openApp(context))
                .setAutoCancel(true)
            if (accept != null && decline != null) {
                for ((label, answer) in listOf(decline to false, accept to true)) {
                    val intent = Intent(context, OfferReceiver::class.java)
                        .setAction("$id/$answer")
                        .putExtra("id", id)
                        .putExtra("accept", answer)
                    val pending = PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
                    builder.addAction(Notification.Action.Builder(null, label, pending).build())
                }
            }
            context.getSystemService(NotificationManager::class.java).notify(id, 2, builder.build())
        }

        fun hideOffer(context: Context, id: String) =
            context.getSystemService(NotificationManager::class.java).cancel(id, 2)
    }
}

/** Handles Accept and Decline in the notification. */
class OfferReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra("id") ?: return
        TransferService.hideOffer(context, id)
        PlatformBridge.instance?.answerOffer(id, intent.getBooleanExtra("accept", false))
    }
}
