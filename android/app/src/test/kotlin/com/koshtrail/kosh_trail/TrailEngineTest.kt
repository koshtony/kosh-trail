package com.koshtrail.kosh_trail

import com.koshtrail.kosh_trail.TestGeo.lat
import com.koshtrail.kosh_trail.TestGeo.lon
import com.koshtrail.kosh_trail.trail.TrailEngine
import com.koshtrail.kosh_trail.trail.TrailEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class TrailEngineTest {

    private lateinit var t: TrailEngine

    /** Straight ascent due north from base, 0..500 m, a breadcrumb every 10 m. */
    @Before fun recordAscent() {
        t = TrailEngine()
        t.reset(1L)
        for (i in 0..50) assertTrue(t.addBreadcrumb(lat(i * 10.0), lon(0.0), 1000.0 + i * 2, i * 1000L))
    }

    @Test fun recordingRespectsMinimumSpacing() {
        assertEquals(51, t.count)
        assertFalse(t.addBreadcrumb(lat(503.0), lon(0.0), 1100.0, 99_000L))
        assertTrue(t.addBreadcrumb(lat(506.0), lon(0.0), 1100.0, 99_000L))
        assertEquals(500.0, t.lengthM - 6.0, 0.5)
        assertEquals(100.0, t.elevationGainM, 0.01)
    }

    @Test fun ascentDistanceBackToBase() {
        t.evaluate(lat(300.0), lon(10.0), 0, descent = false)
        assertEquals(10.0, t.deviationM, 0.05)
        assertEquals(310.0, t.distToBaseM, 0.5) // 300 along-trail + 10 to rejoin
    }

    @Test fun descentDebounceHysteresisAndReminders() {
        assertTrue(t.beginDescent())
        var now = 100_000L
        // On trail, 100 m below the summit: 400 m left to base.
        assertEquals(TrailEvent.NONE, t.evaluate(lat(400.0), lon(0.0), now, true))
        assertEquals(400.0, t.distToBaseM, 0.5)

        // Three readings 40 m east are needed before the alert fires.
        assertEquals(TrailEvent.NONE, t.evaluate(lat(380.0), lon(40.0), now + 3_000, true))
        assertEquals(TrailEvent.NONE, t.evaluate(lat(378.0), lon(40.0), now + 6_000, true))
        assertEquals(TrailEvent.OFF_TRAIL, t.evaluate(lat(376.0), lon(40.0), now + 9_000, true))
        assertTrue(t.offTrail)
        assertEquals("Off trail. 40 meters east of your path. Head west to rejoin.", t.offTrailPhrase())
        assertEquals(270.0, t.rejoinBearingDeg, 0.5)

        // Still off: reminder only after the 30 s cooldown.
        now += 9_000
        assertEquals(TrailEvent.NONE, t.evaluate(lat(375.0), lon(40.0), now + 10_000, true))
        assertEquals(TrailEvent.OFF_TRAIL_REMINDER, t.evaluate(lat(375.0), lon(40.0), now + 30_000, true))

        // Inside the hysteresis band (20-25 m for a 25 m threshold): state holds.
        repeat(5) { assertEquals(TrailEvent.NONE, t.evaluate(lat(370.0), lon(22.0), now + 31_000L + it, true)) }
        assertTrue(t.offTrail)

        // Three on-trail readings confirm the rejoin.
        assertEquals(TrailEvent.NONE, t.evaluate(lat(360.0), lon(3.0), now + 40_000, true))
        assertEquals(TrailEvent.NONE, t.evaluate(lat(355.0), lon(2.0), now + 43_000, true))
        assertEquals(TrailEvent.BACK_ON_TRAIL, t.evaluate(lat(350.0), lon(1.0), now + 46_000, true))
        assertFalse(t.offTrail)
    }

    @Test fun thresholdIsLiveEditableAndClamped() {
        t.beginDescent()
        t.thresholdM = 50.0
        repeat(5) { assertEquals(TrailEvent.NONE, t.evaluate(lat(250.0), lon(40.0), it * 3_000L, true)) }
        assertFalse(t.offTrail)
        t.thresholdM = 15.0 // tighten mid-hike, no restart
        t.evaluate(lat(250.0), lon(40.0), 20_000, true)
        t.evaluate(lat(250.0), lon(40.0), 23_000, true)
        assertEquals(TrailEvent.OFF_TRAIL, t.evaluate(lat(250.0), lon(40.0), 26_000, true))
        t.thresholdM = 500.0
        assertEquals(TrailEngine.MAX_THRESHOLD_M, t.thresholdM, 0.0)
        t.thresholdM = 1.0
        assertEquals(TrailEngine.MIN_THRESHOLD_M, t.thresholdM, 0.0)
    }

    @Test fun descentPolylineIsReversed() {
        t.beginDescent()
        val out = DoubleArray(3)
        t.descentPointAt(0.0, out)
        assertEquals(lat(500.0), out[0], 1e-9) // descent starts at the summit
        assertEquals(180.0, out[2], 0.5)       // heading south, back down
        t.descentPointAt(t.descentLengthM, out)
        assertEquals(lat(0.0), out[0], 1e-9)   // and ends at base
    }

    @Test fun exportPacksTriples() {
        val pts = t.exportFrom(49)
        assertEquals(6, pts.size)
        assertEquals(lat(490.0), pts[0], 1e-12)
        assertEquals(1098.0, pts[2], 1e-12)
    }
}
