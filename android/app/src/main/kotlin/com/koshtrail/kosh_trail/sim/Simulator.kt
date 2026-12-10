package com.koshtrail.kosh_trail.sim

import com.koshtrail.kosh_trail.ble.PeerTable
import com.koshtrail.kosh_trail.geo.GeoMath
import com.koshtrail.kosh_trail.group.RosterEntry
import com.koshtrail.kosh_trail.location.Fix
import com.koshtrail.kosh_trail.trail.HikeMode
import com.koshtrail.kosh_trail.trail.TrailEngine
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin
import kotlin.random.Random

/**
 * Indoor test harness: a scripted walker that feeds the normal fix pipeline, plus a cast of
 * simulated peers injected into the [PeerTable] as if heard over BLE. Confined to the
 * engine thread.
 *
 * Descent script (repeats every 100 s): on trail 0-25 s, drift sideways to 45 m by 45 s,
 * hold until 60 s, rejoin by 80 s. An ascent along a followed trail uses the same script. Peer script (repeats every 120 s): the first peer walks
 * out to 75 m (guide + nearby alerts), the second goes silent for 40 s (lost-signal
 * alert after 25 s), and a simulated guide wanders to 70 m late in the cycle.
 */
class Simulator {

    companion object {
        const val DEFAULT_LAT = 46.5580
        const val DEFAULT_LON = 7.9800
        const val DEFAULT_ALT = 1_400.0
        const val WALK_MPS = 1.8
        const val BASE_HEADING = 35.0
        const val DRIFT_M = 45.0
        const val LATERAL_MPS = 2.5
        const val SIM_GUIDE_ID = 200
        val BUILTIN = listOf(
            RosterEntry(SIM_GUIDE_ID, "Sim Guide", true, 0),
            RosterEntry(201, "Sim Alex", false, 0),
            RosterEntry(202, "Sim Bea", false, 0),
            RosterEntry(203, "Sim Chen", false, 0),
        )
    }

    var enabled = false; private set
    var manualDrift = false
    private var lat = DEFAULT_LAT
    private var lon = DEFAULT_LON
    private var alt = DEFAULT_ALT
    private var heading = BASE_HEADING
    private var startMs = 0L
    private var lastStepMs = 0L
    private var lastMode = HikeMode.IDLE
    private var descentDist = 0.0
    private var descentStartMs = 0L
    private var offset = 0.0
    private val tmp = DoubleArray(3)
    private val rnd = Random(7)

    fun start(nowMs: Long, seedLat: Double?, seedLon: Double?, seedAlt: Double?) {
        enabled = true
        lat = seedLat ?: DEFAULT_LAT
        lon = seedLon ?: DEFAULT_LON
        alt = seedAlt?.takeIf { !it.isNaN() } ?: DEFAULT_ALT
        startMs = nowMs
        lastStepMs = nowMs
        lastMode = HikeMode.IDLE
        offset = 0.0
        manualDrift = false
    }

    fun stop() {
        enabled = false
        manualDrift = false
    }

    /** Advances the walker and returns a synthetic fix. */
    fun step(nowMs: Long, wallMs: Long, mode: HikeMode, trail: TrailEngine): Fix {
        val dt = ((nowMs - lastStepMs).coerceIn(0L, 5_000L)) / 1000.0
        lastStepMs = nowMs
        val followAscent = mode == HikeMode.ASCENT && trail.hasGuide
        if ((mode == HikeMode.DESCENT && lastMode != HikeMode.DESCENT) || (mode == HikeMode.ASCENT && lastMode == HikeMode.IDLE)) {
            descentDist = 0.0
            descentStartMs = nowMs
            offset = 0.0
        }
        lastMode = mode

        when {
            followAscent -> {
                walkRoute(nowMs, dt, trail.guideLengthM) { d, out -> trail.guidePointAt(d, out) }
                alt += 0.18 * WALK_MPS * dt
            }
            mode == HikeMode.ASCENT -> {
                // Bounded meander around a fixed bearing: the trail heads steadily away from
                // base instead of looping back on itself, so a sideways drift on descent
                // lands in open ground rather than next to another leg of the trail.
                val t = (nowMs - startMs) / 1000.0
                heading = GeoMath.normalizeDeg(BASE_HEADING + 35.0 * sin(t / 40.0) + rnd.nextDouble(-4.0, 4.0))
                val d = WALK_MPS * dt
                move(d, heading)
                alt += 0.18 * d + rnd.nextDouble(-0.3, 0.3)
            }
            mode == HikeMode.DESCENT -> {
                walkRoute(nowMs, dt, trail.descentLengthM) { d, out -> trail.descentPointAt(d, out) }
                alt -= 0.18 * WALK_MPS * dt
            }
            else -> Unit // stationary
        }
        // ~1.5 m GNSS jitter
        val jLat = lat + rnd.nextDouble(-1.5, 1.5) / GeoMath.M_PER_DEG_LAT
        val jLon = lon + rnd.nextDouble(-1.5, 1.5) / GeoMath.mPerDegLon(lat)
        return Fix(jLat, jLon, alt, 4.5f, if (mode == HikeMode.IDLE || mode == HikeMode.PAUSED) 0f else WALK_MPS.toFloat(),
            wallMs, nowMs, simulated = true)
    }

