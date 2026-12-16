package com.duckets.hermescompanion.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import com.duckets.hermescompanion.HermesNativeApp
import com.duckets.hermescompanion.MainActivity
import com.duckets.hermescompanion.R
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * The foreground service that keeps the gadget link (and therefore the
 * whole process) alive: the native replacement for the Flutter
 * foreground-task keep-alive. It owns no logic of its own — it starts
 * the GadgetService, mirrors the link state into the persistent
 * notification, and surfaces approval prompts as notifications when
 * the app is not in the foreground.
 */
class GadgetLinkService : Service() {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var stateJob: Job? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createChannels()
        val app = HermesNativeApp.instance
        if (!app.graphReady) {
            // The bridge graph needs an Activity first; the UI launch
            // attaches and starts us again.
            stopSelf()
            return
        }
        app.service.start()
        startForegroundWith(linkNotificationText(app))
        stateJob = scope.launch {
            app.service.linkState.collect {
                val manager = getSystemService(NotificationManager::class.java)
                manager.notify(NOTIFICATION_ID, buildNotification(linkNotificationText(app)))
            }
        }
        app.approvals.onNeedsNotification = { request ->
            if (!app.appInForeground) {
                postApprovalNotification(request)
            }
        }
        app.approvals.onRequestCleared = { id ->
            val manager = getSystemService(NotificationManager::class.java)
            manager.cancel(approvalNotificationId(id))
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                HermesNativeApp.instance.service.stop()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_APPROVE, ACTION_DENY -> {
                val approvals = HermesNativeApp.instance.approvals
                approvals.answer(
                    if (intent.action == ACTION_APPROVE) {
                        ApprovalChoice.ONCE
                    } else {
                        ApprovalChoice.DENY
                    }
                )
            }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        stateJob?.cancel()
        scope.cancel()
        super.onDestroy()
    }

    private fun startForegroundWith(text: String) {
        val notification = buildNotification(text)
        // Android 14+ validates connectedDevice FGS against a granted
        // nearby-device permission (BLUETOOTH_CONNECT etc.). If it is
        // not granted yet, fall back instead of crashing the app: the
        // service keeps running and promotes itself next start.
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (_: SecurityException) {
            try {
                startForeground(NOTIFICATION_ID, notification)
            } catch (_: SecurityException) {
                // Stay a background service this run; MainActivity asks
                // for BLUETOOTH_CONNECT so the next start promotes.
            }
        }
    }

    private fun buildNotification(text: String): Notification {
        val openIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stopIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, GadgetLinkService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_LINK)
            .setContentTitle("Hermes link")
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_link)
            .setContentIntent(openIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .addAction(0, "Stop", stopIntent)
            .build()
    }

    private fun postApprovalNotification(request: ApprovalRequest) {
        val openIntent = PendingIntent.getActivity(
            this,
            2,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val approveIntent = PendingIntent.getService(
            this,
            3,
            Intent(this, GadgetLinkService::class.java).setAction(ACTION_APPROVE),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val denyIntent = PendingIntent.getService(
            this,
            4,
            Intent(this, GadgetLinkService::class.java).setAction(ACTION_DENY),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(this, CHANNEL_APPROVALS)
            .setContentTitle(request.title.ifEmpty { "Approval requested" })
            .setContentText(request.text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(request.text))
            .setSmallIcon(R.drawable.ic_link)
            .setContentIntent(openIntent)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(false)
            .addAction(0, "Allow once", approveIntent)
            .addAction(0, "Deny", denyIntent)
            .build()
        getSystemService(NotificationManager::class.java)
            .notify(approvalNotificationId(request.id), notification)
    }

    private fun createChannels() {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_LINK,
                "Hermes link",
                NotificationManager.IMPORTANCE_LOW,
            ).apply { setShowBadge(false) }
        )
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_APPROVALS,
                "Hermes approvals",
                NotificationManager.IMPORTANCE_HIGH,
            )
        )
    }

    companion object {
        const val CHANNEL_LINK = "hermes_link"
        const val CHANNEL_APPROVALS = "hermes_approvals"
        const val NOTIFICATION_ID = 0xC0FFEE
        const val ACTION_STOP = "com.duckets.hermescompanion.STOP_LINK"
        const val ACTION_APPROVE = "com.duckets.hermescompanion.APPROVE"
        const val ACTION_DENY = "com.duckets.hermescompanion.DENY"

        fun approvalNotificationId(requestId: String): Int =
            APPROVAL_BASE + (requestId.hashCode() and 0xFFFF)

        private const val APPROVAL_BASE = 0xA9900

        fun start(context: Context) {
            val intent = Intent(context, GadgetLinkService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }
    }
}

/** The persistent notification's status line (port of linkNotificationText). */
fun linkNotificationText(app: HermesNativeApp): String {
    val state = app.service.linkState.value
    val detail = app.service.statusDetail.value
    return when (state) {
        LinkState.CONNECTED -> "Connected to Hermes"
        LinkState.UNPAIRED -> "Waiting for pairing approval"
        LinkState.CONNECTING -> "Connecting…"
        LinkState.WAITING -> "Reconnecting…"
        LinkState.STOPPED -> detail.ifEmpty { "Stopped" }
    }
}
