package com.koshtrail.kosh_trail.service

import android.Manifest
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import com.koshtrail.kosh_trail.alerts.Notifier
import com.koshtrail.kosh_trail.engine.KoshEngine

/**
 * Foreground service (type location|connectedDevice) that keeps GPS, the BLE mesh and voice
 * alerts alive with the screen locked. All work runs on the engine's background dispatcher;
 * this class only owns the foreground lifecycle and a partial wake lock (so 25 s lost-signal
 * checks and voice alerts still fire when the CPU would otherwise suspend in a pocket).
 */
class KoshTrailService : Service() {

    companion object {
        private const val TAG = "KoshTrailService"
        const val ACTION_START = "com.koshtrail.kosh_trail.action.START"
        const val ACTION_STOP = "com.koshtrail.kosh_trail.action.STOP"
        const val ACTION_ACK = "com.koshtrail.kosh_trail.action.ACK"
        const val EXTRA_ALERT_KEY = "alert_key"
        private const val WAKELOCK_TIMEOUT_MS = 14 * 60 * 60 * 1000L

        @Volatile var running = false
            private set

        private fun granted(c: Context, p: String) = c.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

        fun hasLocation(c: Context) =
            granted(c, Manifest.permission.ACCESS_FINE_LOCATION) || granted(c, Manifest.permission.ACCESS_COARSE_LOCATION)

        fun hasBluetooth(c: Context) =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
                granted(c, Manifest.permission.BLUETOOTH_SCAN) || granted(c, Manifest.permission.BLUETOOTH_ADVERTISE) ||
                    granted(c, Manifest.permission.BLUETOOTH_CONNECT)
            else true

        /** @return null on success, otherwise a user-facing reason. */
        fun start(context: Context): String? {
            if (!hasLocation(context)) return "Location permission is required to monitor the trail."
            return try {
                context.startForegroundService(Intent(context, KoshTrailService::class.java).setAction(ACTION_START))
                null
            } catch (t: Throwable) {
                Log.e(TAG, "start failed", t)
                "Could not start monitoring: ${t.message}"
            }
        }

        fun stop(context: Context) {
            context.startService(Intent(context, KoshTrailService::class.java).setAction(ACTION_STOP))
        }
    }

    private lateinit var engine: KoshEngine
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onCreate() {
        super.onCreate()
        engine = KoshEngine.get(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                shutdown()
                return START_NOT_STICKY
            }
            ACTION_ACK -> {
                val key = intent.getStringExtra(EXTRA_ALERT_KEY)
                engine.post { acknowledge(key) }
                if (!running) { stopSelf(startId); return START_NOT_STICKY }
                return START_STICKY
            }
            else -> { // ACTION_START, or a null intent when the system restarts a sticky service
                if (!running) {
                    if (!goForeground()) {
                        stopSelf()
                        return START_NOT_STICKY
                    }
                    acquireWakeLock()
                    running = true
                    engine.onServiceStarted()
                }
            }
        }
        return START_STICKY
    }

    private fun goForeground(): Boolean {
        val notification = Notifier(this).buildOngoing("Starting GPS and group radio…")
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                var types = 0
                if (hasLocation(this)) types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
                if (hasBluetooth(this)) types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
                if (types == 0) {
                    Log.w(TAG, "no permissions for any foreground service type")
                    return false
                }
                startForeground(Notifier.ONGOING_ID, notification, types)
            } else {
                startForeground(Notifier.ONGOING_ID, notification)
            }
            true
        } catch (t: Throwable) {
            // ForegroundServiceStartNotAllowedException / SecurityException on restricted starts.
            Log.e(TAG, "startForeground failed", t)
            false
        }
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "kosh-trail:tracking").apply {
            setReferenceCounted(false)
            acquire(WAKELOCK_TIMEOUT_MS)
        }
    }

    private fun shutdown() {
        if (running) engine.onServiceStopped()
        running = false
        releaseWakeLock()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun releaseWakeLock() {
        try { wakeLock?.takeIf { it.isHeld }?.release() } catch (_: Throwable) {}
        wakeLock = null
    }

    override fun onDestroy() {
        if (running) engine.onServiceStopped()
        running = false
        releaseWakeLock()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
