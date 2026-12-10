package com.koshtrail.kosh_trail.ble

/**
 * When this phone should also listen on Bluetooth long range (LE Coded PHY).
 *
 * Phones that can, always send long range too and say so in their own packet
 * ([BlePacket.longRange]). Listening on it takes time from normal listening, so it is only
 * switched on for a peer that is known to send it and has gone quiet on the normal radio,
 * and kept on while long range is the only direct way they are heard. A peer still heard
 * through relays does not need it. Pure logic, no Android.
 */
object LongRange {
    /** Normal-radio silence before long range is tried (same as "weak signal"). */
    const val QUIET_MS = 10_000L
    /** Keep looking on long range for someone this long after their last long-range packet. */
    const val SEARCH_MS = 10 * 60_000L
    /** Heard on long range this recently: shown as "long range". */
    const val HEARD_MS = 15_000L

    /** The peer sends long range (said so recently). */
    fun capable(v: PeerView, now: Long): Boolean = v.longRangeMs > 0L && now - v.longRangeMs <= SEARCH_MS

    /** The peer was just heard directly over long range. */
    fun heard(v: PeerView, now: Long): Boolean = v.codedMs > 0L && now - v.codedMs < HEARD_MS

    fun wanted(v: PeerView, now: Long): Boolean {
        if (v.simulated || !capable(v, now)) return false
        val quietOnNormal = v.normalMs == 0L || now - v.normalMs >= QUIET_MS
        if (!quietOnNormal) return false
        val stale = now - v.originMs >= QUIET_MS
        return stale || (v.hops == 0 && heard(v, now))
    }
}
