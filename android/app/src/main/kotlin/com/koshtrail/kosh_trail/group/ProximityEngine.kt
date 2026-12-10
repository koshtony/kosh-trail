package com.koshtrail.kosh_trail.group

import com.koshtrail.kosh_trail.geo.GeoMath
import com.koshtrail.kosh_trail.trail.speakMeters

/** Roster entry shared by all devices in a group. [guideId] 0 means unassigned. */
data class RosterEntry(val id: Int, val name: String, val isGuide: Boolean, val guideId: Int)

/** A group member as seen by this device at evaluation time. */
class Node(
    val id: Int,
    val isGuide: Boolean,
    val hasFix: Boolean,
    val lat: Double,
    val lon: Double,
    /** ms since we last had fresh data about this node (0 for self). */
    val contactAgeMs: Long,
    /** Heard directly on the normal radio just now: near, even without GPS. */
    val nearByRadio: Boolean = false,
)

enum class AlertKind(val wire: String) {
    GUIDE_FAR("guide_far"),
    GUIDE_LOST("guide_lost"),
    /** Nearby check: fewer than the required number of people near this phone. */
    ALONE("alone"),
    /** Nearby check: someone who was near this phone went silent. */
    NEAR_LOST("near_lost"),
    /** Nearby check: someone who was near this phone now has nobody near them. */
    LEFT_ALONE("left_alone"),
}

class AlertCondition(
    val key: String,
    val kind: AlertKind,
    val a: Int,
    val b: Int,
    val distanceM: Double,
    val title: String,
    val detail: String,
    val spoken: String,
)

class ProximityConfig(
    val guideMaxM: Double,
    val peerMaxM: Double,
    /** Silence before "lost": long enough to ride out packets lost to pockets and bodies. */
    val lostTimeoutMs: Long = 45_000L,
    val cooldownMs: Long = 45_000L,
    val ackSnoozeMs: Long = 180_000L,
    /** Consecutive evaluations a distance breach must persist before it fires. */
    val confirmTicks: Int = 2,
    /** A firing distance alert clears only once back under max * this factor. */
    val clearFactor: Double = 0.9,
    /** Nearby check: at least this many people within [peerMaxM] (see evaluate). */
    val nearMin: Int = 1,
)

class ActiveAlert(val key: String, val kind: AlertKind) {
    var confirm = 0
    var fired = false
    var firstMs = 0L
    var lastFiredMs = 0L
    var ackUntilMs = 0L
    lateinit var cond: AlertCondition
    fun acknowledged(nowMs: Long) = nowMs < ackUntilMs
}

class ProximityOutput {
    /** Conditions to announce (new alerts, or cooldown repeats). */
    val fire = ArrayList<AlertCondition>()
    /** Keys whose alert just cleared. */
    val cleared = ArrayList<String>()
    fun clear() { fire.clear(); cleared.clear() }
}

/**
 * Dual proximity rules evaluated from this device's point of view:
 *
 * - **Guide rule.** On a guide's phone: every member assigned to this guide (or unassigned)
 *   alerts when farther than guideMax or silent for longer than lostTimeout. On a member's
 *   phone: the assigned guide (or nearest guide when unassigned) is checked the same way.
 * - **Nearby check.** Every phone, guides too, is OK while at least nearMin people (or
 *   everyone, in a smaller group) are within peerMax of it: by GPS, or heard directly on
 *   the normal radio when either side has no position. Fewer fires ALONE on that phone,
 *   unless a guide alert already covers it. Someone who was near when last heard and then
 *   goes silent for lostTimeout fires NEAR_LOST (unless it is that guide pair's lost
 *   alert); people who drifted away while still heard don't. Someone who was near this
 *   phone in the last [PARTNER_MS] and now has nobody near them (as far as this phone
 *   knows) fires LEFT_ALONE here, so their walking partners know, not only them. Unlike a
 *   pairwise distance rule, none of this fires for a group strung out along a trail.
 */
