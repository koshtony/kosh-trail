package com.koshtrail.kosh_trail.engine

import android.content.Context
import com.koshtrail.kosh_trail.ble.BlePacket
import com.koshtrail.kosh_trail.group.RosterEntry
import com.koshtrail.kosh_trail.trail.HikeMode
import com.koshtrail.kosh_trail.trail.TrailEngine
import org.json.JSONArray
import org.json.JSONObject
import kotlin.random.Random

data class EngineConfig(
    val offTrailM: Double = TrailEngine.DEFAULT_THRESHOLD_M,
    val guideMaxM: Double = 50.0,
    val peerMaxM: Double = 40.0,
    /** Nearby check: at least this many people within [peerMaxM]. */
    val nearMin: Int = 1,
    val muted: Boolean = false,
    val simulation: Boolean = false,
    val groupId: Int = 1000,
    val memberId: Int = 1,
    val isGuide: Boolean = false,
    val myName: String = "",
    val roster: List<RosterEntry> = emptyList(),
    val disclosureAccepted: Boolean = false,
    val themeMode: String = "dark",
    /** Event the roster belongs to; 0 = no roster (manual group). */
    val rosterId: Long = 0L,
    val rosterName: String = "",
    /** Member number of the organiser, whose "event ended" broadcast closes the roster. */
    val organiserId: Int = 0,
    /** Wall-clock end of the event (ms); after it the roster stops working everywhere. */
    val validUntilMs: Long = 0L,
    /** This phone created the roster and may edit or end it. */
    val rosterOwner: Boolean = false,
    /** Events that ended on this phone; their codes are refused from then on. */
    val revokedRosters: List<Long> = emptyList(),
) {
    companion object {
        const val MIN_GROUP_DIST = 10.0
        const val MAX_GROUP_DIST = 500.0
        const val MIN_NEAR = 1
        const val MAX_NEAR = 5
        const val MAX_REVOKED = 50
    }

    fun toMap(): Map<String, Any?> = mapOf(
        "offTrailM" to offTrailM,
        "guideMaxM" to guideMaxM,
        "peerMaxM" to peerMaxM,
        "nearMin" to nearMin,
        "muted" to muted,
        "simulation" to simulation,
        "groupId" to groupId,
        "memberId" to memberId,
        "isGuide" to isGuide,
        "myName" to myName,
        "roster" to roster.map { it.toMap() },
        "disclosureAccepted" to disclosureAccepted,
        "themeMode" to themeMode,
        "rosterId" to rosterId,
        "rosterName" to rosterName,
        "organiserId" to organiserId,
        "validUntilMs" to validUntilMs,
        "rosterOwner" to rosterOwner,
        "revokedRosters" to revokedRosters,
    )
}

fun RosterEntry.toMap(): Map<String, Any?> =
    mapOf("id" to id, "name" to name, "guide" to isGuide, "guideId" to guideId)

/** Parses roster maps sent over the MethodChannel; drops invalid / duplicate ids. */
fun parseRoster(raw: Any?): List<RosterEntry> {
    val list = raw as? List<*> ?: return emptyList()
    val seen = HashSet<Int>()
    val out = ArrayList<RosterEntry>()
    for (item in list) {
        val m = item as? Map<*, *> ?: continue
        val id = (m["id"] as? Number)?.toInt() ?: continue
        if (id < BlePacket.MIN_MEMBER_ID || id > BlePacket.MAX_MEMBER_ID || !seen.add(id)) continue
        out.add(RosterEntry(
            id = id,
            name = (m["name"] as? String)?.take(32).orEmpty(),
            isGuide = m["guide"] == true,
            guideId = (m["guideId"] as? Number)?.toInt() ?: 0,
        ))
    }
    return out
}

/** SharedPreferences-backed config and hike state. */
class ConfigStore(context: Context) {
    companion object {
        /** Five-digit group code, different from [avoid]. */
        fun randomGroupCode(avoid: Int = 0): Int {
            var g: Int
            do { g = Random.nextInt(10_000, 65_536) } while (g == avoid)
            return g
        }
    }

    private val p = context.applicationContext.getSharedPreferences("kosh_trail", Context.MODE_PRIVATE)

