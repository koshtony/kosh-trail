package com.koshtrail.kosh_trail.engine

import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import com.koshtrail.kosh_trail.alerts.Chime
import com.koshtrail.kosh_trail.alerts.Notifier
import com.koshtrail.kosh_trail.alerts.VoiceAlerts
import com.koshtrail.kosh_trail.ble.BlePacket
import com.koshtrail.kosh_trail.ble.MeshEngine
import com.koshtrail.kosh_trail.ble.PeerTable
import com.koshtrail.kosh_trail.ble.LongRange
import com.koshtrail.kosh_trail.ble.PeerView
import com.koshtrail.kosh_trail.geo.GeoMath
import com.koshtrail.kosh_trail.group.AlertKind
import com.koshtrail.kosh_trail.group.Node
import com.koshtrail.kosh_trail.group.ProximityConfig
import com.koshtrail.kosh_trail.group.ProximityEngine
import com.koshtrail.kosh_trail.group.RosterEntry
import com.koshtrail.kosh_trail.location.Fix
import com.koshtrail.kosh_trail.location.FusedLocationSource
import com.koshtrail.kosh_trail.location.LocationConfig
import com.koshtrail.kosh_trail.location.LocationSource
import com.koshtrail.kosh_trail.location.PlatformLocationSource
import com.koshtrail.kosh_trail.service.KoshTrailService
import com.koshtrail.kosh_trail.sim.Simulator
import com.koshtrail.kosh_trail.trail.BreadcrumbStore
import com.koshtrail.kosh_trail.trail.Gpx
import com.koshtrail.kosh_trail.trail.HikeMode
import com.koshtrail.kosh_trail.trail.TrailEngine
import com.koshtrail.kosh_trail.trail.TrailEvent
import com.koshtrail.kosh_trail.trail.TrailPoint
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Process-wide engine. Every piece of mutable engine state is confined to [dispatcher], a
 * serial view of Dispatchers.Default, so the hot path needs no locks. The foreground
 * service drives its lifecycle ([onServiceStarted] / [onServiceStopped]); Flutter talks to
 * it through FlutterBridge and receives throttled snapshots via [setListener].
 */
class KoshEngine private constructor(private val app: Context) {

    companion object {
        private const val TAG = "KoshTrailEngine"
        @Volatile private var instance: KoshEngine? = null

        fun get(context: Context): KoshEngine =
            instance ?: synchronized(this) {
                instance ?: KoshEngine(context.applicationContext).also { instance = it }
            }

        const val TICK_MS = 500L
        const val PROXIMITY_MS = 2_000L
        const val SIM_STEP_MS = 1_000L
        const val EMIT_MIN_MS = 1_000L
        const val EMIT_HEARTBEAT_MS = 2_000L
        const val URGENT_MIN_MS = 150L
        const val DB_FLUSH_MS = 15_000L
        const val DB_FLUSH_COUNT = 20
        const val ONGOING_MIN_MS = 5_000L
        const val PEER_PRUNE_MS = 2 * 60 * 60_000L
        /** A peer silent this long (or heard this weakly) means the link is fading. */
        const val FADING_AFTER_MS = 10_000L
        const val FADING_RSSI = -88
        /** Peers silent longer than this no longer keep the radio in fast mode. */
        const val FADING_MAX_MS = 5 * 60_000L
        /** Fast listening lasts at least this long once triggered (no flapping). */
        const val FAST_RADIO_HOLD_MS = 60_000L
        /** Nearby check without GPS: heard directly on the normal radio this recently counts as near. */
        const val NEAR_RADIO_MS = 20_000L
        const val ALERT_SPEAK_MAX = 2
        const val ROSTER_CHECK_MS = 2_000L
        /** How long a phone keeps telling the ended event's group that it is over. */
        const val CLOSING_MS = 10 * 60_000L
        /** An organiser's "ended" packet counts if heard within this window. */
        const val ENDED_FRESH_MS = 60_000L

        // Why the roster went away (shown by the UI).
        const val END_ENDED = "ended"     // the organiser ended it on this phone
        const val END_CLOSED = "closed"   // the organiser's "ended" broadcast reached this phone
        const val END_EXPIRED = "expired" // the event's end date passed
        const val END_LEFT = "left"       // this participant left

        const val MAX_TRAIL_NAME = 60
        const val SOURCE_MINE = "mine"     // recorded on this phone
        const val SOURCE_SHARED = "shared" // opened from a GPX file
    }

    @Suppress("OPT_IN_USAGE")
    val dispatcher = Dispatchers.Default.limitedParallelism(1)
    private val scope = CoroutineScope(SupervisorJob() + dispatcher)
    private val main = Handler(Looper.getMainLooper())

    private val store = ConfigStore(app)
    private var cfg: EngineConfig = store.load()
    private val db = BreadcrumbStore(app)
    private val trail = TrailEngine()
    private val peers = PeerTable()
    private val proximity = ProximityEngine()
    private val sim = Simulator()
    private val mesh = MeshEngine(app, peers)
    private val notifier by lazy { Notifier(app) }
    @Volatile private var voice: VoiceAlerts? = null

    private var location: LocationSource? = null
    private var locThread: HandlerThread? = null
    private var tickJob: Job? = null

    // ---- hike + fix state (engine thread) ----
    private var mode = HikeMode.IDLE
    private var hikeId = 0L
    private var tracking = false
    private var hasFix = false
    private var fixLat = Double.NaN
    private var fixLon = Double.NaN
    private var fixAlt = Double.NaN
    private var fixAcc = Float.NaN
    private var fixSpeed = 0f
    private var fixAtMs = 0L
    private var rawAcc = Float.NaN
    private var rawAtMs = 0L
    private var locationSourceName = "none"
    private var locationError: String? = null

    private val pending = ArrayList<BreadcrumbStore.Crumb>()
    private val pendingTrack = ArrayList<BreadcrumbStore.Crumb>()
    private var lastFlushMs = 0L

