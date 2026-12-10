package com.koshtrail.kosh_trail.ble

import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

/** Last-known state for one group member. Mutated under its own monitor. */
class PeerState(val id: Int) {
    var isGuide = false
    var hasFix = false
    var alert = false
    /** The sender's event has ended (set by the organiser, carried through relays). */
    var ended = false
    var lat = 0.0
    var lon = 0.0
    /** Hop count of the freshest data (0 = heard directly). */
    var hops = 0
    var rssi = 0
    /** elapsedRealtime when the origin device broadcast the freshest data we hold. */
    var originMs = 0L
    /** elapsedRealtime of the last packet (direct or relayed) about this peer. */
    var lastRxMs = 0L
    /** elapsedRealtime when we last heard this peer directly (hops == 0). */
    var lastDirectMs = 0L
    /** Last direct packet on the normal radio (1M PHY). */
    var normalMs = 0L
    /** Last direct packet on Bluetooth long range (Coded PHY). */
    var codedMs = 0L
    /** Last own packet saying the peer sends long range; 0 once it says it stopped. */
    var longRangeMs = 0L
    var simulated = false

    fun copyTo(o: PeerView) {
        o.id = id; o.isGuide = isGuide; o.hasFix = hasFix; o.alert = alert; o.ended = ended
        o.lat = lat; o.lon = lon; o.hops = hops; o.rssi = rssi
        o.originMs = originMs; o.lastDirectMs = lastDirectMs; o.simulated = simulated
        o.normalMs = normalMs; o.codedMs = codedMs; o.longRangeMs = longRangeMs
    }
}

/** Immutable-by-convention copy handed to the engine thread. */
class PeerView {
    var id = 0
    var isGuide = false
    var hasFix = false
    var alert = false
    var ended = false
    var lat = 0.0
    var lon = 0.0
    var hops = 0
    var rssi = 0
    var originMs = 0L
    var lastDirectMs = 0L
    var normalMs = 0L
    var codedMs = 0L
    var longRangeMs = 0L
    var simulated = false
}

/**
 * Thread-safe table of peers keyed by member id. [ingest] is called from the BLE scan
 * callback; it decodes straight from the advert bytes without intermediate objects.
 */
class PeerTable {
    val peers = ConcurrentHashMap<Int, PeerState>()
    val rxPackets = AtomicLong()
    @Volatile var lastRxMs = 0L
        private set

    /**
     * [coded]: the advert arrived on Bluetooth long range (Coded PHY).
     * @return true if the packet was accepted (correct version/group, not our own id).
     */
    fun ingest(buf: ByteArray?, rssi: Int, nowMs: Long, groupId: Int, selfId: Int, coded: Boolean = false): Boolean {
        if (!BlePacket.isValid(buf)) return false
        val b = buf!!
        if (BlePacket.groupId(b) != groupId) return false
        val id = BlePacket.memberId(b)
        if (id == selfId || id < BlePacket.MIN_MEMBER_ID || id > BlePacket.MAX_MEMBER_ID) return false
        rxPackets.incrementAndGet()
        lastRxMs = nowMs
        val hops = BlePacket.hops(b)
        val origin = nowMs - BlePacket.ageSec(b) * 1000L
        val p = peers[id] ?: peers.getOrPut(id) { PeerState(id) }
        synchronized(p) {
            // Accept strictly fresher data, or equally fresh data over fewer hops.
            // Age has 1 s resolution, hence the 1 s tolerance for the hop tie-break.
            val fresher = origin > p.originMs
            val betterPath = hops < p.hops && origin >= p.originMs - 1000L
            if (fresher || betterPath || p.lastRxMs == 0L) {
                p.isGuide = BlePacket.isGuide(b)
                p.hasFix = BlePacket.hasFix(b)
                p.alert = BlePacket.alert(b)
                p.ended = BlePacket.ended(b)
                if (p.hasFix) { p.lat = BlePacket.lat(b); p.lon = BlePacket.lon(b) }
                p.hops = hops
                p.originMs = maxOf(origin, p.originMs)
                p.simulated = false
            }
            if (hops == 0) {
                p.lastDirectMs = nowMs; p.rssi = rssi
                if (coded) p.codedMs = nowMs else p.normalMs = nowMs
                p.longRangeMs = if (BlePacket.longRange(b)) nowMs else 0L
            }
            p.lastRxMs = nowMs
        }
        return true
    }

    /** Simulator / test hook: inject a peer as if heard directly. */
    fun upsertSimulated(id: Int, isGuide: Boolean, lat: Double, lon: Double, nowMs: Long) {
        val p = peers.getOrPut(id) { PeerState(id) }
        synchronized(p) {
            p.isGuide = isGuide; p.hasFix = true; p.alert = false
            p.lat = lat; p.lon = lon; p.hops = 0; p.rssi = -60
            p.originMs = nowMs; p.lastRxMs = nowMs; p.lastDirectMs = nowMs; p.normalMs = nowMs
            p.simulated = true
        }
    }

    /** Copies peers into [out] (reusing PeerView instances from [pool]). */
    fun snapshot(out: MutableList<PeerView>, pool: ArrayList<PeerView>) {
        out.clear()
        var i = 0
        for (p in peers.values) {
            val v = if (i < pool.size) pool[i] else PeerView().also { pool.add(it) }
            synchronized(p) { p.copyTo(v) }
            out.add(v)
            i++
        }
    }

    fun removeSimulated() {
        peers.entries.removeIf { it.value.simulated }
    }

    fun prune(nowMs: Long, maxAgeMs: Long) {
        peers.entries.removeIf { nowMs - it.value.originMs > maxAgeMs }
    }

    fun clear() {
        peers.clear()
        rxPackets.set(0)
        lastRxMs = 0L
    }
}
