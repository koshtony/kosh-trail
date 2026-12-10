package com.koshtrail.kosh_trail

import com.koshtrail.kosh_trail.ble.LongRange
import com.koshtrail.kosh_trail.ble.PeerView
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LongRangeTest {

    private val now = 1_000_000L

    /** A peer heard [normalAgo] ms ago on the normal radio, [codedAgo] on long range (-1 = never). */
    private fun peer(
        normalAgo: Long = 1_000, codedAgo: Long = -1, dataAgo: Long = 1_000, hops: Int = 0,
        lrAgo: Long = 1_000, sim: Boolean = false,
    ) = PeerView().apply {
        normalMs = if (normalAgo < 0) 0 else now - normalAgo
        codedMs = if (codedAgo < 0) 0 else now - codedAgo
        longRangeMs = if (lrAgo < 0) 0 else now - lrAgo
        originMs = now - dataAgo
        this.hops = hops
        simulated = sim
    }

    @Test fun normalRadioWorkingNeverAddsLongRange() {
        assertFalse(LongRange.wanted(peer(), now))
        assertFalse("weak but still heard", LongRange.wanted(peer(normalAgo = 9_000, dataAgo = 9_000), now))
    }

    @Test fun quietPeerThatSendsLongRangeTurnsItOn() {
        assertTrue(LongRange.wanted(peer(normalAgo = 12_000, dataAgo = 12_000, lrAgo = 12_000), now))
    }

    @Test fun onlyIfTheyActuallySendIt() {
        assertFalse("never said so", LongRange.wanted(peer(normalAgo = 12_000, dataAgo = 12_000, lrAgo = -1), now))
        assertFalse("said so too long ago",
            LongRange.wanted(peer(normalAgo = 700_000, dataAgo = 700_000, lrAgo = 700_000), now))
        assertFalse("simulated",
            LongRange.wanted(peer(normalAgo = 12_000, dataAgo = 12_000, lrAgo = 12_000, sim = true), now))
    }

    @Test fun relaysStillWorkingDoNotNeedIt() {
        assertFalse(LongRange.wanted(peer(normalAgo = 30_000, dataAgo = 2_000, hops = 1, lrAgo = 30_000), now))
    }

    @Test fun staysOnWhileLongRangeIsTheOnlyDirectLink() {
        // Fresh data, but only because it came over long range.
        val v = peer(normalAgo = 40_000, codedAgo = 1_000, dataAgo = 1_000, hops = 0, lrAgo = 1_000)
        assertTrue(LongRange.wanted(v, now))
        assertTrue(LongRange.heard(v, now))
        // Back in normal range: long range is dropped.
        assertFalse(LongRange.wanted(peer(normalAgo = 1_000, codedAgo = 1_000, dataAgo = 1_000), now))
    }
}
