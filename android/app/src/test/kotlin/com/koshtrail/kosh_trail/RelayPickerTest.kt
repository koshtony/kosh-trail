package com.koshtrail.kosh_trail

import com.koshtrail.kosh_trail.TestGeo.lat
import com.koshtrail.kosh_trail.TestGeo.lon
import com.koshtrail.kosh_trail.ble.RelayPicker
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class RelayPickerTest {

    private fun m(id: Int, north: Double, guide: Boolean = false, fix: Boolean = true, relayable: Boolean = true) =
        RelayPicker.Member().apply { set(id, guide, fix, lat(north), lon(0.0), relayable) }

    private fun picks(p: RelayPicker, all: List<RelayPicker.Member>, n: Int, assigned: Map<Int, Int> = emptyMap()) =
        List(n) { p.pick(all, all.size, assigned) }

    /** Longest run of slots between two relays of [id] (including the wait for the first). */
    private fun longestWait(seq: List<Int>, id: Int): Int {
        var worst = 0
        var since = 0
        for (x in seq) {
            since++
            if (x == id) { worst = maxOf(worst, since); since = 0 }
        }
        return maxOf(worst, since)
    }

    @Test fun tenPeopleStragglerEveryOtherSlotNobodySkipped() {
        // This phone (#5, near the guide), guide #1 in front, 6 members close by,
        // the sweep #9 at 50 m and a straggler #10 at 60 m behind.
        val all = listOf(m(5, -3.0, relayable = false), m(1, 0.0, guide = true)) +
            (2..8).filter { it != 5 }.map { m(it, -5.0 - it) } +
            listOf(m(9, -50.0), m(10, -60.0))
        val p = RelayPicker()
        val seq = picks(p, all, 40)
        assertEquals(setOf(9, 10), p.edgeIds)
        // Two edge people share every other slot: each repeated at least every 4 slots.
        assertTrue(longestWait(seq, 10) <= 4)
        assertTrue(longestWait(seq, 9) <= 4)
        // Everyone else (guide + 6 members = 7) still gets a turn at least every 2 x 7 slots.
        for (id in listOf(1, 2, 3, 4, 6, 7, 8)) assertTrue("#$id", longestWait(seq, id) <= 14)
        assertTrue("never relays itself", 5 !in seq)
    }

    @Test fun nobodyAtTheEdgeIsPlainRoundRobin() {
        val all = listOf(m(5, 0.0, relayable = false), m(1, 2.0, guide = true), m(2, 5.0), m(3, -4.0))
        assertEquals(listOf(1, 2, 3, 1, 2, 3), picks(RelayPicker(), all, 6))
    }

    @Test fun assignedGuideWinsOverANearerGuide() {
        // #4 walks next to guide #2 but belongs to guide #1, 80 m away: #1 may not hear #4.
        val all = listOf(m(9, 0.0, relayable = false), m(1, 0.0, guide = true), m(2, 80.0, guide = true), m(4, 78.0))
        val p = RelayPicker()
        p.pick(all, all.size, mapOf(4 to 1))
        assertTrue(4 in p.edgeIds)
        val q = RelayPicker()
        q.pick(all, all.size, emptyMap())
        assertTrue("unassigned: the nearest guide counts", 4 !in q.edgeIds)
    }

    @Test fun withoutAGuideTheGroupCentreCounts() {
        val all = listOf(m(5, 0.0, relayable = false), m(2, 3.0), m(3, -3.0), m(4, 2.0), m(6, 70.0))
        val p = RelayPicker()
        p.pick(all, all.size, emptyMap())
        assertEquals(setOf(6), p.edgeIds)
    }

    @Test fun edgeHasHysteresisAndNoFixIsNeverEdge() {
        val p = RelayPicker()
        val guide = m(1, 0.0, guide = true)
        val self = m(5, 0.0, relayable = false)
        p.pick(listOf(self, guide, m(3, 22.0)), 3, emptyMap())
        assertTrue("22 m: not yet at the edge", 3 !in p.edgeIds)
        p.pick(listOf(self, guide, m(3, 30.0)), 3, emptyMap())
        assertTrue(3 in p.edgeIds)
        p.pick(listOf(self, guide, m(3, 22.0)), 3, emptyMap())
        assertTrue("stays at the edge until under 20 m", 3 in p.edgeIds)
        p.pick(listOf(self, guide, m(3, 15.0)), 3, emptyMap())
        assertTrue(3 !in p.edgeIds)

        // An "event ended" packet from someone without a position is still passed on.
        val noFix = listOf(self, m(1, 0.0, guide = true, relayable = false), m(7, 0.0, fix = false))
        val r = RelayPicker()
        assertEquals(7, r.pick(noFix, 3, emptyMap()))
        assertTrue("no position, not at the edge", r.edgeIds.isEmpty())
        assertEquals("nobody to relay", 0, RelayPicker().pick(listOf(self), 1, emptyMap()))
    }
}