    // Saved trails
    /** Saved trail holding the current hike (0 = not saved yet). */
    private var savedTrailId = 0L
    /** Bumped whenever the saved-trails list changes, so the UI re-reads it. */
    private var libraryRev = 0
    /** One-off message for the UI (a trail opened from another app). */
    private var libraryMsg: String? = null
    private var libraryMsgAtMs = 0L

    private var rosterMap: Map<Int, RosterEntry> = emptyMap()
    private var simCast: List<RosterEntry> = emptyList()
    private val viewPool = ArrayList<PeerView>()
    private val views = ArrayList<PeerView>()
    private var lastProximityMs = 0L
    private var lastSimStepMs = 0L
    private var lowLatencyWanted = false
    private var fastRadioUntil = 0L
    private var longRangeWanted = false
    private var longRangeUntil = 0L

    // Roster lifecycle
    /** While > 0 (elapsedRealtime) this phone stays on the ended event's group to pass the news on. */
    private var closingUntilMs = 0L
    /** The ended event's group code, advertised on while [closingUntilMs] runs. */
    private var closingGroup = 0
    /** The roster's end date passed during a hike; it closes when the hike ends. */
    private var expiredPending = false
    /** Bumped whenever the engine changes the config on its own, so the UI re-reads it. */
    private var configRev = 0
    private var lastEnd: String? = null
    private var lastEndName = ""
    private var lastRosterCheckMs = 0L

    @Volatile private var listener: ((Map<String, Any?>) -> Unit)? = null
    private var dirty = true
    private var urgent = false
    private var lastEmitMs = 0L
    private var lastOngoingMs = 0L
    private var lastOngoingText = ""

    init {
        main.post { voice = VoiceAlerts(app).also { it.muted = cfg.muted } }
        scope.launch { restore() }
    }

    // ------------------------------------------------------------------ lifecycle

    private fun restore() {
        trail.thresholdM = cfg.offTrailM
        rebuildRoster()
        val savedMode = store.mode
        val savedHike = if (savedMode != HikeMode.IDLE) store.hikeId else store.lastHikeId
        if (savedHike > 0) {
            try {
                val h = db.loadHike(savedHike)
                trail.load(savedHike, h.lat, h.lon, h.alt, h.ts, h.count, h.off)
                val d = db.loadHike(savedHike, descent = true)
                trail.loadTrack(d.lat, d.lon, d.alt, d.ts, d.off, d.count)
                hikeId = savedHike
                mode = savedMode
                if (mode == HikeMode.DESCENT && !trail.beginDescent()) mode = HikeMode.PAUSED
                savedTrailId = db.savedIdForHike(savedHike)
                Log.i(TAG, "restored hike $hikeId (${trail.count} up, ${trail.trackCount} down, $mode)")
            } catch (t: Throwable) {
                Log.e(TAG, "restore failed", t)
                mode = HikeMode.IDLE
            }
        }
        val guide = store.guideTrailId
        if (guide > 0 && !loadGuide(guide)) store.guideTrailId = 0L
        if (cfg.simulation) sim.start(SystemClock.elapsedRealtime(), null, null, null)
        checkRoster(SystemClock.elapsedRealtime())
    }

    /** Called by KoshTrailService once it is in the foreground. */
    fun onServiceStarted() = post {
        if (tracking) return@post
        tracking = true
        startLocation()
        mesh.start(if (closingUntilMs > 0L) closingGroup else cfg.groupId, cfg.memberId)
        mesh.updateSelf(cfg.isGuide, hasFix, trail.offTrail, fixLat, fixLon)
        tickJob = scope.launch { loop() }
        markDirty(true)
    }

    fun onServiceStopped() = post {
        if (!tracking) return@post
        tracking = false
        tickJob?.cancel()
        tickJob = null
        location?.stop()
        location = null
        mesh.stop()
        if (closingUntilMs > 0L) {
            // Stopped before the news was passed on: there is no radio left to tell anyone.
            closingUntilMs = 0L
            mesh.setEnded(false)
            mesh.setIdentity(cfg.groupId, cfg.memberId)
        }
        flushDb()
        for (k in proximity.reset()) notifier.cancelAlert(k)
        notifier.cancelAlert(Notifier.OFF_TRAIL_KEY)
        markDirty(true)
    }

    private fun startLocation() {
        location?.stop()
        val src: LocationSource = if (FusedLocationSource.isAvailable(app)) {
            FusedLocationSource(app, dispatcher.asExecutor())
        } else {
            val t = locThread ?: HandlerThread("kt-loc").also { it.start(); locThread = it }
            PlatformLocationSource(app, t.looper)
        }
        locationSourceName = src.name
        val ok = src.start { fix -> post { onFix(fix) } }
        locationError = if (ok) null else "Location permission missing"
        location = if (ok) src else null
    }

    private suspend fun loop() {
        while (scope.isActive && tracking) {
            val now = SystemClock.elapsedRealtime()
            try {
                if (cfg.simulation && sim.enabled && now - lastSimStepMs >= SIM_STEP_MS) {
                    lastSimStepMs = now
                    onFix(sim.step(now, System.currentTimeMillis(), mode, trail))
                    if (hasFix) sim.updatePeers(now, fixLat, fixLon, simCast, peers)
                }
                if (now - lastRosterCheckMs >= ROSTER_CHECK_MS) {
                    lastRosterCheckMs = now
                    checkRoster(now)
                }
                if (now - lastProximityMs >= PROXIMITY_MS) {
                    lastProximityMs = now
                    runProximity(now)
                }
                if ((pending.isNotEmpty() || pendingTrack.isNotEmpty()) && now - lastFlushMs >= DB_FLUSH_MS) flushDb()
                updateOngoing(now)
                maybeEmit(now)
            } catch (t: Throwable) {
                Log.e(TAG, "tick failed", t)
            }
            delay(TICK_MS)
        }
    }

