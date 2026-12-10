package com.koshtrail.kosh_trail.trail

import com.koshtrail.kosh_trail.geo.GeoMath
import com.koshtrail.kosh_trail.geo.PolylineMatcher
import com.koshtrail.kosh_trail.geo.SegmentMatch
import kotlin.math.abs
import kotlin.math.min

enum class HikeMode {
    IDLE, ASCENT, PAUSED, DESCENT;

    val wire: String get() = name.lowercase()

    companion object {
        fun fromWire(s: String?): HikeMode = entries.firstOrNull { it.wire == s } ?: IDLE
    }
}

enum class TrailEvent { NONE, OFF_TRAIL, OFF_TRAIL_REMINDER, BACK_ON_TRAIL }

/**
 * Ascent recorder, walked-descent recorder and deviation engine. The reference line is the
 * reversed ascent while descending, a followed route (a saved trail) otherwise, or the
 * ascent itself. Not thread-safe by design: it is confined to
 * the engine's serial dispatcher. Pure Kotlin so the logic is JVM unit-testable.
 */
class TrailEngine {

    companion object {
        const val MIN_SPACING_M = 5.0
        const val DEBOUNCE_READINGS = 3
        const val REMINDER_COOLDOWN_MS = 30_000L
        const val MIN_THRESHOLD_M = 10.0
        const val MAX_THRESHOLD_M = 100.0
        const val DEFAULT_THRESHOLD_M = 25.0
        /** Segments either side of the last match searched for along-trail continuity. */
        private const val PROGRESS_WINDOW = 40
        /** A windowed match within this many metres of the global best wins (switchbacks). */
        private const val CONTINUITY_SLACK_M = 8.0
        private const val GAIN_HYSTERESIS_M = 3.0
    }

    // ---- Ascent polyline (ascent order), primitive growable arrays ----
    var lat = DoubleArray(256); private set
    var lon = DoubleArray(256); private set
    var alt = DoubleArray(256); private set
    var ts = LongArray(256); private set
    /** Recorded while off the followed route (always false without one). */
    var off = BooleanArray(256); private set
    var count = 0; private set
    private var cum = DoubleArray(256)

    // ---- Walked descent track (what the hiker actually walked on the way down) ----
    var tLat = DoubleArray(64); private set
    var tLon = DoubleArray(64); private set
    var tAlt = DoubleArray(64); private set
    var tTs = LongArray(64); private set
    var tOff = BooleanArray(64); private set
    var trackCount = 0; private set
    var trackLengthM = 0.0; private set

    // ---- Followed route (a saved trail), start -> end ----
    private var gLat = DoubleArray(0)
    private var gLon = DoubleArray(0)
    private var gAlt = DoubleArray(0)
    private var gCum = DoubleArray(0)
    private var gCount = 0
    var guideId = 0L; private set
    var guideName = ""
    val hasGuide: Boolean get() = gCount >= 2
    val guideCount: Int get() = gCount
    val guideLengthM: Double get() = if (gCount > 0) gCum[gCount - 1] else 0.0

    /** Identifies the current hike's polyline; Flutter refetches when it changes. */
    var epoch = 0L; private set

    val lengthM: Double get() = if (count > 0) cum[count - 1] else 0.0
    var elevationGainM = 0.0; private set
    private var gainRef = Double.NaN

    // ---- Descent polyline (reversed in memory) ----
    private var dLat = DoubleArray(0)
    private var dLon = DoubleArray(0)
    private var dCum = DoubleArray(0)
    private var dCount = 0
    val descentReady: Boolean get() = dCount >= 2

    var thresholdM = DEFAULT_THRESHOLD_M
        set(v) { field = v.coerceIn(MIN_THRESHOLD_M, MAX_THRESHOLD_M) }

    // ---- Live evaluation output ----
    private val global = SegmentMatch()
    private val windowed = SegmentMatch()
    private var lastSeg = -1
    var deviationM = Double.NaN; private set
    var rejoinBearingDeg = Double.NaN; private set
    var distToBaseM = Double.NaN; private set
    /** Along the followed route to its end (NaN when not following). */
    var toEndM = Double.NaN; private set
    var nearestLat = Double.NaN; private set
    var nearestLon = Double.NaN; private set
    var offTrail = false; private set
    private var offStreak = 0
    private var onStreak = 0
    private var lastReminderMs = 0L

