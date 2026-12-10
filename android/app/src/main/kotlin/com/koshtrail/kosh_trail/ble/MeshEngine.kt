package com.koshtrail.kosh_trail.ble

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertisingSet
import android.bluetooth.le.AdvertisingSetCallback
import android.bluetooth.le.AdvertisingSetParameters
import android.bluetooth.le.BluetoothLeAdvertiser
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.ParcelUuid
import android.os.SystemClock
import android.util.Log

/**
 * BLE "mesh": every phone is simultaneously a Peripheral (non-connectable advertiser) and
 * a Central (hardware-filtered scanner). Each update slot broadcasts either this phone's
 * own 13-byte packet or a relay of a fresh peer packet (hops + 1), so a member out of
 * direct range of the guide can still be reported through members in between.
 *
 * Long range (LE Coded PHY), on phones that have it: a second advertising set sends the same
 * packets on long range all the time, and this phone's own packet says so. Listening on long
 * range is added to the scan only while [LongRange] asks for it (someone who sends it has
 * gone quiet on the normal radio) and only on top of continuous scanning, so normal
 * listening keeps at least the everyday (balanced) share of the radio.
 *
 * All Bluetooth control runs on the dedicated "kt-ble" HandlerThread. Scan results arrive
 * on the main looper (platform behaviour) and are decoded in place into [PeerTable] with
 * no intermediate allocations, so the main thread cost is a few microseconds per packet.
 */
class MeshEngine(context: Context, private val peers: PeerTable) {

    companion object {
        private const val TAG = "KoshTrailMesh"
        /** Custom 128-bit service UUID ("kosh-trail mesh"); not a SIG base-UUID alias. */
        val SERVICE_UUID: ParcelUuid = ParcelUuid.fromString("6b6f7368-2d74-7261-696c-6d6573680001")
        /** Own packet every 2 slots -> refreshed every 2.5 s; relays use the other slots. */
        const val SLOT_MS = 1_250L
        const val MAX_RELAY_HOPS = 2
        const val RELAY_MAX_AGE_MS = 12_000L
        /** Positions up to this old still count when working out who is at the edge. */
        const val REF_MAX_AGE_MS = 60_000L
        /** Long scans are restarted defensively; filtered scans are exempt from the 30 min downgrade. */
        const val SCAN_REFRESH_MS = 20 * 60_000L
        const val MODE_SWITCH_MIN_MS = 30_000L
        const val RETRY_MS = 5_000L
        /** Android allows 5 scan starts per 30 s per app; stay under it. */
        private const val SCAN_STARTS_PER_WINDOW = 4
        private const val SCAN_WINDOW_MS = 30_000L
    }

    enum class Mode(val wire: String) { LOW_LATENCY("low_latency"), BALANCED("balanced") }

    enum class Status(val wire: String) {
        OFF("off"), UNSUPPORTED("unsupported"), NO_PERMISSION("no_permission"),
        BT_DISABLED("bt_disabled"), STARTING("starting"), ACTIVE("active"), ERROR("error"),
    }

    private val app = context.applicationContext
    private val thread = HandlerThread("kt-ble").apply { start() }
    private val handler = Handler(thread.looper)

    @Volatile var status = Status.OFF; private set
    @Volatile var advertising = false; private set
    @Volatile var scanning = false; private set
    @Volatile var mode = Mode.BALANCED; private set
    @Volatile var lastError: String? = null; private set
    @Volatile var txPackets = 0L; private set
    @Volatile var relayedPackets = 0L; private set
    /** This phone can send and hear long range; null until Bluetooth has been on. */
    @Volatile var longRangeSupported: Boolean? = null; private set
    @Volatile var longRangeSending = false; private set
    @Volatile var longRangeListening = false; private set

    // Identity: written on kt-ble, read by the scan callback on main.
    @Volatile private var groupId = 0
    @Volatile private var selfId = 0

