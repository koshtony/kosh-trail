package com.koshtrail.kosh_trail.trail

import com.koshtrail.kosh_trail.geo.GeoMath
import java.time.Instant

/** One trail point. [ts] is wall-clock ms (0 = unknown); [off] = walked off the trail. */
class TrailPoint(val lat: Double, val lon: Double, val alt: Double, val ts: Long = 0L, val off: Boolean = false)

/**
 * GPX 1.1 in and out, so a trail can travel as a plain file (WhatsApp, email, Bluetooth)
 * and open in other map apps too. Pure Kotlin (no XML library) so it is JVM-testable.
 *
 * Written files carry two tracks: type "ascent" (the route) and type "descent" (the way
 * back as walked). Reading takes the "ascent" track, else the first track, else the first
 * route, so files from other apps work too.
 */
object Gpx {

    class Parsed(val name: String?, val up: List<TrailPoint>, val down: List<TrailPoint>)

    const val MAX_POINTS = 20_000

    fun write(name: String, up: List<TrailPoint>, down: List<TrailPoint>): String {
        val sb = StringBuilder(128 + (up.size + down.size) * 110)
        sb.append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
        sb.append("<gpx version=\"1.1\" creator=\"kosh-trail\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n")
        sb.append("  <metadata><name>").append(escape(name)).append("</name>")
        up.firstOrNull { it.ts > 0 }?.let { sb.append("<time>").append(time(it.ts)).append("</time>") }
        sb.append("</metadata>\n")
        track(sb, "Ascent", "ascent", up)
        if (down.size >= 2) track(sb, "Descent", "descent", down)
        sb.append("</gpx>\n")
        return sb.toString()
    }

    private fun track(sb: StringBuilder, name: String, type: String, pts: List<TrailPoint>) {
        sb.append("  <trk><name>").append(name).append("</name><type>").append(type).append("</type><trkseg>\n")
        for (p in pts) {
            sb.append("    <trkpt lat=\"").append(coord(p.lat)).append("\" lon=\"").append(coord(p.lon)).append("\">")
            if (!p.alt.isNaN()) sb.append("<ele>").append(String.format(java.util.Locale.US, "%.1f", p.alt)).append("</ele>")
            if (p.ts > 0) sb.append("<time>").append(time(p.ts)).append("</time>")
            sb.append("</trkpt>\n")
        }
        sb.append("  </trkseg></trk>\n")
    }

    private fun coord(v: Double) = String.format(java.util.Locale.US, "%.7f", v)
    private fun time(ms: Long) = Instant.ofEpochSecond(ms / 1000).toString()

    fun escape(s: String): String = buildString(s.length) {
        for (c in s) when (c) {
            '&' -> append("&amp;"); '<' -> append("&lt;"); '>' -> append("&gt;")
            '"' -> append("&quot;"); '\'' -> append("&apos;")
            else -> if (c.code >= 0x20 || c == '\t' || c == '\n') append(c)
        }
    }

    private fun unescape(s: String): String {
        if ('&' !in s) return s
        val sb = StringBuilder(s.length)
        var i = 0
        while (i < s.length) {
            val c = s[i]
            val semi = if (c == '&') s.indexOf(';', i) else -1
            if (semi > i && semi - i <= 10) {
                val ent = s.substring(i + 1, semi)
                val r: String? = when {
                    ent == "amp" -> "&"; ent == "lt" -> "<"; ent == "gt" -> ">"
                    ent == "quot" -> "\""; ent == "apos" -> "'"
                    ent.startsWith("#x") || ent.startsWith("#X") -> ent.substring(2).toIntOrNull(16)?.let { String(Character.toChars(it)) }
                    ent.startsWith("#") -> ent.substring(1).toIntOrNull()?.let { String(Character.toChars(it)) }
                    else -> null
                }
                if (r != null) { sb.append(r); i = semi + 1; continue }
            }
            sb.append(c)
            i++
        }
        return sb.toString()
    }

    private class Line(val route: Boolean) {
        var name: String? = null
        var type: String? = null
        val pts = ArrayList<TrailPoint>()
    }

    private val latRe = Regex("""\blat\s*=\s*["']([^"']*)["']""")
    private val lonRe = Regex("""\blon\s*=\s*["']([^"']*)["']""")