    fun reset(newEpoch: Long) {
        epoch = newEpoch
        count = 0
        elevationGainM = 0.0
        gainRef = Double.NaN
        dCount = 0
        trackCount = 0
        trackLengthM = 0.0
        clearLive()
    }

    private fun clearLive() {
        lastSeg = -1
        deviationM = Double.NaN
        rejoinBearingDeg = Double.NaN
        distToBaseM = Double.NaN
        toEndM = Double.NaN
        nearestLat = Double.NaN
        nearestLon = Double.NaN
        offTrail = false
        offStreak = 0
        onStreak = 0
        lastReminderMs = 0L
    }

    /** Restores a persisted ascent (after process death). */
    fun load(
        newEpoch: Long, lats: DoubleArray, lons: DoubleArray, alts: DoubleArray, times: LongArray, n: Int,
        offs: BooleanArray? = null,
    ) {
        reset(newEpoch)
        for (i in 0 until n) append(lats[i], lons[i], alts[i], times[i], offs?.getOrNull(i) == true)
    }

    /** Restores a persisted walked descent. */
    fun loadTrack(lats: DoubleArray, lons: DoubleArray, alts: DoubleArray, times: LongArray, offs: BooleanArray, n: Int) {
        trackCount = 0
        trackLengthM = 0.0
        for (i in 0 until n) appendTrack(lats[i], lons[i], alts[i], times[i], offs[i])
    }

    /**
     * Adds an ascent breadcrumb if it is at least [MIN_SPACING_M] from the previous one.
     * [offRoute] marks it as walked off the followed route.
     * @return true when the point was recorded (caller persists it).
     */
    fun addBreadcrumb(la: Double, lo: Double, al: Double, t: Long, offRoute: Boolean = false): Boolean {
        if (count > 0 && GeoMath.haversine(lat[count - 1], lon[count - 1], la, lo) < MIN_SPACING_M) return false
        append(la, lo, al, t, offRoute)
        return true
    }

    /**
     * Adds a point to the walked descent. Spaced like breadcrumbs, but a change between on
     * and off trail is always kept so the colours switch where it happened.
     */
    fun addTrackPoint(la: Double, lo: Double, al: Double, t: Long, offTrail: Boolean): Boolean {
        if (trackCount > 0 && tOff[trackCount - 1] == offTrail &&
            GeoMath.haversine(tLat[trackCount - 1], tLon[trackCount - 1], la, lo) < MIN_SPACING_M
        ) return false
        appendTrack(la, lo, al, t, offTrail)
        return true
    }

    private fun appendTrack(la: Double, lo: Double, al: Double, t: Long, o: Boolean) {
        if (trackCount + 1 > tLat.size) {
            val cap = maxOf(trackCount + 1, tLat.size * 2)
            tLat = tLat.copyOf(cap); tLon = tLon.copyOf(cap); tAlt = tAlt.copyOf(cap)
            tTs = tTs.copyOf(cap); tOff = tOff.copyOf(cap)
        }
        if (trackCount > 0) trackLengthM += GeoMath.haversine(tLat[trackCount - 1], tLon[trackCount - 1], la, lo)
        tLat[trackCount] = la; tLon[trackCount] = lo; tAlt[trackCount] = al; tTs[trackCount] = t; tOff[trackCount] = o
        trackCount++
    }

    /** Loads a saved trail as the route to follow. Live state restarts against it. */
    fun setGuide(id: Long, name: String, lats: DoubleArray, lons: DoubleArray, alts: DoubleArray, n: Int) {
        gLat = lats.copyOf(n); gLon = lons.copyOf(n); gAlt = alts.copyOf(n)
        gCum = DoubleArray(n)
        for (i in 1 until n) gCum[i] = gCum[i - 1] + GeoMath.haversine(gLat[i - 1], gLon[i - 1], gLat[i], gLon[i])
        gCount = n
        guideId = id
        guideName = name
        clearLive()
    }

    fun clearGuide() {
        if (gCount == 0 && guideId == 0L) return
        gCount = 0
        guideId = 0L
        guideName = ""
        clearLive()
    }

    private fun append(la: Double, lo: Double, al: Double, t: Long, o: Boolean) {
        ensureCapacity(count + 1)
        lat[count] = la; lon[count] = lo; alt[count] = al; ts[count] = t; off[count] = o
        cum[count] = if (count == 0) 0.0 else cum[count - 1] + GeoMath.haversine(lat[count - 1], lon[count - 1], la, lo)
        count++
        trackGain(al)
    }