    // Own state, written by the engine thread.
    private val selfLock = Any()
    private var selfGuide = false
    private var selfHasFix = false
    private var selfAlert = false
    private var selfEnded = false
    private var selfLat = 0.0
    private var selfLon = 0.0

    // kt-ble confined state.
    private var running = false
    private var advertiser: BluetoothLeAdvertiser? = null
    private var scanner: BluetoothLeScanner? = null
    private var advSet: AdvertisingSet? = null
    private var advStarting = false
    private var scanStartedAt = 0L
    private val scanStarts = LongArray(SCAN_STARTS_PER_WINDOW)
    private var scanStartIdx = 0
    private var lastModeSwitch = 0L
    private var wantMode = Mode.BALANCED
    private var wantLongRange = false
    /** Long-range listening as last applied by [maybeSwitchMode]. */
    private var codedOn = false
    private var lrSet: AdvertisingSet? = null
    private var lrStarting = false
    private var lrCallback: AdvertisingSetCallback? = null
    /** This phone refused long range once: don't retry until the next start. */
    private var lrAdvBroken = false
    private var codedScanBroken = false
    private var slot = 0L
    private val relayPicker = RelayPicker()
    private val relayPool = ArrayList<RelayPicker.Member>()

    /** Member id -> assigned guide id, from the roster (read on kt-ble). */
    @Volatile private var assignments: Map<Int, Int> = emptyMap()
    private var lastRetry = 0L
    private val payload = ByteArray(BlePacket.SIZE)
    private var receiverRegistered = false

    // ---------------------------------------------------------------- public API

    fun start(group: Int, self: Int) {
        handler.post {
            groupId = group
            selfId = self
            running = true
            lrAdvBroken = false
            codedScanBroken = false
            registerStateReceiver()
            startInternal()
            handler.removeCallbacks(tick)
            handler.postDelayed(tick, SLOT_MS)
        }
    }

    fun stop() {
        handler.post {
            running = false
            handler.removeCallbacks(tick)
            stopScan()
            stopAdvertising()
            unregisterStateReceiver()
            status = Status.OFF
        }
    }

    /** Group or member number changed: re-filter the scan (the filter carries groupId). */
    fun setIdentity(group: Int, self: Int) {
        handler.post {
            if (group == groupId && self == selfId) return@post
            groupId = group
            selfId = self
            if (running) { stopScan(); startScan() }
        }
    }

    fun updateSelf(isGuide: Boolean, hasFix: Boolean, alert: Boolean, lat: Double, lon: Double) {
        synchronized(selfLock) {
            selfGuide = isGuide; selfHasFix = hasFix; selfAlert = alert; selfLat = lat; selfLon = lon
        }
    }

    /** Roster assignments (member id -> guide id), so relays know whose guide is whose. */
    fun setAssignments(memberToGuide: Map<Int, Int>) {
        assignments = memberToGuide
    }

    /** Marks this phone's own packet "event ended" (sent while it tells nearby phones). */
    fun setEnded(ended: Boolean) {
        synchronized(selfLock) { selfEnded = ended }
    }

    /** Adaptive listening: continuous scanning while alerts are live, someone is near a
     *  limit, or a signal is fading; [longRange] adds long-range listening on top of
     *  continuous scanning. The advert itself always runs at the fast interval. */
    fun setPreferredMode(lowLatency: Boolean, longRange: Boolean = false) {
        handler.post {
            wantMode = if (lowLatency) Mode.LOW_LATENCY else Mode.BALANCED
            wantLongRange = longRange
            maybeSwitchMode()
        }
    }

    fun release() {
        stop()
        thread.quitSafely()
    }

    // ---------------------------------------------------------------- lifecycle