    // ------------------------------------------------------------------ fix pipeline

    private fun onFix(fix: Fix) {
        if (cfg.simulation != fix.simulated) return // real GPS is ignored while simulating
        val now = SystemClock.elapsedRealtime()
        rawAcc = fix.accuracyM
        rawAtMs = now
        if (fix.accuracyM > LocationConfig.MAX_ACCURACY_M) { markDirty(false); return }

        hasFix = true
        fixLat = fix.lat; fixLon = fix.lon; fixAlt = fix.alt
        fixAcc = fix.accuracyM; fixSpeed = fix.speedMps; fixAtMs = now

        val following = mode == HikeMode.ASCENT && trail.hasGuide
        val event = trail.evaluate(fix.lat, fix.lon, now, mode == HikeMode.DESCENT, following)
        when (mode) {
            HikeMode.ASCENT -> record(fix, following && trail.offTrail)
            HikeMode.DESCENT -> recordTrack(fix, trail.offTrail)
            else -> Unit
        }
        handleTrailEvent(event)
        mesh.updateSelf(cfg.isGuide, true, trail.offTrail, fixLat, fixLon)
        markDirty(event != TrailEvent.NONE)
    }

    private fun record(fix: Fix, offRoute: Boolean = false) {
        if (trail.addBreadcrumb(fix.lat, fix.lon, fix.alt, fix.wallTimeMs, offRoute)) {
            pending.add(BreadcrumbStore.Crumb(trail.count - 1, fix.lat, fix.lon, fix.alt, fix.wallTimeMs, fix.accuracyM, offRoute))
            if (pending.size >= DB_FLUSH_COUNT) flushDb()
        }
    }

    /** The way down as walked, flagged where it left the trail. */
    private fun recordTrack(fix: Fix, offTrail: Boolean) {
        if (trail.addTrackPoint(fix.lat, fix.lon, fix.alt, fix.wallTimeMs, offTrail)) {
            pendingTrack.add(BreadcrumbStore.Crumb(trail.trackCount - 1, fix.lat, fix.lon, fix.alt, fix.wallTimeMs, fix.accuracyM, offTrail))
            if (pendingTrack.size >= DB_FLUSH_COUNT) flushDb()
        }
    }

    private fun flushDb() {
        lastFlushMs = SystemClock.elapsedRealtime()
        if (hikeId <= 0) return
        if (pending.isNotEmpty()) {
            db.writeBatch(hikeId, ArrayList(pending))
            pending.clear()
        }
        if (pendingTrack.isNotEmpty()) {
            db.writeBatch(hikeId, ArrayList(pendingTrack), descent = true)
            pendingTrack.clear()
        }
    }

    private fun handleTrailEvent(e: TrailEvent) {
        when (e) {
            TrailEvent.OFF_TRAIL, TrailEvent.OFF_TRAIL_REMINDER -> {
                val phrase = trail.offTrailPhrase()
                voice?.announce(phrase, Chime.OFF_TRAIL)
                notifier.showAlert(Notifier.OFF_TRAIL_KEY, "Off trail", phrase, null)
            }
            TrailEvent.BACK_ON_TRAIL -> {
                voice?.announce("Back on trail.", Chime.ON_TRAIL)
                notifier.cancelAlert(Notifier.OFF_TRAIL_KEY)
            }
            TrailEvent.NONE -> Unit
        }
    }

    // ------------------------------------------------------------------ group

    private fun proximityConfig() = ProximityConfig(
        guideMaxM = cfg.guideMaxM, peerMaxM = cfg.peerMaxM, nearMin = cfg.nearMin,
    )

    private fun rebuildRoster() {
        val m = LinkedHashMap<Int, RosterEntry>()
        if (cfg.simulation) {
            simCast = sim.cast(cfg.memberId, cfg.isGuide, cfg.roster)
            for (e in simCast) m[e.id] = e
        } else simCast = emptyList()
        for (e in cfg.roster) m[e.id] = e
        rosterMap = m
        mesh.setAssignments(m.values.filter { it.guideId != 0 }.associate { it.id to it.guideId })
    }

    private fun runProximity(now: Long) {
        peers.prune(now, PEER_PRUNE_MS)
        if (closingUntilMs > 0L) return // the event is over: no group alerts while passing the news on
        peers.snapshot(views, viewPool)
        val pc = proximityConfig()
        val self = Node(cfg.memberId, cfg.isGuide, hasFix, fixLat, fixLon, 0L)
        val nodes = ArrayList<Node>(views.size)
        var nearLimit = false
        var fading = false
        var needLongRange = false
        for (v in views) {
            val age = now - v.originMs
            nodes.add(Node(v.id, v.isGuide, v.hasFix, v.lat, v.lon, age, now - v.normalMs < NEAR_RADIO_MS))
            // A guide and a member nearing the guide limit (the nearby check is handled below).
            if (hasFix && v.hasFix && v.isGuide != cfg.isGuide &&
                GeoMath.haversine(fixLat, fixLon, v.lat, v.lon) > 0.8 * pc.guideMaxM) nearLimit = true
            // Missed packets or a weak direct signal: listen continuously to catch the rest.
            if (!v.simulated) {
                if (age in FADING_AFTER_MS..FADING_MAX_MS) fading = true
                if (now - v.lastDirectMs < FADING_AFTER_MS && v.rssi < FADING_RSSI) fading = true
            }
            // Someone who sends long range went quiet on the normal radio: listen for it too.
            if (LongRange.wanted(v, now)) needLongRange = true
        }
        val out = proximity.evaluate(self, nodes, rosterMap, pc, now)
        // Nearby check: barely enough people well inside the near distance.
        if (proximity.nearClose < proximity.nearRequired) nearLimit = true
        for ((i, c) in out.fire.withIndex()) {
            if (i < ALERT_SPEAK_MAX) voice?.announce(c.spoken, Chime.GROUP)
            notifier.showAlert(c.key, c.title, c.detail,
                if (c.kind == AlertKind.ALONE) "Regrouped" else "Acknowledge")
        }
        if (out.fire.size > ALERT_SPEAK_MAX) {
            voice?.announce("Plus ${out.fire.size - ALERT_SPEAK_MAX} more group alerts.", Chime.NONE)
        }
        for (k in out.cleared) notifier.cancelAlert(k)
        if (out.fire.isNotEmpty() || out.cleared.isNotEmpty()) markDirty(true)

        if (needLongRange) longRangeUntil = now + FAST_RADIO_HOLD_MS
        if (nearLimit || fading || needLongRange || proximity.active.any { it.fired }) {
            fastRadioUntil = now + FAST_RADIO_HOLD_MS
        }
        val wantLow = now < fastRadioUntil
        val wantLongRange = now < longRangeUntil
        if (wantLow != lowLatencyWanted || wantLongRange != longRangeWanted) {
            lowLatencyWanted = wantLow
            longRangeWanted = wantLongRange
            mesh.setPreferredMode(wantLow, wantLongRange)
        }
        markDirty(false)
    }

