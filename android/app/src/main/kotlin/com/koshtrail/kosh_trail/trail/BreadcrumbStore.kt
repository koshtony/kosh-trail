package com.koshtrail.kosh_trail.trail

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.util.Log
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Native SQLite store for ascent breadcrumbs, the walked descent and saved trails. Writes
 * are buffered by the engine and flushed as one transaction on a dedicated single IO
 * thread, so disk I/O never blocks GPS processing.
 */
class BreadcrumbStore(context: Context) :
    SQLiteOpenHelper(context, "kosh_trail.db", null, 2) {

    class Crumb(val seq: Int, val lat: Double, val lon: Double, val alt: Double, val ts: Long, val acc: Float, val off: Boolean = false)

    class LoadedHike(
        val lat: DoubleArray, val lon: DoubleArray, val alt: DoubleArray, val ts: LongArray, val off: BooleanArray, val count: Int,
    )

    class SavedTrail(
        val id: Long, val name: String, val source: String, val savedAt: Long, val hikedAt: Long,
        val lengthM: Double, val gainM: Double, val downM: Double, val points: Int,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "id" to id, "name" to name, "source" to source, "savedAt" to savedAt, "hikedAt" to hikedAt,
            "lengthM" to lengthM, "gainM" to gainM, "downM" to downM, "points" to points,
        )
    }

    private val io: ExecutorService = Executors.newSingleThreadExecutor { r ->
        Thread(r, "kt-db").apply { priority = Thread.NORM_PRIORITY - 1 }
    }

    init {
        setWriteAheadLoggingEnabled(true)
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            "CREATE TABLE hikes (id INTEGER PRIMARY KEY AUTOINCREMENT, started_at INTEGER NOT NULL, ended_at INTEGER)"
        )
        db.execSQL(
            "CREATE TABLE breadcrumbs (hike_id INTEGER NOT NULL, seq INTEGER NOT NULL, lat REAL NOT NULL, " +
                "lon REAL NOT NULL, alt REAL, ts INTEGER NOT NULL, acc REAL, off INTEGER NOT NULL DEFAULT 0, " +
                "PRIMARY KEY (hike_id, seq)) WITHOUT ROWID"
        )
        createV2(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) {
            db.execSQL("ALTER TABLE breadcrumbs ADD COLUMN off INTEGER NOT NULL DEFAULT 0")
            createV2(db)
        }
    }

    private fun createV2(db: SQLiteDatabase) {
        db.execSQL(
            "CREATE TABLE descent (hike_id INTEGER NOT NULL, seq INTEGER NOT NULL, lat REAL NOT NULL, " +
                "lon REAL NOT NULL, alt REAL, ts INTEGER NOT NULL, acc REAL, off INTEGER NOT NULL DEFAULT 0, " +
                "PRIMARY KEY (hike_id, seq)) WITHOUT ROWID"
        )
        db.execSQL(
            "CREATE TABLE saved_trails (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, hike_id INTEGER, " +
                "source TEXT NOT NULL, saved_at INTEGER NOT NULL, hiked_at INTEGER NOT NULL DEFAULT 0, " +
                "length_m REAL NOT NULL DEFAULT 0, gain_m REAL NOT NULL DEFAULT 0, down_m REAL NOT NULL DEFAULT 0, " +
                "points INTEGER NOT NULL DEFAULT 0, up BLOB NOT NULL, down BLOB)"
        )
    }

    /** Blocking: creates a hike row. Called once per hike from the engine thread. */
    fun createHike(startedAtMs: Long): Long = io.submit<Long> {
        writableDatabase.compileStatement("INSERT INTO hikes (started_at) VALUES (?)").use {
            it.bindLong(1, startedAtMs)
            it.executeInsert()
        }
    }.get(5, TimeUnit.SECONDS)

    fun endHike(hikeId: Long, endedAtMs: Long) {
        io.execute {
            runCatching {
                writableDatabase.compileStatement("UPDATE hikes SET ended_at = ? WHERE id = ?").use {
                    it.bindLong(1, endedAtMs); it.bindLong(2, hikeId); it.executeUpdateDelete()
                }
            }.onFailure { Log.w(TAG, "endHike failed", it) }
        }
    }

    /** Asynchronous batched insert, one transaction per batch. [descent] picks the walked-descent table. */
    fun writeBatch(hikeId: Long, batch: List<Crumb>, descent: Boolean = false) {
        if (batch.isEmpty()) return
        val table = if (descent) "descent" else "breadcrumbs"
        io.execute {
            val db = writableDatabase
            db.beginTransactionNonExclusive()
            try {
                db.compileStatement(
                    "INSERT OR REPLACE INTO $table (hike_id, seq, lat, lon, alt, ts, acc, off) VALUES (?,?,?,?,?,?,?,?)"
                ).use { st ->
                    for (c in batch) {
                        st.clearBindings()
                        st.bindLong(1, hikeId)
                        st.bindLong(2, c.seq.toLong())
                        st.bindDouble(3, c.lat)
                        st.bindDouble(4, c.lon)
                        if (c.alt.isNaN()) st.bindNull(5) else st.bindDouble(5, c.alt)
                        st.bindLong(6, c.ts)
                        st.bindDouble(7, c.acc.toDouble())
                        st.bindLong(8, if (c.off) 1L else 0L)
                        st.executeInsert()
                    }
                }
                db.setTransactionSuccessful()
            } catch (t: Throwable) {
                Log.e(TAG, "batch write failed (${batch.size} crumbs)", t)
            } finally {
                db.endTransaction()
            }
        }
    }

    /** Blocking load used once when restoring after process death. [descent] loads the walked descent. */
    fun loadHike(hikeId: Long, descent: Boolean = false): LoadedHike = io.submit<LoadedHike> {
        readableDatabase.rawQuery(
            "SELECT lat, lon, alt, ts, off FROM ${if (descent) "descent" else "breadcrumbs"} WHERE hike_id = ? ORDER BY seq",
            arrayOf(hikeId.toString()),
        ).use { c ->
            val n = c.count
            val la = DoubleArray(n); val lo = DoubleArray(n); val al = DoubleArray(n); val t = LongArray(n)
            val o = BooleanArray(n)
            var i = 0
            while (c.moveToNext()) {
                la[i] = c.getDouble(0); lo[i] = c.getDouble(1)
                al[i] = if (c.isNull(2)) Double.NaN else c.getDouble(2)
                t[i] = c.getLong(3)
                o[i] = c.getInt(4) != 0
                i++
            }
            LoadedHike(la, lo, al, t, o, i)
        }
    }.get(10, TimeUnit.SECONDS)

    // ------------------------------------------------------------------ saved trails

    /**
     * Saves a trail; with [hikeId] > 0 an earlier save of the same hike is overwritten.
     * Blocking. @return the saved trail's id.
     */
    fun saveTrail(
        name: String, hikeId: Long, source: String, hikedAt: Long,
        up: List<TrailPoint>, down: List<TrailPoint>,
    ): Long = io.submit<Long> {
        val db = writableDatabase
        val existing = if (hikeId > 0) findByHike(db, hikeId) else 0L
        val v = android.content.ContentValues().apply {
            put("name", name)
            if (hikeId > 0) put("hike_id", hikeId) else putNull("hike_id")
            put("source", source)
            put("saved_at", System.currentTimeMillis())
            put("hiked_at", hikedAt)
            put("length_m", Gpx.lengthM(up))
            put("gain_m", Gpx.gainM(up))
            put("down_m", Gpx.lengthM(down))
            put("points", up.size)
            put("up", pack(up))
            if (down.size >= 2) put("down", pack(down)) else putNull("down")
        }
        if (existing > 0) {
            db.update("saved_trails", v, "id = ?", arrayOf(existing.toString()))
            existing
        } else {
            db.insertOrThrow("saved_trails", null, v)
        }
    }.get(10, TimeUnit.SECONDS)

    private fun findByHike(db: SQLiteDatabase, hikeId: Long): Long =
        db.rawQuery("SELECT id FROM saved_trails WHERE hike_id = ? ORDER BY id DESC LIMIT 1", arrayOf(hikeId.toString()))
            .use { c -> if (c.moveToFirst()) c.getLong(0) else 0L }

    fun savedIdForHike(hikeId: Long): Long =
        if (hikeId <= 0) 0L else io.submit<Long> { findByHike(readableDatabase, hikeId) }.get(5, TimeUnit.SECONDS)

    fun listTrails(): List<SavedTrail> = io.submit<List<SavedTrail>> {
        readableDatabase.rawQuery(
            "SELECT id, name, source, saved_at, hiked_at, length_m, gain_m, down_m, points FROM saved_trails ORDER BY saved_at DESC",
            null,
        ).use { c ->
            val out = ArrayList<SavedTrail>(c.count)
            while (c.moveToNext()) {
                out.add(SavedTrail(c.getLong(0), c.getString(1), c.getString(2), c.getLong(3), c.getLong(4),
                    c.getDouble(5), c.getDouble(6), c.getDouble(7), c.getInt(8)))
            }
            out
        }
    }.get(5, TimeUnit.SECONDS)

    fun trailInfo(id: Long): SavedTrail? = listTrails().firstOrNull { it.id == id }

    /** The trail's points: the route up, or the walked descent ([down]). Separate reads keep rows small. */
    fun trailPoints(id: Long, down: Boolean = false): List<TrailPoint> = io.submit<List<TrailPoint>> {
        readableDatabase.rawQuery("SELECT ${if (down) "down" else "up"} FROM saved_trails WHERE id = ?", arrayOf(id.toString()))
            .use { c -> if (c.moveToFirst() && !c.isNull(0)) unpack(c.getBlob(0)) else emptyList() }
    }.get(5, TimeUnit.SECONDS)

    fun renameTrail(id: Long, name: String) = io.submit<Int> {
        writableDatabase.update("saved_trails", android.content.ContentValues().apply { put("name", name) }, "id = ?", arrayOf(id.toString()))
    }.get(5, TimeUnit.SECONDS)

    fun deleteTrail(id: Long) = io.submit<Int> {
        writableDatabase.delete("saved_trails", "id = ?", arrayOf(id.toString()))
    }.get(5, TimeUnit.SECONDS)

    companion object {
        private const val TAG = "KoshTrailDB"
        private const val STRIDE = 5 * 8

        /** Points as little-endian doubles: lat, lon, alt, ts, off. */
        fun pack(pts: List<TrailPoint>): ByteArray {
            val b = ByteBuffer.allocate(pts.size * STRIDE).order(ByteOrder.LITTLE_ENDIAN)
            for (p in pts) {
                b.putDouble(p.lat).putDouble(p.lon).putDouble(p.alt).putDouble(p.ts.toDouble()).putDouble(if (p.off) 1.0 else 0.0)
            }
            return b.array()
        }

        fun unpack(bytes: ByteArray): List<TrailPoint> {
            val b = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            return List(bytes.size / STRIDE) {
                TrailPoint(b.getDouble(), b.getDouble(), b.getDouble(), b.getDouble().toLong(), b.getDouble() != 0.0)
            }
        }
    }
}
