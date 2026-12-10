package com.koshtrail.kosh_trail.ble

import com.koshtrail.kosh_trail.geo.GeoMath

/**
 * Chooses which person each relay slot repeats.
 *
 * People far (by GPS) from the guide who should hear them are the ones that guide may not
 * hear directly: the "edge". Relay slots alternate between edge people and everyone else,
 * each list in its own round-robin, so stragglers are passed on often and nobody is ever
 * skipped: with E edge and N other relayable people, an edge person waits at most 2·E
 * relay slots and anyone else at most 2·N (N when nobody is at the edge).
 *
 * The reference point for a member is their assigned guide, else the nearest guide, else
 * the centre of everyone with a position. For a guide it is the centre of the group.
 * Pure logic, no Android: called on the BLE thread every relay slot.
 */
class RelayPicker {

    companion object {
        /** Farther than this from their reference point: an edge person. */
        const val EDGE_ENTER_M = 25.0
        /** An edge person stays one until back under this (no flip-flopping at the line). */
        const val EDGE_LEAVE_M = 20.0
    }

    /** One person as this phone knows them (self included, never relayable). */
    class Member {
        var id = 0
        var isGuide = false
        var hasFix = false
        var lat = 0.0
        var lon = 0.0
        /** Fresh, under the hop limit, not simulated: may be repeated. */
        var relayable = false

        fun set(id: Int, isGuide: Boolean, hasFix: Boolean, lat: Double, lon: Double, relayable: Boolean) {
            this.id = id; this.isGuide = isGuide; this.hasFix = hasFix
            this.lat = lat; this.lon = lon; this.relayable = relayable
        }
    }

    private val edge = HashSet<Int>()
    private var edgeTurn = true
    private var lastEdge = 0
    private var lastOther = 0

    /** Ids currently treated as edge people (for tests and diagnostics). */
    val edgeIds: Set<Int> get() = edge

    /**
     * Picks the next person to relay from the first [count] entries of [all], or 0 when
     * nobody is relayable. [assigned] maps member id to their guide's id (0 = none).
     */
    fun pick(all: List<Member>, count: Int, assigned: Map<Int, Int>): Int {
        var anyEdge = false
        var anyOther = false
        // Refresh the edge set; forget people no longer relayable.
        val keep = HashSet<Int>(edge.size * 2 + 1)
        for (i in 0 until count) {
            val m = all[i]
            if (!m.relayable) continue
            val d = refDistance(m, all, count, assigned)
            val isEdge = !d.isNaN() && d >= (if (m.id in edge) EDGE_LEAVE_M else EDGE_ENTER_M)
            if (isEdge) { keep.add(m.id); anyEdge = true } else anyOther = true
        }
        edge.clear()
        edge.addAll(keep)
        if (!anyEdge && !anyOther) return 0

        val useEdge = anyEdge && (!anyOther || edgeTurn)
        edgeTurn = !edgeTurn
        val id = nextAfter(all, count, if (useEdge) lastEdge else lastOther) { it.id in edge == useEdge }
        if (useEdge) lastEdge = id else lastOther = id
        return id
    }

    /** Round-robin by id: the smallest id above [last] in the list, wrapping to the smallest. */
    private inline fun nextAfter(all: List<Member>, count: Int, last: Int, inList: (Member) -> Boolean): Int {
        var best = 0
        var wrap = 0
        for (i in 0 until count) {
            val m = all[i]
            if (!m.relayable || !inList(m)) continue
            if (m.id > last && (best == 0 || m.id < best)) best = m.id
            if (wrap == 0 || m.id < wrap) wrap = m.id
        }
        return if (best != 0) best else wrap
    }

    /** Metres from [m] to the point that should hear it; NaN when unknown. */
    fun refDistance(m: Member, all: List<Member>, count: Int, assigned: Map<Int, Int>): Double {
        if (!m.hasFix) return Double.NaN
        if (!m.isGuide) {
            val g = assigned[m.id] ?: 0
            if (g != 0) {
                for (i in 0 until count) {
                    val o = all[i]
                    if (o.id == g && o.hasFix) return GeoMath.haversine(m.lat, m.lon, o.lat, o.lon)
                }
            }
            var nearest = Double.NaN
            for (i in 0 until count) {
                val o = all[i]
                if (o.id == m.id || !o.isGuide || !o.hasFix) continue
                val d = GeoMath.haversine(m.lat, m.lon, o.lat, o.lon)
                if (nearest.isNaN() || d < nearest) nearest = d
            }
            if (!nearest.isNaN()) return nearest
        }
        // No guide position known (or m is a guide): distance from the group's centre.
        var sLat = 0.0
        var sLon = 0.0
        var n = 0
        for (i in 0 until count) {
            val o = all[i]
            if (o.id == m.id || !o.hasFix) continue
            sLat += o.lat; sLon += o.lon; n++
        }
        return if (n == 0) Double.NaN else GeoMath.haversine(m.lat, m.lon, sLat / n, sLon / n)
    }
}
