package com.koshtrail.kosh_trail.bridge

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.app.NotificationManager
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import com.koshtrail.kosh_trail.location.FusedLocationSource
import io.flutter.plugin.common.MethodChannel

/**
 * Runtime permission status + requests without a plugin dependency. Kinds:
 * location, backgroundLocation, bluetooth, notifications.
 * States: granted, approximate (coarse only), denied, blocked (must use App Settings).
 */
class PermissionHelper(private val activity: Activity) {

    companion object {
        const val REQUEST_CODE = 0x4B54
    }

    private val prefs = activity.getSharedPreferences("kosh_trail_perm", Context.MODE_PRIVATE)
    private var pending: MethodChannel.Result? = null

    private fun granted(p: String) = activity.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    private fun permsFor(kind: String): Array<String> = when (kind) {
        "location" -> arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
        "backgroundLocation" ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
            else emptyArray()
        "bluetooth" ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) arrayOf(
                Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_ADVERTISE,
                Manifest.permission.BLUETOOTH_CONNECT,
            ) else emptyArray()
        "notifications" ->
            if (Build.VERSION.SDK_INT >= 33) arrayOf(Manifest.permission.POST_NOTIFICATIONS) else emptyArray()
        else -> emptyArray()
    }

    fun state(kind: String): String {
        val perms = permsFor(kind)
        if (perms.isEmpty()) {
            return when (kind) {
                // Before Android 10 background access is implied by foreground location;
                // before Android 12 BLE scanning is covered by location.
                "backgroundLocation", "bluetooth" ->
                    if (granted(Manifest.permission.ACCESS_FINE_LOCATION)) "granted" else "denied"
                "notifications" -> {
                    val nm = activity.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    if (nm.areNotificationsEnabled()) "granted" else "blocked"
                }
                else -> "denied"
            }
        }
        if (kind == "location" && !granted(Manifest.permission.ACCESS_FINE_LOCATION)) {
            if (granted(Manifest.permission.ACCESS_COARSE_LOCATION)) return "approximate"
        } else if (perms.all { granted(it) }) {
            return "granted"
        }
        val asked = prefs.getBoolean("asked_$kind", false)
        val rationale = perms.any { activity.shouldShowRequestPermissionRationale(it) }
        return if (asked && !rationale) "blocked" else "denied"
    }

    fun status(): Map<String, Any?> {
        val pm = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
        val am = activity.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val lm = activity.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val adapter: BluetoothAdapter? = (activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
        val locationOn = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) lm.isLocationEnabled
        else lm.isProviderEnabled(LocationManager.GPS_PROVIDER)
        val advertiseSupported = try { adapter?.bluetoothLeAdvertiser != null || adapter?.isMultipleAdvertisementSupported == true } catch (_: Throwable) { false }
        // Bluetooth 5 long range (LE Coded PHY, sent with extended advertising). Android only
        // answers while Bluetooth is on; off, it says "no" for every phone.
        val longRange = when {
            adapter == null -> "unsupported"
            !adapter.isEnabled -> "unknown"
            else -> try {
                if (adapter.isLeCodedPhySupported && adapter.isLeExtendedAdvertisingSupported) "supported" else "unsupported"
            } catch (_: Throwable) { "unknown" }
        }
        return mapOf(
            "location" to state("location"),
            "backgroundLocation" to state("backgroundLocation"),
            "bluetooth" to state("bluetooth"),
            "notifications" to state("notifications"),
            "batteryUnrestricted" to pm.isIgnoringBatteryOptimizations(activity.packageName),
            "backgroundRestricted" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && am.isBackgroundRestricted),
            "locationEnabled" to locationOn,
            "bluetoothEnabled" to (adapter?.isEnabled == true),
            "bleSupported" to activity.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE),
            "advertiseSupported" to advertiseSupported,
            "longRange" to longRange,
            "gms" to FusedLocationSource.isAvailable(activity),
            "sdkInt" to Build.VERSION.SDK_INT,
        )
    }

    fun request(kind: String, result: MethodChannel.Result) {
        if (pending != null) { result.error("busy", "A permission request is already showing.", null); return }
        val missing = permsFor(kind).filter { !granted(it) }
        if (missing.isEmpty()) { result.success(status()); return }
        if (kind == "backgroundLocation" && !granted(Manifest.permission.ACCESS_FINE_LOCATION) &&
            !granted(Manifest.permission.ACCESS_COARSE_LOCATION)
        ) {
            result.error("needs_location", "Allow location first.", null); return
        }
        prefs.edit().putBoolean("asked_$kind", true).apply()
        pending = result
        activity.requestPermissions(missing.toTypedArray(), REQUEST_CODE)
    }

    fun onRequestPermissionsResult(requestCode: Int): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val r = pending ?: return true
        pending = null
        r.success(status())
        return true
    }

    /** Battery Check: App details page, where hikers set battery usage to "Unrestricted". */
    fun openAppDetails() {
        activity.startActivity(
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", activity.packageName, null))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
    }

    fun openLocationSettings() {
        activity.startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    fun openNotificationSettings() {
        val i = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try { activity.startActivity(i) } catch (_: Throwable) { openAppDetails() }
    }

    fun requestEnableBluetooth() {
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE), REQUEST_CODE + 1)
        } catch (_: Throwable) {
            activity.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }

    fun dispose() {
        pending?.error("disposed", "Activity destroyed", null)
        pending = null
    }
}