class ProximityEngine {
    companion object {
        /** Evaluation spacing tolerance for "was near when last heard". */
        const val NEAR_SLACK_MS = 5_000L
        /** Near this phone this recently: a walking partner, whose being left alone we report. */
        const val PARTNER_MS = 3 * 60_000L
    }

    private val tracked = LinkedHashMap<String, ActiveAlert>()
    private val seen = HashSet<String>()
    private val out = ProximityOutput()
    /** Nearby check: when each person was last near this phone. */
    private val lastNearMs = HashMap<Int, Long>()

    /** Nearby check, from the last evaluation: people required near, near, and well inside the limit. */
    var nearRequired = 0; private set
    var nearCount = 0; private set
    var nearClose = 0; private set

    val active: Collection<ActiveAlert> get() = tracked.values

    fun acknowledge(key: String, nowMs: Long, cfg: ProximityConfig): Boolean {
        val t = tracked[key] ?: return false
        t.ackUntilMs = nowMs + cfg.ackSnoozeMs
        return true
    }

    fun acknowledgeAll(nowMs: Long, cfg: ProximityConfig) {
        for (t in tracked.values) if (t.fired) t.ackUntilMs = nowMs + cfg.ackSnoozeMs
    }

    fun reset(): List<String> {
        val keys = tracked.values.filter { it.fired }.map { it.key }
        tracked.clear()
        lastNearMs.clear()
        return keys
    }

    fun evaluate(
        self: Node,
        others: List<Node>,
        roster: Map<Int, RosterEntry>,
        cfg: ProximityConfig,
        nowMs: Long,
    ): ProximityOutput {
        out.clear()
        seen.clear()
        val byId = HashMap<Int, Node>(others.size * 2)
        for (o in others) byId[o.id] = o

        fun isGuideId(id: Int): Boolean =
            id != 0 && (roster[id]?.isGuide == true || byId[id]?.isGuide == true || (id == self.id && self.isGuide))

        fun assigned(id: Int): Int {
            val g = roster[id]?.guideId ?: 0
            return if (isGuideId(g)) g else 0
        }

        fun name(id: Int, guide: Boolean): String {
            val n = roster[id]?.name?.trim().orEmpty()
            return n.ifEmpty { if (guide) "Guide $id" else "Member $id" }
        }

        fun limit(key: String, max: Double): Double =
            if (tracked[key]?.fired == true) max * cfg.clearFactor else max

        fun dist(a: Node, b: Node) = GeoMath.haversine(a.lat, a.lon, b.lat, b.lon)
        fun dir(a: Node, b: Node) = GeoMath.compass8(GeoMath.bearing(a.lat, a.lon, b.lat, b.lon))
        fun fresh(n: Node) = n.contactAgeMs <= cfg.lostTimeoutMs

        if (self.isGuide) {
            val monitored = others.filter { !it.isGuide && (assigned(it.id) == self.id || assigned(it.id) == 0) }
            for (m in monitored) {
                val mName = name(m.id, false)
                if (!fresh(m)) {
                    val sec = (m.contactAgeMs / 1000L).toInt()
                    report(AlertCondition(
                        "lost:${self.id}:${m.id}", AlertKind.GUIDE_LOST, self.id, m.id, Double.NaN,
                        "Guide alert: $mName", "No signal from $mName for ${sec}s",
                        "Guide alert. No signal from $mName for $sec seconds.",
                    ), cfg, nowMs)
                    continue
                }
                if (!self.hasFix || !m.hasFix) continue
                val key = "far:${self.id}:${m.id}"
                val d = dist(self, m)
                if (d > limit(key, cfg.guideMaxM)) {
                    val dirWord = dir(self, m)
                    report(AlertCondition(
                        key, AlertKind.GUIDE_FAR, self.id, m.id, d,
                        "Guide alert: $mName", "$mName is ${speakMeters(d)} m $dirWord (limit ${cfg.guideMaxM.toInt()} m)",
                        "Guide alert. $mName is ${speakMeters(d)} meters $dirWord of you.",
                    ), cfg, nowMs)
                }
            }
        } else {
            val myGuideId = assigned(self.id)
            val guide: Node? = if (myGuideId != 0) byId[myGuideId] else {
                val withFix = others.filter { it.isGuide && it.hasFix && fresh(it) }
                if (withFix.isNotEmpty() && self.hasFix) withFix.minByOrNull { dist(self, it) }
                else others.filter { it.isGuide }.minByOrNull { it.contactAgeMs }
            }
            if (guide != null) {
                val gName = name(guide.id, true)
                if (!fresh(guide)) {
                    report(AlertCondition(
                        "lost:${guide.id}:${self.id}", AlertKind.GUIDE_LOST, guide.id, self.id, Double.NaN,
                        "Lost guide signal", "No signal from your guide $gName for ${guide.contactAgeMs / 1000}s",
                        "Lost signal from your guide $gName.",
                    ), cfg, nowMs)
                } else if (self.hasFix && guide.hasFix) {
                    val key = "far:${guide.id}:${self.id}"
                    val d = dist(self, guide)
                    if (d > limit(key, cfg.guideMaxM)) {
                        val dirWord = dir(self, guide)
                        report(AlertCondition(
                            key, AlertKind.GUIDE_FAR, guide.id, self.id, d,
                            "Guide alert: regroup", "Your guide $gName is ${speakMeters(d)} m $dirWord",
                            "Guide alert. Your guide $gName is ${speakMeters(d)} meters $dirWord. Regroup.",
                        ), cfg, nowMs)
                    }
                }
            }
        }

        evaluateNearby(self, others, roster, cfg, nowMs, ::name, ::limit)

        // Clear alerts whose condition no longer holds.
        val it = tracked.values.iterator()
        while (it.hasNext()) {
            val t = it.next()
            if (t.key !in seen) {
                if (t.fired) out.cleared.add(t.key)
                it.remove()
            }
        }
        return out
    }