    private fun trackGain(al: Double) {
        if (al.isNaN()) return
        if (gainRef.isNaN()) { gainRef = al; return }
        if (al > gainRef + GAIN_HYSTERESIS_M) { elevationGainM += al - gainRef; gainRef = al }
        else if (al < gainRef - GAIN_HYSTERESIS_M) gainRef = al
    }

    private fun ensureCapacity(n: Int) {
        if (n <= lat.size) return
        val cap = maxOf(n, lat.size * 2)
        lat = lat.copyOf(cap); lon = lon.copyOf(cap); alt = alt.copyOf(cap)
        ts = ts.copyOf(cap); cum = cum.copyOf(cap); off = off.copyOf(cap)
    }

    /** Reverses the recorded ascent polyline in memory. */
    fun beginDescent(): Boolean {
        if (count < 2) return false
        dCount = count
        dLat = DoubleArray(count) { lat[count - 1 - it] }
        dLon = DoubleArray(count) { lon[count - 1 - it] }
        dCum = DoubleArray(count)
        for (i in 1 until count) dCum[i] = dCum[i - 1] + GeoMath.haversine(dLat[i - 1], dLon[i - 1], dLat[i], dLon[i])
        clearLive()
        return true
    }

    fun endDescent() {
        dCount = 0
        clearLive()
    }

    /**
     * Evaluates a filtered fix. Always refreshes telemetry (deviation, distance back to base);
     * runs the off-trail state machine when [descent] is true, or when [following] a route
     * on the way up.
     */
    fun evaluate(qLat: Double, qLon: Double, nowMs: Long, descent: Boolean, following: Boolean = false): TrailEvent {
        val useDescent = descent && dCount >= 2
        val useGuide = !descent && gCount >= 2
        val pLat = if (useDescent) dLat else if (useGuide) gLat else lat
        val pLon = if (useDescent) dLon else if (useGuide) gLon else lon
        val pCum = if (useDescent) dCum else if (useGuide) gCum else cum
        val n = if (useDescent) dCount else if (useGuide) gCount else count

        if (n == 0) { clearLive(); return TrailEvent.NONE }
        if (n == 1) {
            deviationM = GeoMath.haversine(qLat, qLon, pLat[0], pLon[0])
            distToBaseM = deviationM
            toEndM = Double.NaN
            rejoinBearingDeg = GeoMath.bearing(qLat, qLon, pLat[0], pLon[0])
            nearestLat = pLat[0]; nearestLon = pLon[0]
            return TrailEvent.NONE
        }

        PolylineMatcher.nearest(qLat, qLon, pLat, pLon, n, global)
        // Along-trail continuity: prefer a match near the previous segment unless it is
        // clearly worse, so switchbacks don't make "distance to base" jump between legs.
        var progress = global
        if (lastSeg >= 0) {
            PolylineMatcher.nearest(qLat, qLon, pLat, pLon, n, windowed,
                lastSeg - PROGRESS_WINDOW, lastSeg + PROGRESS_WINDOW)
            if (windowed.segment >= 0 && windowed.distanceM <= global.distanceM + CONTINUITY_SLACK_M) progress = windowed
        }
        lastSeg = progress.segment

        deviationM = global.distanceM
        rejoinBearingDeg = PolylineMatcher.bearingToTrail(global)
        val kx = GeoMath.mPerDegLon(qLat)
        nearestLat = qLat + global.dyM / GeoMath.M_PER_DEG_LAT
        nearestLon = qLon + (if (kx > 1e-9) global.dxM / kx else 0.0)

        val s = progress.segment
        val along = pCum[s] + progress.t * (pCum[s + 1] - pCum[s])
        // Descent: remaining along the reversed path. Ascent: back along the recorded path.
        val toBase = if (useDescent) pCum[n - 1] - along else along
        distToBaseM = toBase + progress.distanceM
        toEndM = if (useGuide) pCum[n - 1] - along + progress.distanceM else Double.NaN

        if (!useDescent && !(useGuide && following)) return TrailEvent.NONE
        return stepOffTrailMachine(nowMs)
    }