    // ------------------------------------------------------------------ commands

    /** Runs [block] on the engine thread. */
    fun post(block: KoshEngine.() -> Unit) {
        scope.launch {
            try { block() } catch (t: Throwable) { Log.e(TAG, "command failed", t) }
        }
    }

    /** Runs [block] on the engine thread and hands the result to [reply] on the main thread. */
    fun <T> query(block: KoshEngine.() -> T, reply: (T?, Throwable?) -> Unit) {
        scope.launch {
            val r = runCatching { block() }
            main.post { reply(r.getOrNull(), r.exceptionOrNull()) }
        }
    }

    /** @return null on success, or a user-facing error. */
    fun startAscent(): String? {
        when (mode) {
            HikeMode.IDLE -> {
                hikeId = db.createHike(System.currentTimeMillis())
                trail.reset(hikeId)
                pending.clear()
                pendingTrack.clear()
                savedTrailId = 0L
                store.lastHikeId = 0L
                mode = HikeMode.ASCENT
                persistHike()
                voice?.announce("Ascent recording started.", Chime.ON_TRAIL)
            }
            HikeMode.PAUSED -> { mode = HikeMode.ASCENT; persistHike() }
            HikeMode.ASCENT -> return null
            HikeMode.DESCENT -> return "End the descent before recording a new ascent."
        }
        if (hasFix) {
            trail.evaluate(fixLat, fixLon, SystemClock.elapsedRealtime(), false, trail.hasGuide)
            record(Fix(fixLat, fixLon, fixAlt, fixAcc, fixSpeed, System.currentTimeMillis(), fixAtMs), trail.hasGuide && trail.offTrail)
        }
        markDirty(true)
        return null
    }

    fun pauseAscent(): String? {
        if (mode != HikeMode.ASCENT) return "Not recording."
        mode = HikeMode.PAUSED
        flushDb()
        persistHike()
        markDirty(true)
        return null
    }

    fun startDescent(): String? {
        if (mode != HikeMode.ASCENT && mode != HikeMode.PAUSED) return "Record an ascent first."
        flushDb()
        if (!trail.beginDescent()) return "Need at least two trail points before descending."
        mode = HikeMode.DESCENT
        persistHike()
        notifier.cancelAlert(Notifier.OFF_TRAIL_KEY)
        voice?.announce("Descent mode on. Follow your ascent path back to base.", Chime.ON_TRAIL)
        if (hasFix) {
            trail.evaluate(fixLat, fixLon, SystemClock.elapsedRealtime(), true)
            recordTrack(Fix(fixLat, fixLon, fixAlt, fixAcc, fixSpeed, System.currentTimeMillis(), fixAtMs), trail.offTrail)
        }
        markDirty(true)
        return null
    }

    fun endHike(): String? {
        if (mode == HikeMode.IDLE) return null
        flushDb()
        if (hikeId > 0) db.endHike(hikeId, System.currentTimeMillis())
        mode = HikeMode.IDLE
        trail.endDescent()
        trail.clearGuide()
        store.guideTrailId = 0L
        notifier.cancelAlert(Notifier.OFF_TRAIL_KEY)
        persistHike()
        store.lastHikeId = hikeId
        markDirty(true)
        return null
    }

    // ------------------------------------------------------------------ saved trails

    private fun upPoints(): List<TrailPoint> =
        List(trail.count) { TrailPoint(trail.lat[it], trail.lon[it], trail.alt[it], trail.ts[it], trail.off[it]) }

    private fun downPoints(): List<TrailPoint> =
        List(trail.trackCount) { TrailPoint(trail.tLat[it], trail.tLon[it], trail.tAlt[it], trail.tTs[it], trail.tOff[it]) }

    /** Saves the current (or last) hike to the library; saving again updates it. */
    fun saveTrail(name: String): String? {
        if (trail.count < 2) return "Nothing to save yet."
        flushDb()
        val clean = name.trim().take(MAX_TRAIL_NAME)
        if (clean.isEmpty()) return "Give the trail a name."
        savedTrailId = db.saveTrail(clean, hikeId, SOURCE_MINE, trail.ts[0], upPoints(), downPoints())
        libraryChanged(null)
        return null
    }

    fun listTrails(): List<Map<String, Any?>> = db.listTrails().map { it.toMap() }

    /** Points for a preview: up and down as [lat, lon, alt]*, off flags as bytes. */
    fun trailDetail(id: Long): Map<String, Any?> {
        val up = db.trailPoints(id)
        val down = db.trailPoints(id, down = true)
        fun pack(p: List<TrailPoint>) = DoubleArray(p.size * 3).also { a ->
            p.forEachIndexed { i, t -> a[i * 3] = t.lat; a[i * 3 + 1] = t.lon; a[i * 3 + 2] = t.alt }
        }
        return mapOf(
            "id" to id,
            "up" to pack(up), "upOff" to ByteArray(up.size) { if (up[it].off) 1 else 0 },
            "down" to pack(down), "downOff" to ByteArray(down.size) { if (down[it].off) 1 else 0 },
        )
    }

