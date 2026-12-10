package com.koshtrail.kosh_trail

import com.koshtrail.kosh_trail.TestGeo.lat
import com.koshtrail.kosh_trail.TestGeo.lon
import com.koshtrail.kosh_trail.geo.GeoMath
import com.koshtrail.kosh_trail.geo.PolylineMatcher
import com.koshtrail.kosh_trail.geo.SegmentMatch
import org.junit.Assert.assertEquals
import org.junit.Test

class GeoMathTest {

    @Test fun haversineKnownDistances() {
        // One degree of latitude on the mean-radius sphere.
        assertEquals(111_195.0, GeoMath.haversine(0.0, 0.0, 1.0, 0.0), 1.0)
        // London (Westminster) -> New York (Liberty Island), ~5,575 km.
        assertEquals(5_575_000.0, GeoMath.haversine(51.5007, -0.1246, 40.6892, -74.0445), 6_000.0)
        assertEquals(0.0, GeoMath.haversine(46.0, 7.0, 46.0, 7.0), 1e-9)
    }

    @Test fun bearingAndCompass() {
        assertEquals(90.0, GeoMath.bearing(0.0, 0.0, 0.0, 1.0), 1e-6)
        assertEquals(0.0, GeoMath.bearing(0.0, 0.0, 1.0, 0.0), 1e-6)
        assertEquals(180.0, GeoMath.bearing(1.0, 0.0, 0.0, 0.0), 1e-6)
        assertEquals("north", GeoMath.compass8(0.0))
        assertEquals("north", GeoMath.compass8(359.0))
        assertEquals("north-east", GeoMath.compass8(44.0))
        assertEquals("east", GeoMath.compass8(90.0))
        assertEquals("south", GeoMath.compass8(200.0))
        assertEquals("south-west", GeoMath.compass8(202.5))
        assertEquals("west", GeoMath.compass8(-90.0))
    }

    @Test fun perpendicularDistanceToSegment() {
        // East-west trail 0..800 m; query 30 m north of x = 400 m.
        val la = doubleArrayOf(lat(0.0), lat(0.0))
        val lo = doubleArrayOf(lon(0.0), lon(800.0))
        val m = PolylineMatcher.nearest(lat(30.0), lon(400.0), la, lo, 2, SegmentMatch())
        assertEquals(0, m.segment)
        assertEquals(30.0, m.distanceM, 0.05)
        assertEquals(0.5, m.t, 1e-3)
        assertEquals(180.0, PolylineMatcher.bearingToTrail(m), 0.5) // trail is due south
    }

    @Test fun endpointClampAndNearestOfMany() {
        // L-shaped trail: north 200 m, then east 200 m.
        val la = doubleArrayOf(lat(0.0), lat(200.0), lat(200.0))
        val lo = doubleArrayOf(lon(0.0), lon(0.0), lon(200.0))
        // Beyond the first point: distance is to the endpoint, not the infinite line.
        val a = PolylineMatcher.nearest(lat(-40.0), lon(30.0), la, lo, 3, SegmentMatch())
        assertEquals(50.0, a.distanceM, 0.1)
        // Near the second leg.
        val b = PolylineMatcher.nearest(lat(185.0), lon(120.0), la, lo, 3, SegmentMatch())
        assertEquals(1, b.segment)
        assertEquals(15.0, b.distanceM, 0.05)
    }
}