    private fun stepOffTrailMachine(nowMs: Long): TrailEvent {
        val dev = deviationM
        val hysteresis = min(5.0, thresholdM * 0.2)
        when {
            dev > thresholdM -> { offStreak++; onStreak = 0 }
            dev <= thresholdM - hysteresis -> { onStreak++; offStreak = 0 }
            else -> { offStreak = 0; onStreak = 0 } // inside hysteresis band: hold state
        }
        if (!offTrail && offStreak >= DEBOUNCE_READINGS) {
            offTrail = true
            lastReminderMs = nowMs
            return TrailEvent.OFF_TRAIL
        }
        if (offTrail && onStreak >= DEBOUNCE_READINGS) {
            offTrail = false
            return TrailEvent.BACK_ON_TRAIL
        }
        if (offTrail && nowMs - lastReminderMs >= REMINDER_COOLDOWN_MS) {
            lastReminderMs = nowMs
            return TrailEvent.OFF_TRAIL_REMINDER
        }
        return TrailEvent.NONE
    }

    /** "Off trail. 32 meters west of your path. Head east to rejoin." */
    fun offTrailPhrase(): String {
        val d = speakMeters(deviationM)
        val headDir = GeoMath.compass8(rejoinBearingDeg)
        val sideDir = GeoMath.compass8(rejoinBearingDeg + 180.0)
        return "Off trail. $d meters $sideDir of your path. Head $headDir to rejoin."
    }

    /** Packs points from [from] as [lat, lon, alt]* for the Flutter bridge. */
    fun exportFrom(from: Int): DoubleArray {
        val start = from.coerceIn(0, count)
        val out = DoubleArray((count - start) * 3)
        var j = 0
        for (i in start until count) { out[j++] = lat[i]; out[j++] = lon[i]; out[j++] = alt[i] }
        return out
    }

    fun exportOffFrom(from: Int): ByteArray {
        val start = from.coerceIn(0, count)
        return ByteArray(count - start) { if (off[start + it]) 1 else 0 }
    }

    /** Walked descent from [from] as [lat, lon, alt]*. */
    fun exportTrackFrom(from: Int): DoubleArray {
        val start = from.coerceIn(0, trackCount)
        val out = DoubleArray((trackCount - start) * 3)
        var j = 0
        for (i in start until trackCount) { out[j++] = tLat[i]; out[j++] = tLon[i]; out[j++] = tAlt[i] }
        return out
    }

    fun exportTrackOffFrom(from: Int): ByteArray {
        val start = from.coerceIn(0, trackCount)
        return ByteArray(trackCount - start) { if (tOff[start + it]) 1 else 0 }
    }

    /** The followed route as [lat, lon, alt]*. */
    fun exportGuide(): DoubleArray {
        val out = DoubleArray(gCount * 3)
        for (i in 0 until gCount) { out[i * 3] = gLat[i]; out[i * 3 + 1] = gLon[i]; out[i * 3 + 2] = gAlt[i] }
        return out
    }

    /**
     * Point at [distM] along the descent polyline (simulator use). Writes lat, lon,
     * segment bearing into [out]; returns false past the end.
     */
    fun descentPointAt(distM: Double, out: DoubleArray): Boolean =
        pointAt(dLat, dLon, dCum, dCount, distM, out)

    /** Same as [descentPointAt], along the followed route. */
    fun guidePointAt(distM: Double, out: DoubleArray): Boolean =
        pointAt(gLat, gLon, gCum, gCount, distM, out)

    private fun pointAt(pLat: DoubleArray, pLon: DoubleArray, pCum: DoubleArray, n: Int, distM: Double, out: DoubleArray): Boolean {
        if (n < 2) return false
        val total = pCum[n - 1]
        val d = distM.coerceIn(0.0, total)
        var lo = 0
        var hi = n - 1
        while (hi - lo > 1) { val mid = (lo + hi) ushr 1; if (pCum[mid] <= d) lo = mid else hi = mid }
        val segLen = pCum[hi] - pCum[lo]
        val t = if (segLen > 1e-9) (d - pCum[lo]) / segLen else 0.0
        out[0] = pLat[lo] + (pLat[hi] - pLat[lo]) * t
        out[1] = pLon[lo] + (pLon[hi] - pLon[lo]) * t
        out[2] = GeoMath.bearing(pLat[lo], pLon[lo], pLat[hi], pLon[hi])
        return distM < total
    }

    val descentLengthM: Double get() = if (dCount > 0) dCum[dCount - 1] else 0.0
}

/** Rounds a distance for speech: whole metres under 100, tens above. */
fun speakMeters(m: Double): Int {
    if (m.isNaN()) return 0
    val a = abs(m)
    return if (a < 100) Math.round(a).toInt() else (Math.round(a / 10.0) * 10).toInt()
}