    fun renameTrail(id: Long, name: String): String? {
        val clean = name.trim().take(MAX_TRAIL_NAME)
        if (clean.isEmpty()) return "Give the trail a name."
        db.renameTrail(id, clean)
        if (trail.guideId == id) trail.guideName = clean
        libraryChanged(null)
        return null
    }

    fun deleteTrail(id: Long): String? {
        db.deleteTrail(id)
        if (trail.guideId == id) stopFollowing()
        if (savedTrailId == id) savedTrailId = 0L
        libraryChanged(null)
        return null
    }

    private fun loadGuide(id: Long): Boolean {
        val info = db.trailInfo(id) ?: return false
        val pts = db.trailPoints(id)
        if (pts.size < 2) return false
        trail.setGuide(id, info.name, DoubleArray(pts.size) { pts[it].lat }, DoubleArray(pts.size) { pts[it].lon },
            DoubleArray(pts.size) { pts[it].alt }, pts.size)
        return true
    }

    /** Follows a saved trail: on the way up, leaving it raises off-trail alerts. */
    fun followTrail(id: Long): String? {
        if (mode == HikeMode.DESCENT) return "Finish the descent first."
        if (!loadGuide(id)) return "That trail is empty or gone."
        store.guideTrailId = id
        notifier.cancelAlert(Notifier.OFF_TRAIL_KEY)
        if (hasFix) trail.evaluate(fixLat, fixLon, SystemClock.elapsedRealtime(), false, mode == HikeMode.ASCENT)
        voice?.announce("Following ${trail.guideName}.", Chime.ON_TRAIL)
        markDirty(true)
        return null
    }

    fun stopFollowing(): String? {
        trail.clearGuide()
        store.guideTrailId = 0L
        if (mode != HikeMode.DESCENT) notifier.cancelAlert(Notifier.OFF_TRAIL_KEY)
        if (hasFix) trail.evaluate(fixLat, fixLon, SystemClock.elapsedRealtime(), mode == HikeMode.DESCENT)
        markDirty(true)
        return null
    }

    /** Writes the trail as a GPX file for sharing. @return the file and the trail's info. */
    fun exportTrail(id: Long, dir: File): Pair<File, BreadcrumbStore.SavedTrail>? {
        val info = db.trailInfo(id) ?: return null
        val gpx = Gpx.write(info.name, db.trailPoints(id), db.trailPoints(id, down = true))
        dir.mkdirs()
        dir.listFiles()?.forEach { it.delete() } // only the latest share is kept
        val base = info.name.replace(Regex("[^A-Za-z0-9._ -]"), "").trim().replace(' ', '-').ifEmpty { "trail" }
        val f = File(dir, "${base.take(40)}.gpx")
        f.writeText(gpx)
        return f to info
    }

    /** Adds a GPX file's trail to the library. @return the new trail's id and name. */
    fun importGpx(text: String, fileName: String?, announce: Boolean): Pair<Long, String> {
        val g = Gpx.parse(text) ?: throw IllegalArgumentException("No trail found in this file.")
        val fromFile = fileName?.substringBeforeLast('.')?.trim()?.takeIf { it.isNotEmpty() }
        val name = (g.name ?: fromFile ?: "Shared trail").trim().take(MAX_TRAIL_NAME)
        val id = db.saveTrail(name, 0L, SOURCE_SHARED, g.up.firstOrNull { it.ts > 0 }?.ts ?: 0L, g.up, g.down)
        libraryChanged(if (announce) "Trail added: $name" else null)
        return id to name
    }

    private fun libraryChanged(msg: String?) {
        libraryRev++
        libraryMsg = msg
        libraryMsgAtMs = if (msg == null) 0L else SystemClock.elapsedRealtime()
        markDirty(true)
    }

    /** Shows [msg] in the app (e.g. a shared file that could not be read). */
    fun libraryNotice(msg: String) = libraryChanged(msg)

    private fun persistHike() {
        store.mode = mode
        store.hikeId = if (mode == HikeMode.IDLE) 0L else hikeId
    }

    private fun updateConfig(c: EngineConfig) {
        cfg = c
        store.save(c)
        markDirty(true)
    }

    fun setOffTrailThreshold(m: Double) {
        trail.thresholdM = m
        updateConfig(cfg.copy(offTrailM = trail.thresholdM))
    }

    fun setGuideMax(m: Double) =
        updateConfig(cfg.copy(guideMaxM = m.coerceIn(EngineConfig.MIN_GROUP_DIST, EngineConfig.MAX_GROUP_DIST)))

    fun setPeerMax(m: Double) =
        updateConfig(cfg.copy(peerMaxM = m.coerceIn(EngineConfig.MIN_GROUP_DIST, EngineConfig.MAX_GROUP_DIST)))

    fun setNearMin(min: Int) =
        updateConfig(cfg.copy(nearMin = min.coerceIn(EngineConfig.MIN_NEAR, EngineConfig.MAX_NEAR)))

    fun setMuted(muted: Boolean) {
        voice?.muted = muted
        updateConfig(cfg.copy(muted = muted))
    }

    fun setSimulation(on: Boolean) {
        if (on == cfg.simulation) return
        updateConfig(cfg.copy(simulation = on))
        val now = SystemClock.elapsedRealtime()
        if (on) {
            sim.start(now, fixLat.takeIf { hasFix }, fixLon.takeIf { hasFix }, fixAlt.takeIf { hasFix })
        } else {
            sim.stop()
            peers.removeSimulated()
            hasFix = false
        }
        rebuildRoster()
        for (k in proximity.reset()) notifier.cancelAlert(k)
    }

