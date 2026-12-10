package com.koshtrail.kosh_trail.alerts

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import com.koshtrail.kosh_trail.MainActivity
import com.koshtrail.kosh_trail.R
import com.koshtrail.kosh_trail.service.KoshTrailService

/** Notification channels, the ongoing service notification and alert notifications. */
class Notifier(context: Context) {

    private val app = context.applicationContext
    private val nm = app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    init {
        val service = NotificationChannel(CH_SERVICE, "Trail monitoring", NotificationManager.IMPORTANCE_LOW).apply {
            description = "Persistent notification while kosh-trail tracks your trail and group"
            setShowBadge(false)
        }
        val alerts = NotificationChannel(CH_ALERTS, "Safety alerts", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Off-trail, guide and nearby alerts"
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 400, 200, 400, 200, 600)
            enableLights(true)
            lightColor = Color.rgb(41, 121, 255)
            // The app plays its own chime + voice, so the channel itself stays silent.
            setSound(null, null)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        nm.createNotificationChannels(listOf(service, alerts))
    }

    private fun openAppIntent(): PendingIntent = PendingIntent.getActivity(
        app, 0,
        Intent(app, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun serviceAction(action: String, requestCode: Int, extraKey: String? = null): PendingIntent {
        val i = Intent(app, KoshTrailService::class.java).setAction(action)
        if (extraKey != null) i.putExtra(KoshTrailService.EXTRA_ALERT_KEY, extraKey)
        return PendingIntent.getService(app, requestCode, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    fun buildOngoing(status: String): Notification {
        val b = Notification.Builder(app, CH_SERVICE)
            .setSmallIcon(R.drawable.ic_stat_trail)
            .setContentTitle(ONGOING_TITLE)
            .setContentText(status)
            .setStyle(Notification.BigTextStyle().bigText(status))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_NAVIGATION)
            .setColor(Color.rgb(41, 121, 255))
            .setContentIntent(openAppIntent())
            .addAction(Notification.Action.Builder(null, "Stop", serviceAction(KoshTrailService.ACTION_STOP, 1)).build())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return b.build()
    }

    fun updateOngoing(status: String) {
        try { nm.notify(ONGOING_ID, buildOngoing(status)) } catch (_: SecurityException) {}
    }

    fun showAlert(key: String, title: String, text: String, ackLabel: String?) {
        val b = Notification.Builder(app, CH_ALERTS)
            .setSmallIcon(R.drawable.ic_stat_trail)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setCategory(Notification.CATEGORY_ALARM)
            .setColor(Color.rgb(229, 57, 53))
            .setAutoCancel(true)
            .setContentIntent(openAppIntent())
        if (ackLabel != null) {
            b.addAction(Notification.Action.Builder(null, ackLabel,
                serviceAction(KoshTrailService.ACTION_ACK, alertId(key), key)).build())
        }
        try { nm.notify(alertId(key), b.build()) } catch (_: SecurityException) {}
    }

    fun cancelAlert(key: String) = nm.cancel(alertId(key))

    private fun alertId(key: String) = 1000 + (key.hashCode() and 0x7FFF)

    companion object {
        const val CH_SERVICE = "kosh_trail_service"
        const val CH_ALERTS = "kosh_trail_alerts"
        const val ONGOING_ID = 42
        const val ONGOING_TITLE = "kosh-trail Active — Monitoring Trail & Group"
        const val OFF_TRAIL_KEY = "offtrail"
    }
}
