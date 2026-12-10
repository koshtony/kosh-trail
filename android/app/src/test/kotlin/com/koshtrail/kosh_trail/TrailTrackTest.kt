package com.koshtrail.kosh_trail

import com.koshtrail.kosh_trail.TestGeo.lat
import com.koshtrail.kosh_trail.TestGeo.lon
import com.koshtrail.kosh_trail.trail.Gpx
import com.koshtrail.kosh_trail.trail.TrailEngine
import com.koshtrail.kosh_trail.trail.TrailEvent
import com.koshtrail.kosh_trail.trail.TrailPoint
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Walked-descent track, following a saved route, and GPX in/out. */
class TrailTrackTest {

    private fun route(n: Int = 51) = DoubleArray(n) { lat(it * 10.0) } to DoubleArray(n) { lon(0.0) }

    @Test fun descentTrackKeepsOffTrailChangesAndSpacing() {
        val t = TrailEngine()
        t.reset(1L)
        assertTrue(t.addTrackPoint(lat(500.0), lon(0.0), 1100.0, 1, false))
        assertFalse(t.addTrackPoint(lat(498.0), lon(0.0), 1100.0, 2, false)) // < 5 m, same state
        assertTrue(t.addTrackPoint(lat(498.0), lon(1.0), 1100.0, 3, true))   // < 5 m but went off trail
        assertTrue(t.addTrackPoint(lat(490.0), lon(0.0), 1099.0, 4, true))
        assertEquals(3, t.trackCount)
        assertEquals(listOf<Byte>(0, 1, 1), t.exportTrackOffFrom(0).toList())
        assertEquals(6, t.exportTrackFrom(1).size)
        assertTrue(t.trackLengthM > 9.0)
        t.reset(2L)
        assertEquals(0, t.trackCount)
    }

    @Test fun followingARouteAlertsOnTheWayUp() {
        val t = TrailEngine()
        t.reset(1L)
        t.thresholdM = 25.0
        val (la, lo) = route()
        t.setGuide(9L, "Ridge", la, lo, DoubleArray(la.size) { 1000.0 + it }, la.size)
        assertTrue(t.hasGuide)
        assertEquals(500.0, t.guideLengthM, 1.0)

        // On the route at 200 m: 300 m to the end, no alert.
        assertEquals(TrailEvent.NONE, t.evaluate(lat(200.0), lon(2.0), 0, descent = false, following = true))
        assertEquals(300.0, t.toEndM, 3.0)
        assertFalse(t.offTrail)

        // 40 m east for three readings: off trail.
        t.evaluate(lat(220.0), lon(40.0), 3_000, false, true)
        t.evaluate(lat(222.0), lon(40.0), 6_000, false, true)
        assertEquals(TrailEvent.OFF_TRAIL, t.evaluate(lat(224.0), lon(40.0), 9_000, false, true))
        assertTrue(t.offTrail)

        // Not following (idle with a route loaded): distances only, never an alert.
        val idle = TrailEngine().apply { reset(2L); setGuide(9L, "Ridge", la, lo, DoubleArray(la.size), la.size) }
        repeat(5) { assertEquals(TrailEvent.NONE, idle.evaluate(lat(100.0), lon(80.0), it * 3_000L, false, false)) }
        assertEquals(80.0, idle.deviationM, 1.0)

        t.clearGuide()
        assertFalse(t.hasGuide)
        assertFalse(t.offTrail)
        assertTrue(t.toEndM.isNaN())
    }

    @Test fun descentUsesOwnAscentEvenWithARoute() {
        val t = TrailEngine()
        t.reset(1L)
        for (i in 0..20) t.addBreadcrumb(lat(i * 10.0), lon(100.0), 1000.0, i.toLong())
        val (la, lo) = route()
        t.setGuide(9L, "Ridge", la, lo, DoubleArray(la.size), la.size)
        assertTrue(t.beginDescent())
        t.evaluate(lat(100.0), lon(100.0), 0, descent = true)
        assertEquals(0.0, t.deviationM, 1.0) // measured against the ascent at 100 m east, not the route
    }