    /** Walks along a line with the scripted sideways drift. */
    private inline fun walkRoute(nowMs: Long, dt: Double, lengthM: Double, pointAt: (Double, DoubleArray) -> Boolean) {
        descentDist = min(descentDist + WALK_MPS * dt, lengthM)
        val phase = ((nowMs - descentStartMs) / 1000.0) % 100.0
        val scripted = when {
            phase < 25 -> 0.0
            phase < 45 -> DRIFT_M * (phase - 25) / 20.0
            phase < 60 -> DRIFT_M
            phase < 80 -> DRIFT_M * (80 - phase) / 20.0
            else -> 0.0
        }
        val target = if (manualDrift) DRIFT_M else scripted
        val maxStep = LATERAL_MPS * dt
        offset += (target - offset).coerceIn(-maxStep, maxStep)
        if (!pointAt(descentDist, tmp)) pointAt(lengthM, tmp)
        lat = tmp[0]; lon = tmp[1]
        if (offset > 0.01) moveFrom(tmp[0], tmp[1], offset, tmp[2] + 90.0)
    }

    private fun move(distM: Double, bearingDeg: Double) = moveFrom(lat, lon, distM, bearingDeg)

    private fun moveFrom(fromLat: Double, fromLon: Double, distM: Double, bearingDeg: Double) {
        val b = bearingDeg * GeoMath.DEG
        lat = fromLat + distM * cos(b) / GeoMath.M_PER_DEG_LAT
        lon = fromLon + distM * sin(b) / GeoMath.mPerDegLon(fromLat)
    }

    /** The cast: roster members other than self when available, otherwise built-ins. */
    fun cast(selfId: Int, selfIsGuide: Boolean, roster: Collection<RosterEntry>): List<RosterEntry> {
        val others = roster.filter { it.id != selfId }
        if (others.size >= 2) return others.take(6)
        return BUILTIN.filter { it.id != selfId && (!selfIsGuide || !it.isGuide) }
    }

    fun updatePeers(
        nowMs: Long,
        selfLat: Double,
        selfLon: Double,
        cast: List<RosterEntry>,
        peers: PeerTable,
    ) {
        if (cast.isEmpty()) return
        val tau = ((nowMs - startMs) / 1000.0) % 120.0
        val n = cast.size
        var memberIdx = 0
        for ((k, e) in cast.withIndex()) {
            val angle = k * 360.0 / n + tau * 1.5
            var radius = 10.0 + 4.0 * k + 3.0 * sin(tau / 9.0 + k)
            if (e.isGuide) {
                radius = when {
                    tau in 90.0..105.0 -> lerp(radius, 70.0, (tau - 90.0) / 15.0)
                    tau in 105.0..112.0 -> 70.0
                    tau in 112.0..120.0 -> lerp(70.0, radius, (tau - 112.0) / 8.0)
                    else -> radius
                }
            } else {
                when (memberIdx) {
                    0 -> radius = when {
                        tau in 20.0..40.0 -> lerp(radius, 75.0, (tau - 20.0) / 20.0)
                        tau in 40.0..65.0 -> 75.0
                        tau in 65.0..85.0 -> lerp(75.0, radius, (tau - 65.0) / 20.0)
                        else -> radius
                    }
                    1 -> if (tau in 55.0..95.0) { memberIdx++; continue } // radio silence
                }
                memberIdx++
            }
            val a = angle * GeoMath.DEG
            val pLat = selfLat + radius * cos(a) / GeoMath.M_PER_DEG_LAT
            val pLon = selfLon + radius * sin(a) / GeoMath.mPerDegLon(selfLat)
            peers.upsertSimulated(e.id, e.isGuide, pLat, pLon, nowMs)
        }
    }

    private fun lerp(a: Double, b: Double, t: Double) = a + (b - a) * t.coerceIn(0.0, 1.0)
}
