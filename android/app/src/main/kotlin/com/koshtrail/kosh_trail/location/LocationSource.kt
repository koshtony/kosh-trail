package com.koshtrail.kosh_trail.location

import android.annotation.SuppressLint
import android.content.Context
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import java.util.concurrent.Executor

/** A location fix normalised for the engine. Altitude is MSL where the platform can provide it. */
class Fix(
    val lat: Double,
    val lon: Double,
    val alt: Double,
    val accuracyM: Float,
    val speedMps: Float,
    val wallTimeMs: Long,
    val elapsedMs: Long,
    val simulated: Boolean = false,
)

interface LocationSource {
    val name: String
    /** @return false if updates could not be requested (e.g. permission revoked). */
    fun start(onFix: (Fix) -> Unit): Boolean
    fun stop()
}

object LocationConfig {
    const val INTERVAL_MS = 4_000L
    const val FASTEST_MS = 3_000L
    const val MIN_DISTANCE_M = 5f
    const val MAX_ACCURACY_M = 20f
}

internal object FixMapper {
    private var converter: Any? = null

    fun map(context: Context, loc: Location): Fix {
        var alt = if (loc.hasAltitude()) loc.altitude else Double.NaN
        if (Build.VERSION.SDK_INT >= 34) alt = mslAltitude(context, loc) ?: alt
        return Fix(
            lat = loc.latitude,
            lon = loc.longitude,
            alt = alt,
            accuracyM = if (loc.hasAccuracy()) loc.accuracy else Float.MAX_VALUE,
            speedMps = if (loc.hasSpeed()) loc.speed else 0f,
            wallTimeMs = loc.time,
            elapsedMs = loc.elapsedRealtimeNanos / 1_000_000L,
        )
    }

    /** GPS altitude is above the WGS84 ellipsoid; convert to mean sea level on API 34+. */
    @SuppressLint("NewApi")
    private fun mslAltitude(context: Context, loc: Location): Double? {
        try {
            if (!loc.hasMslAltitude() && loc.hasAltitude()) {
                val c = (converter ?: android.location.altitude.AltitudeConverter().also { converter = it })
                    as android.location.altitude.AltitudeConverter
                c.addMslAltitudeToLocation(context, loc)
            }
            if (loc.hasMslAltitude()) return loc.mslAltitudeMeters
        } catch (t: Throwable) {
            Log.d("KoshTrailLoc", "MSL conversion unavailable: ${t.message}")
        }
        return null
    }
}

/** Fused provider (works offline from GNSS) delivering callbacks on the engine executor. */
class FusedLocationSource(
    private val context: Context,
    private val executor: Executor,
) : LocationSource {
    override val name = "fused"
    private val client: FusedLocationProviderClient = LocationServices.getFusedLocationProviderClient(context)
    private var callback: LocationCallback? = null

    @SuppressLint("MissingPermission")
    override fun start(onFix: (Fix) -> Unit): Boolean {
        stop()
        val request = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, LocationConfig.INTERVAL_MS)
            .setMinUpdateIntervalMillis(LocationConfig.FASTEST_MS)
            .setMinUpdateDistanceMeters(LocationConfig.MIN_DISTANCE_M)
            .setWaitForAccurateLocation(false)
            .setMaxUpdateDelayMillis(0)
            .build()
        val cb = object : LocationCallback() {
            override fun onLocationResult(result: LocationResult) {
                for (loc in result.locations) onFix(FixMapper.map(context, loc))
            }
        }
        return try {
            client.requestLocationUpdates(request, executor, cb)
            callback = cb
            true
        } catch (e: SecurityException) {
            Log.w(TAG, "location permission missing", e); false
        }
    }

    override fun stop() {
        callback?.let { client.removeLocationUpdates(it) }
        callback = null
    }

    companion object {
        private const val TAG = "KoshTrailLoc"

        fun isAvailable(context: Context): Boolean = try {
            GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context) == ConnectionResult.SUCCESS
        } catch (_: Throwable) { false }
    }
}

/** Fallback for devices without Google Play services: raw GNSS from LocationManager. */
class PlatformLocationSource(
    private val context: Context,
    private val looper: Looper,
) : LocationSource {
    override val name = "gps"
    private val lm = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    private var listener: LocationListener? = null

    @SuppressLint("MissingPermission")
    override fun start(onFix: (Fix) -> Unit): Boolean {
        stop()
        val l = object : LocationListener {
            override fun onLocationChanged(location: Location) = onFix(FixMapper.map(context, location))
            @Deprecated("Deprecated in Java")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
            override fun onProviderEnabled(provider: String) = Unit
            override fun onProviderDisabled(provider: String) = Unit
        }
        return try {
            lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, LocationConfig.INTERVAL_MS,
                LocationConfig.MIN_DISTANCE_M, l, looper)
            listener = l
            true
        } catch (e: SecurityException) {
            Log.w("KoshTrailLoc", "location permission missing", e); false
        } catch (e: IllegalArgumentException) {
            Log.w("KoshTrailLoc", "no GPS provider", e); false
        }
    }

    override fun stop() {
        listener?.let { lm.removeUpdates(it) }
        listener = null
    }
}

/** Elapsed-realtime clock used throughout the engine (monotonic, counts deep sleep). */
fun nowElapsed(): Long = SystemClock.elapsedRealtime()