    private fun adapter(): BluetoothAdapter? =
        (app.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    private fun granted(p: String) = app.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    private fun hasPermissions(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
            granted(Manifest.permission.BLUETOOTH_SCAN) && granted(Manifest.permission.BLUETOOTH_ADVERTISE)
        else granted(Manifest.permission.ACCESS_FINE_LOCATION)

    private fun startInternal() {
        if (!running) return
        val a = adapter()
        when {
            a == null || !app.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE) -> {
                status = Status.UNSUPPORTED; return
            }
            !hasPermissions() -> { status = Status.NO_PERMISSION; return }
            !a.isEnabled -> { status = Status.BT_DISABLED; return }
        }
        status = Status.STARTING
        scanner = a.bluetoothLeScanner
        advertiser = a.bluetoothLeAdvertiser
        longRangeSupported = try {
            a.isLeCodedPhySupported && a.isLeExtendedAdvertisingSupported
        } catch (_: Throwable) { false }
        if (!scanning) startScan()
        if (advSet == null && !advStarting) startAdvertising()
        if (longRangeMissing()) startLongRangeAdvertising()
        if (advertiser == null) lastError = "This phone cannot advertise BLE (receive-only)"
        status = if (scanning || advertising || advStarting) Status.ACTIVE else Status.ERROR
    }

    private val tick = object : Runnable {
        override fun run() {
            if (!running) return
            val now = SystemClock.elapsedRealtime()
            if (status != Status.ACTIVE || !scanning || (advertiser != null && advSet == null && !advStarting) ||
                longRangeMissing()) {
                if (now - lastRetry >= RETRY_MS) { lastRetry = now; startInternal() }
            }
            if (scanning && now - scanStartedAt >= SCAN_REFRESH_MS && canStartScan(now)) {
                stopScan(); startScan()
            }
            maybeSwitchMode() // applies a speed change the 30 s guard held back
            pushNextPacket(now)
            handler.postDelayed(this, SLOT_MS)
        }
    }

    // ---------------------------------------------------------------- advertising

    private fun buildData(): AdvertiseData = AdvertiseData.Builder()
        .setIncludeDeviceName(false)
        .setIncludeTxPowerLevel(false)
        .addServiceData(SERVICE_UUID, payload.copyOf())
        .build()

    private fun encodeOwn() {
        synchronized(selfLock) {
            BlePacket.encode(payload, groupId, selfId, selfGuide, selfHasFix, selfAlert, 0, selfLat, selfLon, 0,
                selfEnded, longRange = lrSet != null)
        }
    }

    /**
     * Picks the next person to repeat ([RelayPicker]: people far from their guide get every
     * other relay slot, everyone else takes turns in between). Returns false when none qualify.
     */
    private fun encodeRelay(now: Long): Boolean {
        var n = 0
        fun next(): RelayPicker.Member =
            (if (n < relayPool.size) relayPool[n] else RelayPicker.Member().also { relayPool.add(it) }).also { n++ }
        synchronized(selfLock) { next().set(selfId, selfGuide, selfHasFix, selfLat, selfLon, false) }
        for (p in peers.peers.values) {
            synchronized(p) {
                val age = now - p.originMs
                if (p.simulated || age > REF_MAX_AGE_MS) return@synchronized
                // "Event ended" is passed on even without a GPS fix, so it reaches everyone.
                val ok = (p.hasFix || p.ended) && p.hops < MAX_RELAY_HOPS && age <= RELAY_MAX_AGE_MS
                next().set(p.id, p.isGuide, p.hasFix, p.lat, p.lon, ok)
            }
        }
        val id = relayPicker.pick(relayPool, n, assignments)
        if (id == 0) return false
        val pick = peers.peers[id] ?: return false
        synchronized(pick) {
            val ageSec = ((now - pick.originMs + 999L) / 1000L).toInt()
            BlePacket.encode(payload, groupId, pick.id, pick.isGuide, pick.hasFix, pick.alert,
                pick.hops + 1, pick.lat, pick.lon, ageSec, pick.ended)
        }
        return true
    }

    @SuppressLint("MissingPermission")
    private fun pushNextPacket(now: Long) {
        if (advSet == null && lrSet == null) return
        val relay = (slot++ and 1L) == 1L && encodeRelay(now)
        if (!relay) encodeOwn()
        val data = buildData()
        advSet?.let { set ->
            try {
                set.setAdvertisingData(data)
                txPackets++
                if (relay) relayedPackets++
            } catch (e: SecurityException) {
                fail("advertise permission revoked", e)
            } catch (e: IllegalStateException) {
                fail("advertising set gone", e); advSet = null
            }
        }
        // The same packet on long range.
        lrSet?.let { set ->
            try { set.setAdvertisingData(data) } catch (e: RuntimeException) {
                Log.w(TAG, "long range set gone", e); lrSet = null; longRangeSending = false
            }
        }
    }

    private var advCallback: AdvertisingSetCallback? = null

    /** A fresh callback per start: the platform keys advertising sets by callback instance. */
    private fun newAdvCallback(): AdvertisingSetCallback = object : AdvertisingSetCallback() {
        override fun onAdvertisingSetStarted(set: AdvertisingSet?, txPower: Int, st: Int) {
            if (this !== advCallback) return
            advStarting = false
            if (st == ADVERTISE_SUCCESS && set != null) {
                advSet = set
                advertising = true
                if (scanning) status = Status.ACTIVE
            } else {
                advertising = false
                advCallback = null
                lastError = "advertising failed (${advertiseError(st)})"
            }
        }

        override fun onAdvertisingSetStopped(set: AdvertisingSet?) {
            if (this === advCallback) { advSet = null; advertising = false }
        }

        override fun onAdvertisingDataSet(set: AdvertisingSet?, st: Int) {
            if (st != ADVERTISE_SUCCESS) lastError = "advert update failed (${advertiseError(st)})"
        }
    }

    @SuppressLint("MissingPermission")
    private fun startAdvertising() {
        val adv = advertiser ?: return
        encodeOwn()
        val params = AdvertisingSetParameters.Builder()
            .setLegacyMode(true)
            .setConnectable(false)
            .setScannable(false)
            // Always the fast interval (about 10 adverts a second): cheap next to GPS, more
            // chances to be caught through pockets and bodies, and the set never has to be
            // restarted to change speed (a failed restart leaves the phone silent).
            .setInterval(AdvertisingSetParameters.INTERVAL_LOW)
            .setTxPowerLevel(AdvertisingSetParameters.TX_POWER_HIGH)
            .build()
        val cb = newAdvCallback()
        try {
            advStarting = true
            advCallback = cb
            adv.startAdvertisingSet(params, buildData(), null, null, null, cb, handler)
        } catch (e: SecurityException) {
            advStarting = false; advCallback = null; fail("advertise permission missing", e)
        } catch (e: IllegalArgumentException) {
            advStarting = false; advCallback = null; fail("advert rejected: ${e.message}", e)
        } catch (e: IllegalStateException) {
            advStarting = false; advCallback = null; fail("bluetooth off", e)
        }
    }

    // Long range: a second, extended set on the Coded PHY with the same packets.

    private fun longRangeMissing(): Boolean =
        running && longRangeSupported == true && !lrAdvBroken && advertiser != null && lrSet == null && !lrStarting

    private fun newLongRangeCallback(): AdvertisingSetCallback = object : AdvertisingSetCallback() {
        override fun onAdvertisingSetStarted(set: AdvertisingSet?, txPower: Int, st: Int) {
            if (this !== lrCallback) return
            lrStarting = false
            if (st == ADVERTISE_SUCCESS && set != null) {
                lrSet = set
                longRangeSending = true
            } else {
                // Normal range keeps working; this phone just doesn't send long range.
                lrCallback = null
                lrAdvBroken = true
                Log.w(TAG, "long range advertising failed (${advertiseError(st)})")
            }
        }

        override fun onAdvertisingSetStopped(set: AdvertisingSet?) {
            if (this === lrCallback) { lrSet = null; longRangeSending = false }
        }
    }

    @SuppressLint("MissingPermission")
    private fun startLongRangeAdvertising() {
        val adv = advertiser ?: return
        val params = AdvertisingSetParameters.Builder()
            .setLegacyMode(false)
            .setConnectable(false)
            .setScannable(false)
            .setPrimaryPhy(BluetoothDevice.PHY_LE_CODED)
            .setSecondaryPhy(BluetoothDevice.PHY_LE_CODED)
            // 4 a second: each packet (held 1.25 s) still goes out about 5 times, at a
            // fraction of the airtime of the fast normal advert.
            .setInterval(AdvertisingSetParameters.INTERVAL_MEDIUM)
            .setTxPowerLevel(AdvertisingSetParameters.TX_POWER_HIGH)
            .build()
        val cb = newLongRangeCallback()
        try {
            lrStarting = true
            lrCallback = cb
            adv.startAdvertisingSet(params, buildData(), null, null, null, cb, handler)
        } catch (e: IllegalStateException) {
            lrStarting = false; lrCallback = null; Log.w(TAG, "long range: bluetooth off", e)
        } catch (e: RuntimeException) {
            lrStarting = false; lrCallback = null; lrAdvBroken = true; Log.w(TAG, "long range refused", e)
        }
    }

    @SuppressLint("MissingPermission")
    private fun stopAdvertising() {
        advCallback?.let { cb -> try { advertiser?.stopAdvertisingSet(cb) } catch (_: Throwable) {} }
        advCallback = null
        advSet = null
        advStarting = false
        advertising = false
        lrCallback?.let { cb -> try { advertiser?.stopAdvertisingSet(cb) } catch (_: Throwable) {} }
        lrCallback = null
        lrSet = null
        lrStarting = false
        longRangeSending = false
    }

    // ---------------------------------------------------------------- scanning

    private var scanCallback: ScanCallback? = null

    private fun newScanCallback(): ScanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) = handle(result)