    @Test fun ascentPointsCarryTheOffRouteFlag() {
        val t = TrailEngine()
        t.reset(1L)
        t.addBreadcrumb(lat(0.0), lon(0.0), 1.0, 1, offRoute = false)
        t.addBreadcrumb(lat(10.0), lon(0.0), 1.0, 2, offRoute = true)
        assertEquals(listOf<Byte>(0, 1), t.exportOffFrom(0).toList())
        t.load(3L, doubleArrayOf(lat(0.0), lat(10.0)), doubleArrayOf(lon(0.0), lon(0.0)), doubleArrayOf(1.0, 1.0), longArrayOf(1, 2), 2,
            booleanArrayOf(true, false))
        assertEquals(listOf<Byte>(1, 0), t.exportOffFrom(0).toList())
    }

    @Test fun gpxRoundTrip() {
        val up = List(30) { TrailPoint(lat(it * 10.0), lon(0.0), 1000.0 + it * 5, 1_765_000_000_000L + it * 10_000L) }
        val down = List(20) { TrailPoint(lat(290.0 - it * 15.0), lon(3.0), 1145.0 - it * 7, 0L, off = it in 5..8) }
        val xml = Gpx.write("Kilimanjaro <Machame> & co", up, down)
        assertTrue(xml.contains("&lt;Machame&gt; &amp; co"))
        val g = Gpx.parse(xml)!!
        assertEquals("Kilimanjaro <Machame> & co", g.name)
        assertEquals(30, g.up.size)
        assertEquals(20, g.down.size)
        assertEquals(up[7].lat, g.up[7].lat, 1e-7)
        assertEquals(1035.0, g.up[7].alt, 0.05)
        assertEquals(up[7].ts, g.up[7].ts)
        assertEquals(145.0, Gpx.gainM(g.up), 0.5)
    }

    @Test fun gpxFromOtherAppsAndRoutes() {
        val other = """
            <?xml version="1.0"?>
            <!-- exported elsewhere -->
            <gpx:gpx xmlns:gpx="http://www.topografix.com/GPX/1/1">
              <gpx:trk><gpx:name><![CDATA[Morning hike]]></gpx:name>
                <gpx:trkseg>
                  <gpx:trkpt lon='7.98' lat='46.558'><gpx:ele>1400</gpx:ele></gpx:trkpt>
                  <gpx:trkpt lat="46.559" lon="7.981"/>
                </gpx:trkseg>
                <gpx:trkseg><gpx:trkpt lat="46.560" lon="7.982"><gpx:name>pt</gpx:name></gpx:trkpt></gpx:trkseg>
              </gpx:trk>
            </gpx:gpx>
        """.trimIndent()
        val g = Gpx.parse(other)!!
        assertEquals("Morning hike", g.name)
        assertEquals(3, g.up.size)
        assertEquals(1400.0, g.up[0].alt, 0.0)
        assertTrue(g.up[1].alt.isNaN())

        val rte = """<gpx><rte><name>Planned</name><rtept lat="46.1" lon="7.1"/><rtept lat="46.2" lon="7.2"/></rte></gpx>"""
        assertEquals(2, Gpx.parse(rte)!!.up.size)

        assertNull(Gpx.parse("<gpx><wpt lat=\"1\" lon=\"2\"/></gpx>"))
        assertNull(Gpx.parse("not xml at all"))
    }

    @Test fun thinDropsDensePointsButKeepsEnds() {
        val dense = List(1000) { TrailPoint(lat(it * 0.5), lon(0.0), Double.NaN) }
        val thin = Gpx.thin(dense)
        assertTrue(thin.size in 90..110)
        assertEquals(dense.last().lat, thin.last().lat, 0.0)
        assertEquals(dense.first().lat, thin.first().lat, 0.0)
    }
}