    fun load(): EngineConfig {
        if (!p.contains("groupId")) {
            // First run: random group code and member number; users align them in the UI.
            val fresh = EngineConfig(
                groupId = randomGroupCode(),
                memberId = Random.nextInt(1, 100),
            )
            save(fresh)
            return fresh
        }
        return EngineConfig(
            offTrailM = p.getFloat("offTrailM", TrailEngine.DEFAULT_THRESHOLD_M.toFloat()).toDouble(),
            guideMaxM = p.getFloat("guideMaxM", 50f).toDouble(),
            peerMaxM = p.getFloat("peerMaxM", 40f).toDouble(),
            nearMin = p.getInt("nearMin", 1),
            muted = p.getBoolean("muted", false),
            simulation = p.getBoolean("simulation", false),
            groupId = p.getInt("groupId", 1000),
            memberId = p.getInt("memberId", 1),
            isGuide = p.getBoolean("isGuide", false),
            myName = p.getString("myName", "").orEmpty(),
            roster = decodeRoster(p.getString("roster", "[]").orEmpty()),
            disclosureAccepted = p.getBoolean("disclosureAccepted", false),
            themeMode = p.getString("themeMode", "dark") ?: "dark",
            rosterId = p.getLong("rosterId", 0L),
            rosterName = p.getString("rosterName", "").orEmpty(),
            organiserId = p.getInt("organiserId", 0),
            validUntilMs = p.getLong("validUntilMs", 0L),
            rosterOwner = p.getBoolean("rosterOwner", false),
            revokedRosters = p.getString("revokedRosters", "").orEmpty()
                .split(',').mapNotNull { it.toLongOrNull() },
        )
    }

    fun save(c: EngineConfig) {
        p.edit()
            .putFloat("offTrailM", c.offTrailM.toFloat())
            .putFloat("guideMaxM", c.guideMaxM.toFloat())
            .putFloat("peerMaxM", c.peerMaxM.toFloat())
            .putInt("nearMin", c.nearMin)
            .remove("chainMode").remove("chainMin") // 1.1.5 chain mode, replaced by the nearby check
            .putBoolean("muted", c.muted)
            .putBoolean("simulation", c.simulation)
            .putInt("groupId", c.groupId)
            .putInt("memberId", c.memberId)
            .putBoolean("isGuide", c.isGuide)
            .putString("myName", c.myName)
            .putString("roster", encodeRoster(c.roster))
            .putBoolean("disclosureAccepted", c.disclosureAccepted)
            .putString("themeMode", c.themeMode)
            .putLong("rosterId", c.rosterId)
            .putString("rosterName", c.rosterName)
            .putInt("organiserId", c.organiserId)
            .putLong("validUntilMs", c.validUntilMs)
            .putBoolean("rosterOwner", c.rosterOwner)
            .putString("revokedRosters", c.revokedRosters.joinToString(","))
            .apply()
    }

    var mode: HikeMode
        get() = HikeMode.fromWire(p.getString("mode", "idle"))
        set(v) { p.edit().putString("mode", v.wire).apply() }

    var hikeId: Long
        get() = p.getLong("hikeId", 0L)
        set(v) { p.edit().putLong("hikeId", v).apply() }

    /** The last finished hike, still shown on the map (and savable) after a restart. */
    var lastHikeId: Long
        get() = p.getLong("lastHikeId", 0L)
        set(v) { p.edit().putLong("lastHikeId", v).apply() }

    /** Saved trail being followed (0 = none). */
    var guideTrailId: Long
        get() = p.getLong("guideTrailId", 0L)
        set(v) { p.edit().putLong("guideTrailId", v).apply() }

    private fun encodeRoster(r: List<RosterEntry>): String {
        val a = JSONArray()
        for (e in r) a.put(JSONObject().put("id", e.id).put("name", e.name).put("guide", e.isGuide).put("guideId", e.guideId))
        return a.toString()
    }

    private fun decodeRoster(s: String): List<RosterEntry> = try {
        val a = JSONArray(s)
        List(a.length()) { i ->
            val o = a.getJSONObject(i)
            RosterEntry(o.getInt("id"), o.optString("name"), o.optBoolean("guide"), o.optInt("guideId"))
        }
    } catch (_: Throwable) { emptyList() }
}