    fun setSimDrift(on: Boolean) {
        sim.manualDrift = on
        markDirty(true)
    }

    fun setIdentity(groupId: Int, memberId: Int, isGuide: Boolean, name: String): String? {
        if (groupId !in 1..0xFFFF) return "Group code must be 1-65535."
        if (memberId !in BlePacket.MIN_MEMBER_ID..BlePacket.MAX_MEMBER_ID) return "Member number must be 1-254."
        val groupChanged = groupId != cfg.groupId || memberId != cfg.memberId
        if (closingUntilMs > 0L) { closingUntilMs = 0L; mesh.setEnded(false) }
        updateConfig(cfg.copy(groupId = groupId, memberId = memberId, isGuide = isGuide, myName = name.take(32)))
        if (groupChanged) {
            peers.clear()
            for (k in proximity.reset()) notifier.cancelAlert(k)
        }
        mesh.setIdentity(groupId, memberId)
        mesh.updateSelf(isGuide, hasFix, trail.offTrail, fixLat, fixLon)
        rebuildRoster()
        return null
    }

    /**
     * Replaces the roster. [meta] (name, rosterId, organiserId, validUntilMs, owner) switches
     * the phone to that event; codes of events that ended here, or past their end date, are refused.
     */
    fun setRoster(raw: Any?, meta: Any?): String? {
        var next = cfg.copy(roster = parseRoster(raw))
        val m = meta as? Map<*, *>
        if (m != null) {
            val id = (m["rosterId"] as? Number)?.toLong() ?: 0L
            val until = (m["validUntilMs"] as? Number)?.toLong() ?: 0L
            if (id != 0L && id in cfg.revokedRosters) return "This event has ended. Ask the organiser for a new roster."
            if (until in 1..System.currentTimeMillis()) return "This roster has expired. Ask the organiser for a new one."
            next = next.copy(
                rosterId = id,
                rosterName = (m["name"] as? String)?.trim()?.take(48).orEmpty(),
                organiserId = (m["organiserId"] as? Number)?.toInt() ?: 0,
                validUntilMs = until,
                rosterOwner = m["owner"] == true,
            )
        }
        if (next.rosterId != cfg.rosterId) {
            expiredPending = false
            if (closingUntilMs > 0L) { closingUntilMs = 0L; mesh.setEnded(false) }
        }
        updateConfig(next)
        rebuildRoster()
        return null
    }

    /**
     * Organiser: ends the event and deletes the roster on this phone for good. With
     * [tellNearby] the phone also advertises "ended" on the event's group for [CLOSING_MS],
     * starting monitoring for that if it was off, so phones in range close the roster too.
     */
    fun endEvent(tellNearby: Boolean): String? {
        if (cfg.rosterId == 0L) return "There is no roster to end."
        if (!cfg.rosterOwner) return "Only the organiser can end the event."
        closeRoster(END_ENDED, broadcast = tellNearby, revoke = true)
        if (tellNearby && !tracking) {
            KoshTrailService.start(app)?.let { err ->
                closingUntilMs = 0L
                mesh.setEnded(false)
                mesh.setIdentity(cfg.groupId, cfg.memberId)
                markDirty(true)
                return "Event ended on this phone, but nearby phones were not told: $err"
            }
        }
        return null
    }

    /** Participant: leaves the event on this phone only; the code can be imported again. */
    fun leaveEvent(): String? {
        if (cfg.rosterId == 0L) return null
        closeRoster(END_LEFT, broadcast = false, revoke = false)
        return null
    }

    /**
     * Drops the roster and moves the phone to a fresh random group code, so it stops
     * hearing and being heard by the event's group. With [revoke] the event's code is refused
     * from then on. With [broadcast] (monitoring must be on) the phone keeps advertising on the
     * old group for [CLOSING_MS] with the "ended" flag, so phones in range (and those they relay
     * to) close the roster too. Without monitoring the radio is off: the caller starts it, and
     * [onServiceStarted] joins [closingGroup].
     */
    private fun closeRoster(reason: String, broadcast: Boolean, revoke: Boolean) {
        val oldGroup = cfg.groupId
        lastEndName = cfg.rosterName
        lastEnd = reason
        val revoked = if (revoke && cfg.rosterId != 0L) {
            (cfg.revokedRosters + cfg.rosterId).distinct().takeLast(EngineConfig.MAX_REVOKED)
        } else cfg.revokedRosters
        expiredPending = false
        configRev++
        updateConfig(cfg.copy(
            roster = emptyList(), rosterId = 0L, rosterName = "", organiserId = 0, validUntilMs = 0L,
            rosterOwner = false, revokedRosters = revoked, groupId = ConfigStore.randomGroupCode(oldGroup),
        ))
        peers.clear()
        for (k in proximity.reset()) notifier.cancelAlert(k)
        rebuildRoster()
        if (broadcast) {
            closingGroup = oldGroup
            closingUntilMs = SystemClock.elapsedRealtime() + CLOSING_MS
            mesh.setEnded(true)
            mesh.setIdentity(oldGroup, cfg.memberId)
        } else {
            closingUntilMs = 0L
            mesh.setEnded(false)
            mesh.setIdentity(cfg.groupId, cfg.memberId)
        }
        when (reason) {
            END_EXPIRED -> voice?.announce("The event has ended. Group alerts are off.", Chime.GROUP)
            END_CLOSED -> voice?.announce("The organiser ended the event. Group alerts are off.", Chime.GROUP)
        }
        markDirty(true)
    }

    private fun finishClosing() {
        closingUntilMs = 0L
        mesh.setEnded(false)
        mesh.setIdentity(cfg.groupId, cfg.memberId)
        peers.clear()
        markDirty(true)
        // Nothing left to monitor unless a hike is still running.
        if (mode == HikeMode.IDLE && tracking) KoshTrailService.stop(app)
    }