    /** @return null when the text holds no track or route with at least two points. */
    fun parse(text: String): Parsed? {
        val lines = ArrayList<Line>()
        var line: Line? = null
        var metaName: String? = null
        var inMetadata = false
        var inPoint = false
        var pLat = Double.NaN; var pLon = Double.NaN; var pEle = Double.NaN; var pTime = 0L
        var cdata: String? = null
        var i = 0

        fun endPoint() {
            val l = line
            if (l != null && !pLat.isNaN() && !pLon.isNaN() && pLat in -90.0..90.0 && pLon in -180.0..180.0) {
                l.pts.add(TrailPoint(pLat, pLon, pEle, pTime))
            }
            inPoint = false
        }

        while (true) {
            val lt = text.indexOf('<', i)
            if (lt < 0) break
            if (text.startsWith("<!--", lt)) {
                val e = text.indexOf("-->", lt + 4); if (e < 0) break
                i = e + 3; continue
            }
            if (text.startsWith("<![CDATA[", lt)) {
                val e = text.indexOf("]]>", lt + 9); if (e < 0) break
                cdata = (cdata ?: "") + text.substring(lt + 9, e)
                i = e + 3; continue
            }
            if (text.startsWith("<?", lt) || text.startsWith("<!", lt)) {
                val e = text.indexOf('>', lt); if (e < 0) break
                i = e + 1; continue
            }
            val gt = text.indexOf('>', lt)
            if (gt < 0) break
            val content = (cdata ?: "") + text.substring(i, lt)
            cdata = null
            val raw = text.substring(lt + 1, gt)
            i = gt + 1
            val closing = raw.startsWith("/")
            val selfClosing = raw.endsWith("/")
            val body = raw.trimStart('/').trimEnd('/').trim()
            val end = body.indexOfFirst { it.isWhitespace() }.let { if (it < 0) body.length else it }
            val tag = body.substring(0, end).substringAfter(':').lowercase()

            if (!closing) {
                when (tag) {
                    "metadata" -> inMetadata = !selfClosing
                    "trk", "rte" -> if (!selfClosing) line = Line(route = tag == "rte").also { lines.add(it) }
                    "trkpt", "rtept" -> {
                        pLat = latRe.find(body)?.groupValues?.get(1)?.trim()?.toDoubleOrNull() ?: Double.NaN
                        pLon = lonRe.find(body)?.groupValues?.get(1)?.trim()?.toDoubleOrNull() ?: Double.NaN
                        pEle = Double.NaN
                        pTime = 0L
                        inPoint = true
                        if (selfClosing) endPoint()
                    }
                }
                continue
            }
            val value = unescape(content.trim())
            when (tag) {
                "metadata" -> inMetadata = false
                "trk", "rte" -> line = null
                "trkpt", "rtept" -> if (inPoint) endPoint()
                "ele" -> if (inPoint) pEle = value.toDoubleOrNull() ?: Double.NaN
                "time" -> if (inPoint) pTime = runCatching { Instant.parse(value).toEpochMilli() }.getOrDefault(0L)
                "name" -> when {
                    inPoint -> Unit
                    line != null -> if (line.name == null && value.isNotEmpty()) line.name = value
                    metaName == null && value.isNotEmpty() && (inMetadata || lines.isEmpty()) -> metaName = value
                }
                "type" -> if (!inPoint && line != null && line.type == null) line.type = value.lowercase()
            }
        }

        val usable = lines.filter { it.pts.size >= 2 }
        val up = usable.firstOrNull { it.type == "ascent" }
            ?: usable.firstOrNull { !it.route && it.type != "descent" }
            ?: usable.firstOrNull { it.route }
            ?: usable.firstOrNull()
            ?: return null
        val down = usable.firstOrNull { it.type == "descent" && it !== up }
        val name = metaName ?: up.name?.takeUnless { it.equals("ascent", ignoreCase = true) }
        return Parsed(name, thin(up.pts), down?.let { thin(it.pts) } ?: emptyList())
    }

    /** Drops points closer than [TrailEngine.MIN_SPACING_M] to the last kept one, then caps the count. */
    fun thin(pts: List<TrailPoint>): List<TrailPoint> {
        if (pts.size < 3) return pts
        val out = ArrayList<TrailPoint>(pts.size)
        out.add(pts[0])
        for (k in 1 until pts.size - 1) {
            val a = out.last()
            val p = pts[k]
            if (p.off != a.off || GeoMath.haversine(a.lat, a.lon, p.lat, p.lon) >= TrailEngine.MIN_SPACING_M) out.add(p)
        }
        out.add(pts.last())
        if (out.size <= MAX_POINTS) return out
        val step = out.size.toDouble() / MAX_POINTS
        return List(MAX_POINTS) { out[minOf(out.size - 1, (it * step).toInt())] }.toMutableList().also { it[it.size - 1] = out.last() }
    }

    fun lengthM(pts: List<TrailPoint>): Double {
        var d = 0.0
        for (k in 1 until pts.size) d += GeoMath.haversine(pts[k - 1].lat, pts[k - 1].lon, pts[k].lat, pts[k].lon)
        return d
    }

    /** Total climb with 3 m hysteresis (same rule as live recording). */
    fun gainM(pts: List<TrailPoint>): Double {
        var gain = 0.0
        var ref = Double.NaN
        for (p in pts) {
            val a = p.alt
            if (a.isNaN()) continue
            if (ref.isNaN()) { ref = a; continue }
            if (a > ref + 3.0) { gain += a - ref; ref = a } else if (a < ref - 3.0) ref = a
        }
        return gain
    }
}
