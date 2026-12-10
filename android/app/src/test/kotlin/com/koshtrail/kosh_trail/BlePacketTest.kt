package com.koshtrail.kosh_trail

import com.koshtrail.kosh_trail.ble.BlePacket
import com.koshtrail.kosh_trail.ble.PeerTable
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BlePacketTest {

    private fun packet(
        group: Int = 4821, member: Int = 7, guide: Boolean = false, hops: Int = 0,
        lat: Double = -0.1521, lon: Double = 37.3084, age: Int = 0, alert: Boolean = false,
        ended: Boolean = false, fix: Boolean = true, longRange: Boolean = false,
    ) = ByteArray(BlePacket.SIZE).also {
        BlePacket.encode(it, group, member, guide, fix, alert, hops, lat, lon, age, ended, longRange)
    }

    @Test fun fitsLegacyAdvertisement() {
        assertEquals(13, BlePacket.SIZE)
        assertTrue("payload must be < 24 bytes", BlePacket.SIZE < 24)
        // 31-byte legacy advert, non-connectable => no Flags AD.
        assertEquals(31, BlePacket.AD_BYTES)
    }

    @Test fun roundTrip() {
        val b = packet(group = 65535, member = 254, guide = true, hops = 2, lat = -33.8567844, lon = 151.2152967, age = 9, alert = true)
        assertTrue(BlePacket.isValid(b))
        assertEquals(65535, BlePacket.groupId(b))
        assertEquals(254, BlePacket.memberId(b))
        assertTrue(BlePacket.isGuide(b))
        assertTrue(BlePacket.hasFix(b))
        assertTrue(BlePacket.alert(b))
        assertEquals(2, BlePacket.hops(b))
        assertEquals(9, BlePacket.ageSec(b))
        assertEquals(-33.8567844, BlePacket.lat(b), 1e-7)
        assertEquals(151.2152967, BlePacket.lon(b), 1e-7)
        assertFalse(BlePacket.ended(b))
    }

    @Test fun endedFlagUsesTheSpareBitOnly() {
        val plain = packet(guide = true, hops = 3, alert = true)
        val ended = packet(guide = true, hops = 3, alert = true, ended = true)
        assertTrue(BlePacket.ended(ended))
        assertFalse(BlePacket.ended(plain))
        // Everything else decodes identically, and the hardware filter (version + group) still matches.
        assertEquals(0x01, (ended[0].toInt() xor plain[0].toInt()) and 0xFF)
        for (i in 1 until BlePacket.SIZE) assertEquals(plain[i], ended[i])
        assertEquals(3, BlePacket.hops(ended))
        assertTrue(BlePacket.isValid(ended))
    }

    @Test fun peerTableCarriesEndedFlagThroughRelays() {
        val t = PeerTable()
        // Organiser #1 ends the event without a GPS fix; a member relays it one hop.
        t.ingest(packet(group = 10, member = 1, ended = true, fix = false, hops = 1, age = 1), -70, 30_000, 10, 9)
        val p = t.peers.getValue(1)
        assertTrue(p.ended)
        assertFalse(p.hasFix)
    }

    @Test fun extremesAndClamping() {
        val b = packet(lat = 90.0, lon = -180.0, hops = 9, age = 999)
        assertEquals(90.0, BlePacket.lat(b), 1e-7)
        assertEquals(-180.0, BlePacket.lon(b), 1e-7)
        assertEquals(BlePacket.MAX_HOPS, BlePacket.hops(b))
        assertEquals(255, BlePacket.ageSec(b))
    }

    @Test fun hardwareFilterPrefixMatchesEncodedPacket() {
        val b = packet(group = 4821)
        val prefix = BlePacket.filterPrefix(4821)
        for (i in prefix.indices) {
            assertEquals((prefix[i].toInt() and BlePacket.FILTER_MASK[i].toInt()),
                (b[i].toInt() and BlePacket.FILTER_MASK[i].toInt()))
        }
        val other = BlePacket.filterPrefix(4822)
        assertFalse((other[2].toInt() and 0xFF) == (b[2].toInt() and 0xFF))
    }

    @Test fun peerTableFiltersGroupSelfAndVersion() {
        val t = PeerTable()
        assertTrue(t.ingest(packet(group = 10, member = 3), -60, 10_000, 10, 1))
        assertFalse(t.ingest(packet(group = 11, member = 4), -60, 10_000, 10, 1)) // other group
        assertFalse(t.ingest(packet(group = 10, member = 1), -60, 10_000, 10, 1)) // our own id
        val bad = packet(group = 10, member = 5).also { it[0] = (it[0].toInt() and 0x3F).toByte() } // version 0
        assertFalse(t.ingest(bad, -60, 10_000, 10, 1))
        assertFalse(t.ingest(byteArrayOf(1, 2, 3), -60, 10_000, 10, 1))
        assertEquals(setOf(3), t.peers.keys)
    }

    @Test fun relayNeverOverridesFresherDirectData() {
        val t = PeerTable()
        t.ingest(packet(group = 10, member = 3, lat = 1.0, lon = 1.0), -50, 20_000, 10, 1)
        // A relay of an older position (aged 5 s) arrives later.
        t.ingest(packet(group = 10, member = 3, lat = 2.0, lon = 2.0, hops = 1, age = 5), -70, 21_000, 10, 1)
        val p = t.peers.getValue(3)
        assertEquals(1.0, p.lat, 1e-9)
        assertEquals(0, p.hops)
        assertEquals(20_000L, p.originMs)
        assertEquals(21_000L, p.lastRxMs)
        // A fresh relay (origin newer than what we have) is accepted.
        t.ingest(packet(group = 10, member = 3, lat = 3.0, lon = 3.0, hops = 1, age = 1), -70, 25_000, 10, 1)
        assertEquals(3.0, p.lat, 1e-9)
        assertEquals(1, p.hops)
        assertEquals(24_000L, p.originMs)
    }

    @Test fun longRangeFlagLivesInTheOwnPacketsAgeByte() {
        val plain = packet(hops = 0)
        val lr = packet(hops = 0, longRange = true)
        assertFalse(BlePacket.longRange(plain))
        assertTrue(BlePacket.longRange(lr))
        // Only byte 12 differs; an own packet is always 0 s old.
        for (i in 0 until 12) assertEquals(plain[i], lr[i])
        assertEquals(1, lr[12].toInt())
        assertEquals(0, BlePacket.ageSec(lr))
        // Older versions read the raw byte: "1 s old", harmless.
        assertEquals(1, lr[12].toInt() and 0xFF)
        // A relay's byte 12 is its age, never the flag.
        val relay = packet(hops = 1, age = 7, longRange = true)
        assertFalse(BlePacket.longRange(relay))
        assertEquals(7, BlePacket.ageSec(relay))
        assertFalse(BlePacket.longRange(packet(hops = 1, age = 1)))
    }

    @Test fun peerTableTracksLongRangeAndWhichRadio() {
        val t = PeerTable()
        t.ingest(packet(group = 10, member = 3, longRange = true), -60, 10_000, 10, 1)
        val p = t.peers.getValue(3)
        assertEquals(10_000L, p.longRangeMs)
        assertEquals(10_000L, p.normalMs)
        assertEquals(0L, p.codedMs)
        assertEquals(10_000L, p.originMs) // the flag is not read as age
        t.ingest(packet(group = 10, member = 3, longRange = true), -95, 12_000, 10, 1, coded = true)
        assertEquals(12_000L, p.codedMs)
        assertEquals(10_000L, p.normalMs)
        assertEquals(12_000L, p.lastDirectMs)
        // A relay about them says nothing about their radio.
        t.ingest(packet(group = 10, member = 3, hops = 1, age = 0), -70, 14_000, 10, 1)
        assertEquals(12_000L, p.longRangeMs)
        // Their long range stopped: the flag is gone from their own packet.
        t.ingest(packet(group = 10, member = 3), -60, 15_000, 10, 1)
        assertEquals(0L, p.longRangeMs)
    }
}