    /** End date, the organiser's "ended" broadcast, and the end of the pass-it-on window. */
    private fun checkRoster(now: Long) {
        if (closingUntilMs > 0L && now >= closingUntilMs) finishClosing()
        if (cfg.rosterId == 0L) return
        if (cfg.validUntilMs > 0L && System.currentTimeMillis() > cfg.validUntilMs) {
            if (mode == HikeMode.IDLE) {
                closeRoster(END_EXPIRED, broadcast = false, revoke = true)
            } else if (!expiredPending) {
                // Never pull group alerts out from under a hike: close when it ends.
                expiredPending = true
                markDirty(true)
            }
            return
        }
        if (!cfg.rosterOwner && cfg.organiserId != 0) {
            val organiser = peers.peers[cfg.organiserId]
            if (organiser != null && organiser.ended && now - organiser.lastRxMs <= ENDED_FRESH_MS) {
                closeRoster(END_CLOSED, broadcast = tracking, revoke = true)
            }
        }
    }

    fun acknowledge(key: String?) {
        val now = SystemClock.elapsedRealtime()
        val pc = proximityConfig()
        if (key == null || key == "all") {
            proximity.acknowledgeAll(now, pc)
            for (a in proximity.active) if (a.fired) notifier.cancelAlert(a.key)
        } else if (proximity.acknowledge(key, now, pc)) {
            notifier.cancelAlert(key)
        }
        markDirty(true)
    }

    fun testVoice() {
        voice?.announce("Voice check. kosh-trail alerts are working.", Chime.GROUP, force = true)
    }

    fun setDisclosureAccepted(v: Boolean) = updateConfig(cfg.copy(disclosureAccepted = v))
    fun setThemeMode(v: String) = updateConfig(cfg.copy(themeMode = v))

    val isTracking: Boolean get() = tracking
    val ttsReady: Boolean get() = voice?.ready == true
    val ttsFailed: Boolean get() = voice?.failed == true
    fun configMap(): Map<String, Any?> {
        checkRoster(SystemClock.elapsedRealtime())
        return cfg.toMap()
    }
    /** New points since [from] (ascent) and [trackFrom] (walked descent); the followed route when [guide]. */
    fun trailFrom(from: Int, trackFrom: Int = 0, guide: Boolean = false): Map<String, Any?> = mapOf(
        "epoch" to trail.epoch,
        "from" to from.coerceIn(0, trail.count),
        "points" to trail.exportFrom(from),
        "off" to trail.exportOffFrom(from),
        "trackFrom" to trackFrom.coerceIn(0, trail.trackCount),
        "track" to trail.exportTrackFrom(trackFrom),
        "trackOff" to trail.exportTrackOffFrom(trackFrom),
        "guideId" to trail.guideId,
        "guide" to (if (guide) trail.exportGuide() else null),
    )

    // ------------------------------------------------------------------ snapshots

    fun setListener(l: ((Map<String, Any?>) -> Unit)?) {
        listener = l
        if (l != null) post { emit(SystemClock.elapsedRealtime()) }
    }

    /** Detaches [l] only if it is still the listener (a newer screen may have replaced it). */
    fun clearListener(l: (Map<String, Any?>) -> Unit) {
        if (listener === l) listener = null
    }

    private fun markDirty(isUrgent: Boolean) {
        dirty = true
        if (isUrgent) urgent = true
        val now = SystemClock.elapsedRealtime()
        if (!tracking || (urgent && now - lastEmitMs >= URGENT_MIN_MS)) emit(now)
    }

    private fun maybeEmit(now: Long) {
        val since = now - lastEmitMs
        if ((dirty && since >= EMIT_MIN_MS) || since >= EMIT_HEARTBEAT_MS || (urgent && since >= URGENT_MIN_MS)) emit(now)
    }

    private fun emit(now: Long) {
        dirty = false
        urgent = false
        lastEmitMs = now
        val l = listener ?: return
        val snap = buildSnapshot(now)
        main.post { l(snap) }
    }

    private fun d(x: Double): Double? = if (x.isNaN() || x.isInfinite()) null else x