        override fun onBatchScanResults(results: MutableList<ScanResult>) {
            for (i in results.indices) handle(results[i])
        }

        override fun onScanFailed(errorCode: Int) {
            if (this !== scanCallback) return
            scanning = false
            if (longRangeListening) {
                // The phone refused long-range listening: go straight back to normal listening.
                longRangeListening = false
                Log.w(TAG, "long range scan failed (code $errorCode)")
                handler.post {
                    codedScanBroken = true
                    codedOn = false
                    if (running && !scanning) startScan()
                }
            } else {
                lastError = "scan failed (code $errorCode)"
            }
        }

        private fun handle(r: ScanResult) {
            val data = r.scanRecord?.getServiceData(SERVICE_UUID) ?: return
            val coded = r.primaryPhy == BluetoothDevice.PHY_LE_CODED
            peers.ingest(data, r.rssi, SystemClock.elapsedRealtime(), groupId, selfId, coded)
        }
    }

    private fun canStartScan(now: Long): Boolean {
        var recent = 0
        for (t in scanStarts) if (t != 0L && now - t < SCAN_WINDOW_MS) recent++
        return recent < SCAN_STARTS_PER_WINDOW
    }

    @SuppressLint("MissingPermission")
    private fun startScan() {
        val sc = scanner ?: return
        val now = SystemClock.elapsedRealtime()
        if (!canStartScan(now)) return
        // Non-empty hardware filter (UUID + version + groupId) keeps scanning alive with the
        // screen off and drops other groups' adverts in the controller.
        val filter = ScanFilter.Builder()
            .setServiceData(SERVICE_UUID, BlePacket.filterPrefix(groupId), BlePacket.FILTER_MASK)
            .build()
        // Long range only on top of continuous scanning: the controller splits the time
        // between the two radios, so normal listening keeps at least the balanced share.
        val coded = codedOn && !codedScanBroken && mode == Mode.LOW_LATENCY
        val settings = ScanSettings.Builder()
            .setScanMode(
                if (mode == Mode.LOW_LATENCY) ScanSettings.SCAN_MODE_LOW_LATENCY else ScanSettings.SCAN_MODE_BALANCED
            )
            .setCallbackType(ScanSettings.CALLBACK_TYPE_ALL_MATCHES)
            .setMatchMode(ScanSettings.MATCH_MODE_AGGRESSIVE)
            .setNumOfMatches(ScanSettings.MATCH_NUM_MAX_ADVERTISEMENT)
            .setReportDelay(0)
            .apply { if (coded) setLegacy(false).setPhy(ScanSettings.PHY_LE_ALL_SUPPORTED) }
            .build()
        val cb = newScanCallback()
        try {
            scanCallback = cb
            sc.startScan(listOf(filter), settings, cb)
            scanStarts[scanStartIdx] = now
            scanStartIdx = (scanStartIdx + 1) % scanStarts.size
            scanStartedAt = now
            scanning = true
            longRangeListening = coded
        } catch (e: SecurityException) {
            scanCallback = null; fail("scan permission missing", e)
        } catch (e: IllegalStateException) {
            scanCallback = null; fail("bluetooth off", e)
        }
    }

    @SuppressLint("MissingPermission")
    private fun stopScan() {
        scanCallback?.let { cb -> try { scanner?.stopScan(cb) } catch (_: Throwable) {} }
        scanCallback = null
        scanning = false
        longRangeListening = false
    }

    // ---------------------------------------------------------------- adaptive mode

    private fun maybeSwitchMode() {
        val coded = wantLongRange && wantMode == Mode.LOW_LATENCY &&
            longRangeSupported == true && !codedScanBroken
        if (wantMode == mode && coded == codedOn) return
        val now = SystemClock.elapsedRealtime()
        if (now - lastModeSwitch < MODE_SWITCH_MIN_MS) return
        if (running && scanning && !canStartScan(now)) return
        lastModeSwitch = now
        mode = wantMode
        codedOn = coded
        // Only the scan changes speed; the advert keeps running untouched.
        if (running && scanning) { stopScan(); startScan() }
    }

    // ---------------------------------------------------------------- bluetooth on/off

    private val stateReceiver = object : BroadcastReceiver() {
        override fun onReceive(c: Context?, i: Intent?) {
            when (i?.getIntExtra(BluetoothAdapter.EXTRA_STATE, -1)) {
                BluetoothAdapter.STATE_ON -> { lastRetry = 0L; startInternal() }
                BluetoothAdapter.STATE_TURNING_OFF, BluetoothAdapter.STATE_OFF -> {
                    stopScan()
                    stopAdvertising()
                    status = Status.BT_DISABLED
                }
            }
        }
    }

    private fun registerStateReceiver() {
        if (receiverRegistered) return
        val f = IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED)
        if (Build.VERSION.SDK_INT >= 33) app.registerReceiver(stateReceiver, f, null, handler, Context.RECEIVER_NOT_EXPORTED)
        else app.registerReceiver(stateReceiver, f, null, handler)
        receiverRegistered = true
    }

    private fun unregisterStateReceiver() {
        if (!receiverRegistered) return
        try { app.unregisterReceiver(stateReceiver) } catch (_: Throwable) {}
        receiverRegistered = false
    }

    private fun fail(msg: String, t: Throwable) {
        Log.w(TAG, msg, t)
        lastError = msg
    }

    private fun advertiseError(code: Int) = when (code) {
        AdvertiseCallback.ADVERTISE_FAILED_DATA_TOO_LARGE -> "data too large"
        AdvertiseCallback.ADVERTISE_FAILED_TOO_MANY_ADVERTISERS -> "too many advertisers"
        AdvertiseCallback.ADVERTISE_FAILED_ALREADY_STARTED -> "already started"
        AdvertiseCallback.ADVERTISE_FAILED_INTERNAL_ERROR -> "internal error"
        AdvertiseCallback.ADVERTISE_FAILED_FEATURE_UNSUPPORTED -> "unsupported"
        else -> "code $code"
    }
}
