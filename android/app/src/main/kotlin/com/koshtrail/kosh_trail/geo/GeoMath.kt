package com.koshtrail.kosh_trail.geo

import kotlin.math.PI
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Allocation-free geodesy helpers. Pure Kotlin (no android.*) so it is JVM unit-testable.
 */
object GeoMath {
    const val EARTH_RADIUS_M = 6_371_008.8
    const val DEG = PI / 180.0
    const val RAD = 180.0 / PI

    /** Metres per degree of latitude (spherical earth). */
    const val M_PER_DEG_LAT = EARTH_RADIUS_M * DEG

    private val COMPASS_8 = arrayOf(
        "north", "north-east", "east", "south-east",
        "south", "south-west", "west", "north-west",
    )

    /** Great-circle distance in metres. */
    fun haversine(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
        val dLat = (lat2 - lat1) * DEG
        val dLon = (lon2 - lon1) * DEG
        val s1 = sin(dLat * 0.5)
        val s2 = sin(dLon * 0.5)
        val a = s1 * s1 + cos(lat1 * DEG) * cos(lat2 * DEG) * s2 * s2
        return 2.0 * EARTH_RADIUS_M * asin(min(1.0, sqrt(a)))
    }

    /** Initial great-circle bearing from point 1 to point 2, degrees in [0, 360). */
    fun bearing(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
        val p1 = lat1 * DEG
        val p2 = lat2 * DEG
        val dl = (lon2 - lon1) * DEG
        val y = sin(dl) * cos(p2)
        val x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        return normalizeDeg(atan2(y, x) * RAD)
    }

    fun normalizeDeg(deg: Double): Double {
        val d = deg % 360.0
        return if (d < 0) d + 360.0 else d
    }

    /** 8-point compass word for a bearing, e.g. 47° -> "north-east". */
    fun compass8(bearingDeg: Double): String =
        COMPASS_8[((normalizeDeg(bearingDeg) + 22.5) / 45.0).toInt() % 8]

    /** Metres per degree of longitude at [latDeg] (local equirectangular scale). */
    fun mPerDegLon(latDeg: Double): Double = M_PER_DEG_LAT * cos(latDeg * DEG)
}

/**
 * Result holder for [PolylineMatcher], reused between calls to stay allocation-free.
 */
class SegmentMatch {
    /** Index i of the best segment (points i..i+1), or -1 when no polyline. */
    var segment = -1
    /** Interpolation 0..1 along the segment. */
    var t = 0.0
    /** Perpendicular / closest-point distance in metres. */
    var distanceM = Double.MAX_VALUE
    /** East / north offset (metres) from the query point to the closest trail point. */
    var dxM = 0.0
    var dyM = 0.0

    fun reset() {
        segment = -1; t = 0.0; distanceM = Double.MAX_VALUE; dxM = 0.0; dyM = 0.0
    }

    fun copyFrom(o: SegmentMatch) {
        segment = o.segment; t = o.t; distanceM = o.distanceM; dxM = o.dxM; dyM = o.dyM
    }
}

/**
 * Point-to-polyline matching using a local equirectangular projection centred on the
 * query point. Projecting around the query point (not a fixed trail origin) keeps the
 * metric error below ~0.01 % for the sub-kilometre distances that matter on a trail.
 */
object PolylineMatcher {

    /**
     * Finds the closest segment of the polyline stored in [lat]/[lon] (first [count]
     * entries) restricted to segment indices [fromSeg, toSeg] (inclusive, clamped).
     */
    fun nearest(
        qLat: Double, qLon: Double,
        lat: DoubleArray, lon: DoubleArray, count: Int,
        out: SegmentMatch,
        fromSeg: Int = 0, toSeg: Int = Int.MAX_VALUE,
    ): SegmentMatch {
        out.reset()
        if (count <= 0) return out
        val ky = GeoMath.M_PER_DEG_LAT
        val kx = GeoMath.mPerDegLon(qLat)
        if (count == 1) {
            val ax = (lon[0] - qLon) * kx
            val ay = (lat[0] - qLat) * ky
            out.segment = 0; out.t = 0.0
            out.dxM = ax; out.dyM = ay
            out.distanceM = sqrt(ax * ax + ay * ay)
            return out
        }
        val first = fromSeg.coerceAtLeast(0)
        val last = min(toSeg, count - 2)
        var best = Double.MAX_VALUE
        // Query point is the origin (0,0) of the projection.
        var ax = (lon[first] - qLon) * kx
        var ay = (lat[first] - qLat) * ky
        var i = first
        while (i <= last) {
            val bx = (lon[i + 1] - qLon) * kx
            val by = (lat[i + 1] - qLat) * ky
            val sx = bx - ax
            val sy = by - ay
            val len2 = sx * sx + sy * sy
            var t = if (len2 <= 1e-12) 0.0 else -(ax * sx + ay * sy) / len2
            if (t < 0.0) t = 0.0 else if (t > 1.0) t = 1.0
            val px = ax + t * sx
            val py = ay + t * sy
            val d2 = px * px + py * py
            if (d2 < best) {
                best = d2
                out.segment = i; out.t = t; out.dxM = px; out.dyM = py
            }
            ax = bx; ay = by
            i++
        }
        out.distanceM = if (out.segment >= 0) sqrt(best) else Double.MAX_VALUE
        return out
    }

    /** Bearing (deg) from the query point toward the matched closest trail point. */
    fun bearingToTrail(m: SegmentMatch): Double =
        GeoMath.normalizeDeg(atan2(m.dxM, m.dyM) * GeoMath.RAD)
}