    private fun buildSnapshot(now: Long): Map<String, Any?> {
        peers.snapshot(views, viewPool)
        if (closingUntilMs > 0L) views.clear() // the ended event's phones, not a group to show
        val peerList = ArrayList<Map<String, Any?>>(views.size + rosterMap.size)
        val seenIds = HashSet<Int>()
        for (v in views) {
            seenIds.add(v.id)
            val r = rosterMap[v.id]
            val dist = if (hasFix && v.hasFix) GeoMath.haversine(fixLat, fixLon, v.lat, v.lon) else Double.NaN
            val brg = if (hasFix && v.hasFix) GeoMath.bearing(fixLat, fixLon, v.lat, v.lon) else Double.NaN
            peerList.add(mapOf(
                "id" to v.id,
                "name" to (r?.name ?: ""),
                "guide" to v.isGuide,
                "guideId" to (r?.guideId ?: 0),
                "hasFix" to v.hasFix,
                "lat" to d(v.lat), "lon" to d(v.lon),
                "distM" to d(dist), "bearing" to d(brg),
                "ageMs" to (now - v.originMs),
                "hops" to v.hops,
                "rssi" to v.rssi,
                "alert" to v.alert,
                "sim" to v.simulated,
                "lr" to LongRange.capable(v, now),
                "lrHeard" to LongRange.heard(v, now),
                "seen" to true,
            ))
        }
        for (r in rosterMap.values) {
            if (r.id == cfg.memberId || r.id in seenIds) continue
            peerList.add(mapOf(
                "id" to r.id, "name" to r.name, "guide" to r.isGuide, "guideId" to r.guideId,
                "hasFix" to false, "seen" to false,
            ))
        }
        val alerts = ArrayList<Map<String, Any?>>()
        for (a in proximity.active) {
            if (!a.fired) continue
            alerts.add(mapOf(
                "key" to a.key, "kind" to a.kind.wire, "title" to a.cond.title, "detail" to a.cond.detail,
                "a" to a.cond.a, "b" to a.cond.b, "distM" to d(a.cond.distanceM),
                "sinceMs" to (now - a.firstMs), "acked" to a.acknowledged(now),
            ))
        }
        return mapOf(
            "v" to 1,
            "tracking" to tracking,
            "mode" to mode.wire,
            "sim" to cfg.simulation,
            "simDrift" to sim.manualDrift,
            "muted" to cfg.muted,
            "fix" to mapOf(
                "has" to hasFix,
                "lat" to d(fixLat), "lon" to d(fixLon), "alt" to d(fixAlt),
                "acc" to d(fixAcc.toDouble()), "speed" to fixSpeed.toDouble(),
                "ageMs" to (if (hasFix) now - fixAtMs else null),
                "rawAcc" to d(rawAcc.toDouble()),
                "weak" to (now - rawAtMs < 15_000L && rawAcc > LocationConfig.MAX_ACCURACY_M),
                "source" to locationSourceName,
                "error" to locationError,
            ),
            "trail" to mapOf(
                "epoch" to trail.epoch,
                "count" to trail.count,
                "lengthM" to trail.lengthM,
                "gainM" to trail.elevationGainM,
                "descentReady" to trail.descentReady,
                "track" to trail.trackCount,
                "trackM" to trail.trackLengthM,
                "guideId" to trail.guideId,
                "guideName" to trail.guideName,
                "guideCount" to trail.guideCount,
                "guideM" to trail.guideLengthM,
                "toEndM" to d(trail.toEndM),
                "savedId" to savedTrailId,
            ),
            "library" to mapOf(
                "rev" to libraryRev,
                "msg" to libraryMsg,
                "msgAgeMs" to (if (libraryMsg != null) now - libraryMsgAtMs else null),
            ),
            "dev" to mapOf(
                "offTrail" to trail.offTrail,
                "deviationM" to d(trail.deviationM),
                "rejoinBearing" to d(trail.rejoinBearingDeg),
                "distToBaseM" to d(trail.distToBaseM),
                "nearestLat" to d(trail.nearestLat),
                "nearestLon" to d(trail.nearestLon),
            ),
            "peers" to peerList,
            "alerts" to alerts,
            "ble" to mapOf(
                "status" to mesh.status.wire,
                "adv" to mesh.advertising,
                "scan" to mesh.scanning,
                "mode" to mesh.mode.wire,
                "rx" to peers.rxPackets.get(),
                "tx" to mesh.txPackets,
                "relayed" to mesh.relayedPackets,
                "lr" to mesh.longRangeSupported,
                "lrAdv" to mesh.longRangeSending,
                "lrScan" to mesh.longRangeListening,
                "lastRxAgeMs" to (if (peers.lastRxMs > 0) now - peers.lastRxMs else null),
                "error" to mesh.lastError,
            ),
            "roster" to mapOf(
                "rev" to configRev,
                "id" to cfg.rosterId,
                "expiredPending" to expiredPending,
                "closingLeftMs" to (if (closingUntilMs > 0L) (closingUntilMs - now).coerceAtLeast(0L) else null),
                "lastEnd" to lastEnd,
                "lastEndName" to lastEndName,
            ),
            "cfg" to mapOf(
                "offTrailM" to cfg.offTrailM,
                "guideMaxM" to cfg.guideMaxM,
                "peerMaxM" to cfg.peerMaxM,
                "groupId" to cfg.groupId,
                "memberId" to cfg.memberId,
                "isGuide" to cfg.isGuide,
            ),
        )
    }

    private fun updateOngoing(now: Long) {
        if (now - lastOngoingMs < ONGOING_MIN_MS) return
        val text = ongoingText(now)
        if (text == lastOngoingText) return
        lastOngoingMs = now
        lastOngoingText = text
        notifier.updateOngoing(text)
    }

    fun ongoingText(now: Long = SystemClock.elapsedRealtime()): String {
        val sb = StringBuilder()
        if (cfg.simulation) sb.append("[SIM] ")
        if (closingUntilMs > 0L) return sb.append("Event ended · telling nearby phones").toString()
        when (mode) {
            HikeMode.IDLE -> sb.append("Group monitoring")
            HikeMode.ASCENT -> if (trail.hasGuide) {
                sb.append("Following · ")
                if (trail.offTrail) sb.append("OFF TRAIL ").append(trail.deviationM.toInt()).append(" m")
                else sb.append("On trail")
                if (!trail.toEndM.isNaN()) sb.append(" · ").append(km(trail.toEndM)).append(" to the end")
            } else {
                sb.append("Ascent recording · ").append(km(trail.lengthM))
            }
            HikeMode.PAUSED -> sb.append("Ascent paused · ").append(km(trail.lengthM))
            HikeMode.DESCENT -> {
                sb.append("Descent · ")
                if (trail.offTrail) sb.append("OFF TRAIL ").append(trail.deviationM.toInt()).append(" m")
                else sb.append("On trail")
                if (!trail.distToBaseM.isNaN()) sb.append(" · ").append(km(trail.distToBaseM)).append(" to base")
            }
        }
        var fresh = 0
        val lostMs = proximityConfig().lostTimeoutMs
        for (p in peers.peers.values) if (now - p.originMs <= lostMs) fresh++
        sb.append(" · ").append(fresh).append(if (fresh == 1) " peer" else " peers")
        val alerts = proximity.active.count { it.fired }
        if (alerts > 0) sb.append(" · ⚠ ").append(alerts).append(if (alerts == 1) " alert" else " alerts")
        if (!hasFix) sb.append(" · waiting for GPS")
        return sb.toString()
    }

    private fun km(m: Double): String =
        if (m < 1000) "${m.toInt()} m" else String.format(java.util.Locale.US, "%.2f km", m / 1000.0)
}
