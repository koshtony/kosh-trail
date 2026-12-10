package com.koshtrail.kosh_trail.bridge

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import androidx.core.content.FileProvider
import com.koshtrail.kosh_trail.engine.KoshEngine
import com.koshtrail.kosh_trail.service.KoshTrailService
import com.koshtrail.kosh_trail.trail.TrailFiles
import java.io.File
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native <-> Flutter bridge.
 *  - MethodChannel "kosh_trail/control": commands and configuration (small, infrequent).
 *  - EventChannel  "kosh_trail/state"  : throttled engine snapshots (<= 1/s, heartbeat 2 s,
 *    immediate on state changes). The trail polyline is never pushed; Flutter pulls only
 *    new points via getTrail(from) when the snapshot's trail count grows.
 */
class FlutterBridge(private val activity: Activity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val engine = KoshEngine.get(activity)
    private val permissions = PermissionHelper(activity)
    private val methods = MethodChannel(messenger, "kosh_trail/control")
    private val events = EventChannel(messenger, "kosh_trail/state")
    private var sink: EventChannel.EventSink? = null
    private val onSnapshot: (Map<String, Any?>) -> Unit = { snap -> sink?.success(snap) } // engine posts to main
    private var pendingImport: MethodChannel.Result? = null

    init {
        methods.setMethodCallHandler(this)
        events.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        engine.setListener(onSnapshot)
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        engine.clearListener(onSnapshot)
    }

    fun onRequestPermissionsResult(requestCode: Int) = permissions.onRequestPermissionsResult(requestCode)

    fun dispose() {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        engine.clearListener(onSnapshot)
        permissions.dispose()
        sink = null
        pendingImport = null
    }

    /** The GPX file picker's answer. @return true when it was ours. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQ_IMPORT) return false
        val r = pendingImport ?: return true
        pendingImport = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            r.success(mapOf("ok" to false, "error" to null)) // cancelled: nothing to say
            return true
        }
        TrailFiles.import(activity, engine, uri, announce = false) { id, name, err ->
            r.success(mapOf("ok" to (err == null), "error" to err, "id" to id, "name" to name))
        }
        return true
    }

    private fun pickTrailFile(result: MethodChannel.Result) {
        if (pendingImport != null) { result.outcome("Already choosing a file."); return }
        val pick = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
        try {
            pendingImport = result
            @Suppress("DEPRECATION")
            activity.startActivityForResult(pick, REQ_IMPORT)
        } catch (_: ActivityNotFoundException) {
            pendingImport = null
            result.outcome("No file picker on this phone.")
        }
    }

    private fun shareTrail(id: Long, result: MethodChannel.Result) {
        val dir = File(activity.cacheDir, "trails")
        engine.query({ exportTrail(id, dir) }) { out, t ->
            if (out == null) { result.outcome(t?.message ?: "That trail is gone."); return@query }
            val (file, info) = out
            val uri = FileProvider.getUriForFile(activity, activity.packageName + ".trails", file)
            val km = if (info.lengthM < 1000) "${info.lengthM.toInt()} m" else String.format(java.util.Locale.US, "%.1f km", info.lengthM / 1000)
            val send = Intent(Intent.ACTION_SEND)
                .setType("application/gpx+xml")
                .putExtra(Intent.EXTRA_STREAM, uri)
                .putExtra(Intent.EXTRA_SUBJECT, "Trail: ${info.name}")
                .putExtra(Intent.EXTRA_TEXT, "${info.name} · $km · +${info.gainM.toInt()} m. Open with kosh-trail to follow it.")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            send.clipData = ClipData.newRawUri(info.name, uri)
            try {
                activity.startActivity(Intent.createChooser(send, "Share trail"))
                result.outcome(null)
            } catch (e: ActivityNotFoundException) {
                result.outcome("No app to share with.")
            }
        }
    }

    private fun MethodCall.id(): Long = (argument<Number>("id") ?: throw IllegalArgumentException("missing id")).toLong()

    private fun MethodChannel.Result.outcome(error: String?) =
        success(mapOf("ok" to (error == null), "error" to error))

    /** Runs a hike command after making sure the foreground service is up. */
    private fun hikeCommand(result: MethodChannel.Result, cmd: KoshEngine.() -> String?) {
        if (!KoshTrailService.running) {
            KoshTrailService.start(activity)?.let { err -> result.outcome(err); return }
        }
        engine.query(cmd) { err, t -> result.outcome(err ?: t?.message) }
    }

    private fun command(result: MethodChannel.Result, cmd: KoshEngine.() -> Unit) {
        engine.query(cmd) { _, t -> result.outcome(t?.message) }
    }

    private fun MethodCall.double(name: String): Double =
        (argument<Number>(name) ?: throw IllegalArgumentException("missing $name")).toDouble()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                // ---- state queries
                "getConfig" -> engine.query({ configMap() }) { m, _ -> result.success(m) }
                "getTrail" -> {
                    val from = call.argument<Number>("from")?.toInt() ?: 0
                    val trackFrom = call.argument<Number>("trackFrom")?.toInt() ?: 0
                    val guide = call.argument<Boolean>("guide") == true
                    engine.query({ trailFrom(from, trackFrom, guide) }) { m, _ -> result.success(m) }
                }
                "getStatus" -> result.success(
                    permissions.status() + mapOf("tracking" to KoshTrailService.running, "ttsReady" to engine.ttsReady, "ttsFailed" to engine.ttsFailed)
                )

                // ---- service lifecycle
                "startMonitoring" -> result.outcome(if (KoshTrailService.running) null else KoshTrailService.start(activity))
                "stopMonitoring" -> { if (KoshTrailService.running) KoshTrailService.stop(activity); result.outcome(null) }

                // ---- hike
                "startAscent" -> hikeCommand(result) { startAscent() }
                "pauseAscent" -> command(result) { pauseAscent() }
                "startDescent" -> hikeCommand(result) { startDescent() }
                "endHike" -> command(result) { endHike() }

                // ---- saved trails
                "saveTrail" -> { val n = call.argument<String>("name").orEmpty(); engine.query({ saveTrail(n) }) { err, t -> result.outcome(err ?: t?.message) } }
                "listTrails" -> engine.query({ listTrails() }) { l, _ -> result.success(l ?: emptyList<Any>()) }
                "trailDetail" -> { val id = call.id(); engine.query({ trailDetail(id) }) { m, _ -> result.success(m) } }
                "renameTrail" -> {
                    val id = call.id(); val n = call.argument<String>("name").orEmpty()
                    engine.query({ renameTrail(id, n) }) { err, t -> result.outcome(err ?: t?.message) }
                }
                "deleteTrail" -> { val id = call.id(); engine.query({ deleteTrail(id) }) { err, t -> result.outcome(err ?: t?.message) } }
                "followTrail" -> { val id = call.id(); engine.query({ followTrail(id) }) { err, t -> result.outcome(err ?: t?.message) } }
                "stopFollowing" -> engine.query({ stopFollowing() }) { err, t -> result.outcome(err ?: t?.message) }
                "shareTrail" -> shareTrail(call.id(), result)
                "importTrail" -> pickTrailFile(result)

                // ---- live-tunable thresholds (no restart needed)
                "setOffTrailThreshold" -> { val m = call.double("meters"); command(result) { setOffTrailThreshold(m) } }
                "setGuideMaxDistance" -> { val m = call.double("meters"); command(result) { setGuideMax(m) } }
                "setPeerMaxDistance" -> { val m = call.double("meters"); command(result) { setPeerMax(m) } }
                "setNearMin" -> {
                    val min = call.argument<Number>("min")?.toInt() ?: 1
                    command(result) { setNearMin(min) }
                }
                "setMuted" -> { val v = call.argument<Boolean>("muted") == true; command(result) { setMuted(v) } }

                // ---- group
                "setIdentity" -> {
                    val g = call.argument<Number>("groupId")?.toInt() ?: 0
                    val id = call.argument<Number>("memberId")?.toInt() ?: 0
                    val guide = call.argument<Boolean>("isGuide") == true
                    val name = call.argument<String>("name").orEmpty()
                    engine.query({ setIdentity(g, id, guide, name) }) { err, t -> result.outcome(err ?: t?.message) }
                }
                "setRoster" -> {
                    val r = call.argument<List<Any?>>("roster")
                    val meta = call.argument<Map<String, Any?>>("meta")
                    engine.query({ setRoster(r, meta) }) { err, t -> result.outcome(err ?: t?.message) }
                }
                "endEvent" -> engine.query({ endEvent(call.argument<Boolean>("tellNearby") ?: true) }) { err, t -> result.outcome(err ?: t?.message) }
                "leaveEvent" -> engine.query({ leaveEvent() }) { err, t -> result.outcome(err ?: t?.message) }
                "acknowledge" -> { val k = call.argument<String>("key"); command(result) { acknowledge(k) } }

                // ---- developer / misc
                "setSimulation" -> { val v = call.argument<Boolean>("enabled") == true; command(result) { setSimulation(v) } }
                "setSimDrift" -> { val v = call.argument<Boolean>("enabled") == true; command(result) { setSimDrift(v) } }
                "testVoice" -> command(result) { testVoice() }
                "setDisclosureAccepted" -> { val v = call.argument<Boolean>("accepted") == true; command(result) { setDisclosureAccepted(v) } }
                "setThemeMode" -> { val v = call.argument<String>("mode") ?: "dark"; command(result) { setThemeMode(v) } }

                // ---- permissions & settings
                "requestPermission" -> permissions.request(call.argument<String>("kind").orEmpty(), result)
                "openBatterySettings", "openAppSettings" -> { permissions.openAppDetails(); result.success(null) }
                "openLocationSettings" -> { permissions.openLocationSettings(); result.success(null) }
                "openNotificationSettings" -> { permissions.openNotificationSettings(); result.success(null) }
                "requestEnableBluetooth" -> { permissions.requestEnableBluetooth(); result.success(null) }
                "shareText" -> {
                    val text = call.argument<String>("text").orEmpty()
                    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
                    activity.startActivity(Intent.createChooser(send, "Share roster code"))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: IllegalArgumentException) {
            result.error("bad_args", e.message, null)
        }
    }

    companion object {
        const val REQ_IMPORT = 4711
    }
}