    private fun evaluateNearby(
        self: Node,
        others: List<Node>,
        roster: Map<Int, RosterEntry>,
        cfg: ProximityConfig,
        nowMs: Long,
        name: (Int, Boolean) -> String,
        limit: (String, Double) -> Double,
    ) {
        fun d(o: Node) = GeoMath.haversine(self.lat, self.lon, o.lat, o.lon)
        fun near(o: Node, maxM: Double): Boolean =
            o.contactAgeMs <= cfg.lostTimeoutMs && (if (self.hasFix && o.hasFix) d(o) <= maxM else o.nearByRadio)

        // Everyone this phone knows of: the roster and anyone heard.
        val known = HashSet<Int>()
        for (r in roster.keys) if (r != self.id) known.add(r)
        for (o in others) known.add(o.id)
        nearRequired = minOf(cfg.nearMin.coerceAtLeast(1), known.size)

        val aloneKey = "alone:${self.id}"
        val maxM = limit(aloneKey, cfg.peerMaxM) // a firing alert clears only well inside the limit
        var count = 0
        var close = 0
        var nearest: Node? = null
        for (o in others) {
            if (near(o, cfg.peerMaxM)) lastNearMs[o.id] = nowMs
            if (near(o, maxM)) count++
            if (near(o, 0.8 * cfg.peerMaxM)) close++
            if (self.hasFix && o.hasFix && o.contactAgeMs <= cfg.lostTimeoutMs &&
                (nearest == null || d(o) < d(nearest!!))) nearest = o
        }
        lastNearMs.keys.retainAll(others.mapTo(HashSet()) { it.id })
        nearCount = count
        nearClose = close

        // A guide alert on this phone already says "regroup": don't add a second one.
        val guideAlert = seen.any { it.startsWith("far:") || it.startsWith("lost:") }
        if (count < nearRequired && !guideAlert) {
            val need = nearRequired
            val limitM = cfg.peerMaxM.toInt()
            val what = if (count == 0) "Nobody near you" else "Only $count of $need near you"
            val who = when (count) { 0 -> "Nobody is"; 1 -> "Only one person is"; else -> "Only $count people are" }
            val n = nearest
            var detail = "Within $limitM m: $count, need $need."
            var spoken = "Nearby alert. $who within $limitM meters of you."
            if (n != null) {
                val m = speakMeters(d(n))
                val dir = GeoMath.compass8(GeoMath.bearing(self.lat, self.lon, n.lat, n.lon))
                val nName = name(n.id, n.isGuide)
                detail += " Nearest: $nName, $m m $dir."
                spoken += " Nearest is $nName, $m meters $dir."
            } else {
                spoken += " Regroup."
            }
            report(AlertCondition(
                aloneKey, AlertKind.ALONE, self.id, self.id, n?.let { d(it) } ?: Double.NaN,
                what, detail, spoken,
            ), cfg, nowMs)
        }

        fun guideCovers(id: Int) = "far:${self.id}:$id" in seen || "far:$id:${self.id}" in seen

        // A walking partner, still heard, who now has nobody near them. If this phone is
        // alone too, its own alert already says "regroup".
        if (self.hasFix && nearRequired > 0 && aloneKey !in seen) {
            for (x in others) {
                if (!x.hasFix || x.contactAgeMs > cfg.lostTimeoutMs) continue
                val key = "left:${x.id}"
                val wasNear = lastNearMs[x.id] ?: continue
                if (nowMs - wasNear > PARTNER_MS && key !in tracked) continue // not a partner
                if (guideCovers(x.id)) continue
                val maxM = limit(key, cfg.peerMaxM)
                var n = if (d(x) <= maxM) 1 else 0 // this phone
                for (o in others) {
                    if (o !== x && o.hasFix && o.contactAgeMs <= cfg.lostTimeoutMs &&
                        GeoMath.haversine(o.lat, o.lon, x.lat, x.lon) <= maxM) n++
                }
                if (n >= nearRequired) continue
                val xName = name(x.id, x.isGuide)
                val m = speakMeters(d(x))
                val dir = GeoMath.compass8(GeoMath.bearing(self.lat, self.lon, x.lat, x.lon))
                report(AlertCondition(
                    key, AlertKind.LEFT_ALONE, self.id, x.id, d(x),
                    "Left alone: $xName", "$xName, $m m $dir, has nobody within ${cfg.peerMaxM.toInt()} m",
                    "Nearby alert. $xName is alone, $m meters $dir.",
                ), cfg, nowMs)
            }
        }

        // Someone who was near when last heard, now silent.
        for (o in others) {
            if (o.contactAgeMs <= cfg.lostTimeoutMs) continue
            val wasNear = lastNearMs[o.id] ?: continue
            if (wasNear < nowMs - o.contactAgeMs - NEAR_SLACK_MS) continue
            if ("lost:${self.id}:${o.id}" in seen || "lost:${o.id}:${self.id}" in seen) continue // guide alert covers it
            val oName = name(o.id, o.isGuide)
            val sec = (o.contactAgeMs / 1000L).toInt()
            report(AlertCondition(
                "gone:${o.id}", AlertKind.NEAR_LOST, self.id, o.id, Double.NaN,
                "Lost contact: $oName", "$oName was near you; no signal for ${sec}s",
                "Nearby alert. Lost signal from $oName, who was near you.",
            ), cfg, nowMs)
        }
    }

    private fun report(c: AlertCondition, cfg: ProximityConfig, nowMs: Long) {
        if (!seen.add(c.key)) return
        val t = tracked.getOrPut(c.key) { ActiveAlert(c.key, c.kind) }
        t.cond = c
        t.confirm++
        val needed = if (c.kind == AlertKind.GUIDE_LOST || c.kind == AlertKind.NEAR_LOST) 1 else cfg.confirmTicks
        if (!t.fired) {
            if (t.confirm >= needed) {
                t.fired = true
                t.firstMs = nowMs
                t.lastFiredMs = nowMs
                out.fire.add(c)
            }
        } else if (!t.acknowledged(nowMs) && nowMs - t.lastFiredMs >= cfg.cooldownMs) {
            t.lastFiredMs = nowMs
            out.fire.add(c)
        }
    }
}
