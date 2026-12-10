package com.koshtrail.kosh_trail

import com.koshtrail.kosh_trail.TestGeo.lat
import com.koshtrail.kosh_trail.TestGeo.lon
import com.koshtrail.kosh_trail.group.AlertKind
import com.koshtrail.kosh_trail.group.Node
import com.koshtrail.kosh_trail.group.ProximityConfig
import com.koshtrail.kosh_trail.group.ProximityEngine
import com.koshtrail.kosh_trail.group.RosterEntry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ProximityEngineTest {

    private val cfg = ProximityConfig(guideMaxM = 50.0, peerMaxM = 40.0)

    private fun node(id: Int, guide: Boolean, north: Double, east: Double = 0.0, age: Long = 1_000L) =
        Node(id, guide, true, lat(north), lon(east), age)

    private fun keys(e: ProximityEngine, self: Node, others: List<Node>, now: Long, roster: Map<Int, RosterEntry> = emptyMap()) =
        e.evaluate(self, others, roster, cfg, now).fire.map { it.key }

    @Test fun guideRuleConfirmCooldownAckAndHysteresis() {
        val e = ProximityEngine()
        val guide = Node(1, true, true, lat(0.0), lon(0.0), 0)
        // Member 60 m away: needs two consecutive ticks before alerting.
        assertEquals(emptyList<String>(), keys(e, guide, listOf(node(2, false, 60.0)), 0))
        val fired = e.evaluate(guide, listOf(node(2, false, 60.0)), emptyMap(), cfg, 2_000)
        assertEquals(listOf("far:1:2"), fired.fire.map { it.key })
        assertEquals("Guide alert. Member 2 is 60 meters north of you.", fired.fire[0].spoken)

        // Per-pair cooldown: silent until 45 s after the last announcement.
        assertEquals(emptyList<String>(), keys(e, guide, listOf(node(2, false, 62.0)), 30_000))
        assertEquals(listOf("far:1:2"), keys(e, guide, listOf(node(2, false, 62.0)), 47_000))

        // Acknowledge snoozes repeats.
        assertTrue(e.acknowledge("far:1:2", 48_000, cfg))
        assertEquals(emptyList<String>(), keys(e, guide, listOf(node(2, false, 62.0)), 100_000))

        // 47 m is above the 45 m clear level (0.9 x 50): still active.
        val still = e.evaluate(guide, listOf(node(2, false, 47.0)), emptyMap(), cfg, 102_000)
        assertTrue(still.cleared.isEmpty())
        // 35 m clears it (and is within the 40 m nearby distance, so nothing else fires).
        val cleared = e.evaluate(guide, listOf(node(2, false, 35.0)), emptyMap(), cfg, 104_000)
        assertEquals(listOf("far:1:2"), cleared.cleared)
        assertTrue(e.active.isEmpty())
    }

    @Test fun lostSignalFiresImmediately() {
        val e = ProximityEngine()
        val guide = Node(1, true, true, lat(0.0), lon(0.0), 0)
        // 30 s of silence is packet loss through pockets and bodies, not lost.
        assertTrue(e.evaluate(guide, listOf(node(2, false, 10.0, age = 30_000)), emptyMap(), cfg, 0).fire.isEmpty())
        val out = e.evaluate(guide, listOf(node(2, false, 10.0, age = 46_000)), emptyMap(), cfg, 2_000)
        assertEquals(AlertKind.GUIDE_LOST, out.fire.single().kind)
        assertEquals("lost:1:2", out.fire.single().key)
    }

    @Test fun guideOnlyMonitorsAssignedOrUnassignedMembers() {
        val roster = mapOf(
            1 to RosterEntry(1, "Sam", true, 0),
            9 to RosterEntry(9, "Ivy", true, 0),
            2 to RosterEntry(2, "Alex", false, 9), // belongs to Ivy
            3 to RosterEntry(3, "Bea", false, 1),  // belongs to Sam
        )
        val e = ProximityEngine()
        val sam = Node(1, true, true, lat(0.0), lon(0.0), 0)
        val others = listOf(node(2, false, 80.0), node(3, false, -80.0))
        keys(e, sam, others, 0, roster)
        val fired = e.evaluate(sam, others, roster, cfg, 2_000).fire
        assertEquals(listOf("far:1:3"), fired.map { it.key })
        assertTrue(fired[0].spoken.contains("Bea is 80 meters south"))
    }

    @Test fun memberDeviceChecksItsGuideOnly() {
        val e = ProximityEngine()
        val me = Node(5, false, true, lat(0.0), lon(0.0), 0)
        val others = listOf(
            node(1, true, 0.0, 60.0),   // guide 60 m east
            node(6, false, -45.0),      // member 45 m south: no pair rule any more
            node(7, false, 10.0),       // member nearby
        )
        keys(e, me, others, 0)
        val out = e.evaluate(me, others, emptyMap(), cfg, 2_000).fire
        assertEquals(listOf("far:1:5"), out.map { it.key })
        assertTrue(out[0].spoken.startsWith("Guide alert. Your guide Guide 1 is 60 meters east"))
    }

    @Test fun memberWithSilentGuide() {
        val e = ProximityEngine()
        val me = Node(5, false, true, lat(0.0), lon(0.0), 0)
        val out = e.evaluate(me, listOf(node(1, true, 10.0, age = 50_000)), emptyMap(), cfg, 0).fire
        assertEquals("Lost signal from your guide Guide 1.", out.single().spoken)
    }

    // ---------------------------------------------------------------- nearby check

    private val two = ProximityConfig(guideMaxM = 50.0, peerMaxM = 40.0, nearMin = 2)

    @Test fun nearbyAloneConfirmsNamesNearestAndHasHysteresis() {
        val e = ProximityEngine()
        val me = node(5, false, 0.0)
        assertTrue(keys(e, me, listOf(node(2, false, 70.0), node(3, false, -100.0)), 0).isEmpty())
        val c = e.evaluate(me, listOf(node(2, false, 70.0), node(3, false, -100.0)), emptyMap(), cfg, 2_000).fire.single()
        assertEquals(AlertKind.ALONE, c.kind)
        assertEquals("alone:5", c.key)
        assertEquals("Nobody near you", c.title)
        assertEquals("Nearby alert. Nobody is within 40 meters of you. Nearest is Member 2, 70 meters north.", c.spoken)
        // 38 m is inside 40 m but not under the 36 m clear level: still alone.
        assertTrue(e.evaluate(me, listOf(node(2, false, 38.0)), emptyMap(), cfg, 4_000).cleared.isEmpty())
        assertEquals(listOf("alone:5"), e.evaluate(me, listOf(node(2, false, 30.0)), emptyMap(), cfg, 6_000).cleared)

        // Asking for 2: one person near is not enough.
        val f = ProximityEngine()
        val pair = listOf(node(2, false, 10.0), node(3, false, -100.0))
        f.evaluate(me, pair, emptyMap(), two, 0)
        assertEquals("Only 1 of 2 near you", f.evaluate(me, pair, emptyMap(), two, 2_000).fire.single().title)
    }

    @Test fun strungOutLineWithTheGuideNearIsFine() {
        // Members 30 m apart in single file, guide just ahead: the old pair rule fired here.
        val e = ProximityEngine()
        val me = node(5, false, 0.0)
        val line = listOf(node(1, true, 30.0), node(2, false, 60.0), node(3, false, 90.0),
            node(6, false, -30.0), node(7, false, -60.0))
        for (t in 0..10) assertEquals(emptyList<String>(), keys(e, me, line, t * 2_000L))
        val guide = node(1, true, 0.0)
        val members = listOf(node(2, false, 30.0), node(3, false, -30.0), node(4, false, -45.0))
        for (t in 0..10) assertEquals(emptyList<String>(), keys(ProximityEngine(), guide, members, t * 2_000L))
    }

    @Test fun guideAlertCoversItNoSecondNearbyAlert() {
        val e = ProximityEngine()
        val me = node(5, false, 0.0)
        val guide = listOf(node(1, true, 60.0))
        keys(e, me, guide, 0)
        assertEquals(listOf("far:1:5"), keys(e, me, guide, 2_000))
        // Guide goes silent while near: only the guide's lost alert, not "Lost contact" too.
        val g = ProximityEngine()
        for (t in 0..22) keys(g, me, listOf(node(1, true, 10.0, age = t * 2_000L + 1_000)), t * 2_000L)
        assertEquals(listOf("lost:1:5"), keys(g, me, listOf(node(1, true, 10.0, age = 47_000)), 46_000))
    }

    @Test fun nearbyLostWhileNearFiresDriftingAwayDoesNot() {
        val e = ProximityEngine()
        val me = node(5, false, 0.0)
        val buddy = node(6, false, -15.0)
        // #2 walks beside me, then goes silent (last packet at t = 0).
        var firedAt = -1L
        for (t in 0..30) {
            val now = t * 2_000L
            val fire = keys(e, me, listOf(node(2, false, 10.0, age = now + 1_000), buddy), now)
            if (now + 1_000 <= 45_000) assertTrue(fire.isEmpty())
            else { assertEquals(listOf("gone:2"), fire); firedAt = now; break }
        }
        assertEquals("fires on the first check past 45 s of silence", 46_000L, firedAt)
        assertEquals("Nearby alert. Lost signal from Member 2, who was near you.",
            e.active.single { it.key == "gone:2" }.cond.spoken)

        // #3 walked off to 60 m while still heard, then went silent: not this phone's alert.
        val f = ProximityEngine()
        keys(f, me, listOf(node(3, false, 10.0), buddy), 0)
        for (t in 1..10) keys(f, me, listOf(node(3, false, 60.0), buddy), t * 2_000L)
        val later = f.evaluate(me, listOf(node(3, false, 60.0, age = 50_000), buddy), emptyMap(), cfg, 70_000)
        assertTrue(later.fire.none { it.kind == AlertKind.NEAR_LOST })
    }

    @Test fun nearbyWithoutGpsCountsPeopleHeardDirectly() {
        val e = ProximityEngine()
        val me = Node(5, false, false, 0.0, 0.0, 0)
        fun p(id: Int, radio: Boolean) = Node(id, false, false, 0.0, 0.0, 1_000, nearByRadio = radio)
        assertTrue(keys(e, me, listOf(p(2, true), p(3, false)), 0).isEmpty())
        assertTrue(keys(e, me, listOf(p(2, false), p(3, false)), 2_000).isEmpty())
        assertEquals(listOf("alone:5"), keys(e, me, listOf(p(2, false), p(3, false)), 4_000))
    }

    @Test fun nearbySmallGroupNeedsOnlyWhoIsThere() {
        val e = ProximityEngine()
        val me = node(5, false, 0.0)
        // Asking for 2 with only one other person in the group: 1 is enough.
        for (t in 0..3) assertTrue(e.evaluate(me, listOf(node(2, false, 10.0)), emptyMap(), two, t * 2_000L).fire.isEmpty())
        assertEquals(1, e.nearRequired)
        // Nobody heard yet: nothing to check.
        assertTrue(ProximityEngine().evaluate(me, emptyList(), emptyMap(), cfg, 0).fire.isEmpty())
    }

    // ---------------------------------------------------------------- left alone

    /** Ann (#2) walks beside me with Ben (#3), then drops [back] metres behind. */
    private fun dropBack(e: ProximityEngine, back: Double, extra: List<Node> = emptyList(), me: Node = node(5, false, 0.0)): List<String> {
        keys(e, me, listOf(node(2, false, -10.0), node(3, false, 10.0)) + extra, 0)
        keys(e, me, listOf(node(2, false, -back), node(3, false, 10.0)) + extra, 2_000)
        return keys(e, me, listOf(node(2, false, -back), node(3, false, 10.0)) + extra, 4_000)
    }

    @Test fun walkingPartnerHearsSomeoneLeftAlone() {
        val e = ProximityEngine()
        assertEquals(listOf("left:2"), dropBack(e, 55.0))
        val c = e.active.single { it.key == "left:2" }.cond
        assertEquals(AlertKind.LEFT_ALONE, c.kind)
        assertEquals("Left alone: Member 2", c.title)
        assertEquals("Nearby alert. Member 2 is alone, 55 meters south.", c.spoken)
        // Still alone after the 3-minute partner window: the alert stays.
        assertTrue(e.evaluate(node(5, false, 0.0), listOf(node(2, false, -80.0), node(3, false, 10.0)),
            emptyMap(), cfg, 300_000).cleared.isEmpty())
        // Someone walks back to her: cleared.
        val back = e.evaluate(node(5, false, 0.0), listOf(node(2, false, -80.0), node(3, false, -70.0)),
            emptyMap(), cfg, 302_000)
        assertEquals(listOf("left:2"), back.cleared)
    }

    @Test fun leftAloneNotWhenSomeoneIsWithHerOrShewasNeverNear() {
        assertTrue("Cal is with her", dropBack(ProximityEngine(), 55.0, listOf(node(6, false, -60.0))).isEmpty())
        val e = ProximityEngine()
        val me = node(5, false, 0.0)
        for (t in 0..3) assertTrue("never walked with me",
            keys(e, me, listOf(node(2, false, -55.0), node(3, false, 10.0)), t * 2_000L).isEmpty())
    }

    @Test fun leftAloneStaysQuietWhenAnotherAlertCoversIt() {
        // Only the two of us: my own "Nobody near you" says it.
        val e = ProximityEngine()
        val me = node(5, false, 0.0)
        keys(e, me, listOf(node(2, false, -10.0)), 0)
        keys(e, me, listOf(node(2, false, -55.0)), 2_000)
        assertEquals(listOf("alone:5"), keys(e, me, listOf(node(2, false, -55.0)), 4_000))
        // On her guide's phone, the guide alert says it.
        val g = ProximityEngine()
        val guide = node(1, true, 0.0)
        assertEquals(listOf("far:1:2"), dropBack(g, 60.0, me = guide))
    }
}
